import AVFoundation
import CoreMedia
import Decision
import Foundation
import Speech
import Synchronization
import os

public enum CueError: LocalizedError, Sendable {
  case message(String)
  public var errorDescription: String? {
    switch self {
    case .message(let value): return value
    }
  }
}

public enum Tick {
  public static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }
  public static func ms(_ start: UInt64, _ end: UInt64 = now) -> Double {
    Double(intervalNS(start, end)) / 1_000_000
  }
}

// Convert on a serial audio callback. No UI work and no accumulating recording.
// The output owns its memory, since the tap may recycle its input immediately.
final class PCMBridge: Sendable {
  private let converter: Mutex<AVAudioConverter>
  let output: AVAudioFormat
  init(input: AVAudioFormat, output: AVAudioFormat) throws {
    guard input.sampleRate > 0, input.channelCount > 0,
      let converter = AVAudioConverter(from: input, to: output)
    else {
      throw CueError.message("Audio format unavailable. Check your microphone.")
    }
    converter.primeMethod = .none
    self.converter = Mutex(converter)
    self.output = output
  }

  nonisolated func resample<T: Sendable>(_ raw: AVAudioPCMBuffer, into map: (AVAudioPCMBuffer) -> T)
    throws -> T?
  {
    try converter.withLock { converter in
      let capacity = ceil(Double(raw.frameLength) * output.sampleRate / raw.format.sampleRate) + 16
      guard
        let target = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(capacity))
      else {
        throw CueError.message("Couldn’t allocate an audio buffer.")
      }
      var error: NSError?
      let ready = OSAllocatedUnfairLock(initialState: true)
      let status = converter.convert(to: target, error: &error) { _, state in
        if ready.withLock({ sent in
          defer { sent = false }
          return sent
        }) {
          state.pointee = .haveData
          return raw
        }
        state.pointee = .noDataNow
        return nil
      }
      if let error { throw error }
      guard status != .error else { throw CueError.message("Audio conversion failed.") }
      return target.frameLength > 0 ? map(target) : nil
    }
  }
}

public struct VoiceSample: Sendable {
  public let text: String
  public let startMS: Double
  public let tailMS: Double
  public let totalMS: Double
  public let durationMS: Double
}

@MainActor
public final class SpeechSession {
  private let transcriber: SpeechTranscriber
  private let analyzer: SpeechAnalyzer
  private var listener: Task<String, any Error>?
  private var continuation: AsyncStream<AnalyzerInput>.Continuation?
  private var engine: AVAudioEngine?
  private var output: AVAudioFormat?
  private var started = false
  private var cancelled = false
  private let hints: [String]

  public init(locale: String, hints: [String] = []) {
    transcriber = SpeechTranscriber(
      locale: Locale(identifier: locale),
      transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
      attributeOptions: [])
    analyzer = SpeechAnalyzer(
      modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
    self.hints = hints
  }

  public static func installed() async -> [String] {
    await SpeechTranscriber.installedLocales.map(\.identifier).sorted()
  }

  public func prepare() async throws {
    if output != nil { return }
    guard SpeechTranscriber.isAvailable,
      let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
    else {
      throw CueError.message("On-device speech is unavailable. You can still type a command.")
    }
    if !hints.isEmpty {
      let context = AnalysisContext()
      context.contextualStrings[.general] = hints
      try await analyzer.setContext(context)
    }
    try await analyzer.prepareToAnalyze(in: format)
    try Task.checkCancellation()
    guard !cancelled else { throw CancellationError() }
    output = format
  }

  private func begin(input: AVAudioFormat, partial: @escaping @MainActor (String) -> Void)
    async throws -> @Sendable (AVAudioPCMBuffer) -> Void
  {
    try await prepare()
    guard !started, !cancelled, let output else { throw CancellationError() }
    started = true
    let bridge = try PCMBridge(input: input, output: output)
    let (stream, sink) = AsyncStream.makeStream(
      of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(128))
    continuation = sink
    let overflow = OSAllocatedUnfairLock(initialState: false)
    listener = Task { [transcriber] in
      var final = ""
      var current = ""
      for try await result in transcriber.results {
        try Task.checkCancellation()
        let part = String(result.text.characters)
        current = (final + part).trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isFinal { final += part }
        partial(current)
      }
      guard !overflow.withLock({ $0 }) else {
        throw CueError.message("Audio was interrupted. Try again.")
      }
      return current
    }
    do { try await analyzer.start(inputSequence: stream) } catch {
      await cancel()
      throw error
    }
    guard !cancelled else { throw CancellationError() }
    return { raw in
      do {
        if let next = try bridge.resample(raw, into: { AnalyzerInput(buffer: $0) }),
          case .dropped = sink.yield(next)
        {
          overflow.withLock { $0 = true }
        }
      } catch { overflow.withLock { $0 = true } }
    }
  }

  public func listen(partial: @escaping @MainActor (String) -> Void) async throws {
    let audio = AVAudioEngine()
    let mic = audio.inputNode
    let source = mic.outputFormat(forBus: 0)
    let push = try await begin(input: source, partial: partial)
    try Task.checkCancellation()
    engine = audio
    mic.installTap(onBus: 0, bufferSize: 1024, format: source) { @Sendable data, _ in push(data) }
    audio.prepare()
    do { try audio.start() } catch {
      await cancel()
      throw error
    }
  }

  private func stopInput() {
    if let engine {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      self.engine = nil
    }
    continuation?.finish()
    continuation = nil
  }

  public func finish() async throws -> String {
    stopInput()
    guard started, !cancelled, let listener else { throw CancellationError() }
    do {
      try await analyzer.finalizeAndFinishThroughEndOfInput()
      let transcript = try await listener.value
      try Task.checkCancellation()
      guard !cancelled else { throw CancellationError() }
      self.listener = nil
      return transcript
    } catch {
      await cancel()
      throw error
    }
  }

  public func cancel() async {
    cancelled = true
    stopInput()
    listener?.cancel()
    listener = nil
    await analyzer.cancelAndFinishNow()
  }

  // Use the same converter and result stream for recorded test clips and the microphone.
  public func replay(url: URL, paced: Bool) async throws -> VoiceSample {
    let start = Tick.now
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let push = try await begin(input: format) { _ in }
    let origin = Tick.now
    let frames = AVAudioFrameCount(format.sampleRate * (paced ? 0.025 : 0.25))
    guard let raw = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
      throw CueError.message("Can’t decode the clip.")
    }
    do {
      while file.framePosition < file.length {
        try Task.checkCancellation()
        try file.read(into: raw)
        guard raw.frameLength > 0 else { break }
        if paced {
          let time = Double(file.framePosition) / format.sampleRate * 1000
          let delay = time - Tick.ms(origin)
          if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        }
        push(raw)
      }
      let last = Tick.now
      let text = try await finish()
      let end = Tick.now
      return VoiceSample(
        text: text, startMS: Tick.ms(start, origin), tailMS: Tick.ms(last, end),
        totalMS: Tick.ms(start, end), durationMS: Double(file.length) / format.sampleRate * 1000)
    } catch {
      await cancel()
      throw error
    }
  }
}
