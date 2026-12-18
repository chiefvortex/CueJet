import AVFoundation
import Decision
import FluidAudio
import Foundation
import os

public enum ParakeetModel: String, Sendable {
  case v3, ultra, v2
  fileprivate var variant: AsrModelVersion {
    switch self {
    case .v3: .v3
    case .ultra: .ultra
    case .v2: .v2
    }
  }
  public var folder: URL {
    let name: String =
      switch self {
      case .v3: "parakeet-tdt-0.6b-v3"
      case .ultra: "parakeet-ultra"
      case .v2: "parakeet-tdt-0.6b-v2"
      }
    return URL.applicationSupportDirectory.appending(path: "CueJet/" + name)
  }
}

public actor ParakeetSession {
  public static let shared = ParakeetSession()
  public static let defaultFolder = ParakeetModel.v3.folder
  private let version: AsrModelVersion
  private var ready: Task<AsrManager, Error>?
  private var hasDecoded = false
  private let directory: URL
  public init(directory: URL = defaultFolder, multilingual: Bool = true) {
    self.directory = directory
    version = multilingual ? .v3 : .v2
  }

  public init(model: ParakeetModel, directory: URL? = nil) {
    self.directory = directory ?? model.folder
    version = model.variant
  }

  public func installed() -> Bool {
    AsrModels.modelsExist(at: directory, version: version)
  }

  @discardableResult
  public func prepare(download: Bool = false) async throws -> Bool {
    if let ready {
      _ = try await ready.value
      return true
    }
    guard download || installed() else {
      throw CueError.message("Download Parakeet first, or choose Apple speech.")
    }
    let task = Task { [version, directory] in
      let models: AsrModels
      if download {
        models = try await AsrModels.downloadAndLoad(to: directory, version: version)
      } else {
        models = try AsrModels.loadLocal(from: directory, version: version)
      }
      let manager = AsrManager(config: .default)
      try await manager.loadModels(models)
      return manager
    }
    ready = task
    do {
      _ = try await task.value
      return true
    } catch {
      ready = nil
      throw error
    }
  }

  /// Run the first decoder invocation while idle. Never starts audio capture,
  /// retains a transcript or passes the result to the command parser.
  @discardableResult
  public func primeIfIdle(current: Bool, busy: Bool) async -> Bool {
    guard primeDecoder(ready != nil, current, busy, hasDecoded, Task.isCancelled) else {
      return false
    }
    hasDecoded = true
    do {
      _ = try await transcribe(samples: [Float](repeating: 0, count: 8000))
      return true
    } catch {
      // Silence can be rejected. A failed warm-up must never disable real transcription.
      return false
    }
  }

  public func transcribe(_ file: URL) async throws -> String {
    try await prepare()
    guard let manager = try await ready?.value else { throw CancellationError() }
    hasDecoded = true
    var decoder = try TdtDecoderState(decoderLayers: version.decoderLayers)
    return try await manager.transcribe(file, decoderState: &decoder).text
  }

  public func transcribe(samples: [Float]) async throws -> String {
    try await prepare()
    guard let manager = try await ready?.value else { throw CancellationError() }
    try Task.checkCancellation()
    hasDecoded = true
    var decoder = try TdtDecoderState(decoderLayers: version.decoderLayers)
    return try await manager.transcribe(samples, decoderState: &decoder).text
  }
}

struct Capture: Sendable {
  let samples: [Float]
  let end: UInt32
  var lastSignalNS: UInt64? = nil
  var firstBufferNS: UInt64? = nil
}

public struct SpeechResult: Sendable {
  public let text: String
  public let release: UInt64
  public let usedDraft: Bool
  public let heldMS: Double
  public let quietMS: Double
  public var lastSignalNS: UInt64? = nil
  public var firstBufferNS: UInt64? = nil
  public var inputStoppedNS: UInt64? = nil
}

// Retain at most twenty seconds in RAM. An overlong input is discarded, never truncated into a command.
final class SampleCollector: Sendable {
  private struct State {
    var samples = [Float]()
    var failed = false
    var lastSound: UInt32 = 0
    var lastSignalNS: UInt64?
    var firstBufferNS: UInt64?
    var sent: UInt32 = 0
    var attempts: UInt32 = 0
  }
  private let state = OSAllocatedUnfairLock(initialState: State())
  private let bridge: PCMBridge
  private let drafts: AsyncStream<Capture>.Continuation?
  private let originalPause: Bool
  init(
    format: AVAudioFormat, drafts: AsyncStream<Capture>.Continuation? = nil,
    originalPause: Bool = false
  ) throws {
    self.drafts = drafts
    self.originalPause = originalPause
    guard let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
      throw CueError.message("16 kHz audio unavailable.")
    }
    bridge = try PCMBridge(input: format, output: target)
    state.withLock { $0.samples.reserveCapacity(320_000) }
  }
  func push(_ input: AVAudioPCMBuffer, time: AVAudioTime? = nil) {
    do {
      guard
        let frame = try bridge.resample(
          input,
          into: { pcm -> [Float] in
            guard let channel = pcm.floatChannelData?[0] else { return [] }
            return Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
          })
      else { return }
      let host = time.flatMap { stamp -> UInt64? in
        guard stamp.isHostTimeValid else { return nil }
        let ns = AVAudioTime.seconds(forHostTime: stamp.hostTime) * 1e9
        guard ns > 0, ns < Double(UInt64.max) else { return nil }
        return UInt64(ns)
      }
      append(frame, hostNS: host)
    } catch { state.withLock { $0.failed = true } }
  }

  func append(_ frame: [Float], hostNS: UInt64? = nil) {
    // A conservative -60 dBFS peak. Background noise just defers decoding to release.
    let last = frame.lastIndex { abs($0) > 0.001 }
    let draft: Capture? = state.withLock { value in
      guard !value.failed, frame.count <= 320_000 - value.samples.count else {
        value.failed = true
        return nil
      }
      if value.firstBufferNS == nil { value.firstBufferNS = hostNS }
      if let last {
        value.lastSound = UInt32(value.samples.count + last + 1)
        let offset = UInt64(last + 1) * 62_500
        value.lastSignalNS = hostNS.flatMap { $0 <= UInt64.max - offset ? $0 + offset : nil }
      }
      value.samples.append(contentsOf: frame)
      guard drafts != nil,
        replayDraft(
          UInt32(value.samples.count), value.lastSound, value.sent, value.attempts, originalPause)
      else { return nil }
      value.sent = value.lastSound
      value.attempts += 1
      // Copy only on an eligible pause. Never block the audio tap on inference.
      return Capture(samples: value.samples, end: value.lastSound)
    }
    if let draft { drafts?.yield(draft) }
  }

  func finish() throws -> Capture {
    drafts?.finish()
    return try state.withLock { value in
      defer { value = State() }
      guard !value.failed, voiceSize(UInt32(clamping: value.samples.count)) else {
        throw CueError.message("Hold the voice key for 0.1–20 seconds and try again.")
      }
      return Capture(
        samples: value.samples, end: value.lastSound, lastSignalNS: value.lastSignalNS,
        firstBufferNS: value.firstBufferNS)
    }
  }

  func take() throws -> [Float] { try finish().samples }
}

// Only transcribe a draft. Parsing, target lookup and actions wait for release.
// A later sound anywhere in the command invalidates the earlier result.
@MainActor
final class DraftSession {
  let collector: SampleCollector
  private let engine: ParakeetSession
  private var consumer: Task<Void, Never>?
  private var pending: Task<String, Error>?
  private var stamp: UInt32 = 0

  init(format: AVAudioFormat, engine: ParakeetSession, originalPause: Bool = false) throws {
    self.engine = engine
    let (stream, sink) = AsyncStream.makeStream(
      of: Capture.self, bufferingPolicy: .bufferingNewest(1))
    collector = try SampleCollector(format: format, drafts: sink, originalPause: originalPause)
    consumer = Task { [weak self] in
      for await snapshot in stream {
        guard let self, !Task.isCancelled else { return }
        self.stamp = snapshot.end
        self.pending?.cancel()
        self.pending = Task(priority: .userInitiated) {
          try Task.checkCancellation()
          var clip = snapshot.samples
          let target = min(Int(snapshot.end) + 3072, 320000)
          if target > clip.count {
            clip.append(contentsOf: repeatElement(0, count: target - clip.count))
          }
          return try await engine.transcribe(samples: clip)
        }
      }
    }
  }

  func finish(at release: UInt64) async throws -> SpeechResult {
    defer { cancel() }
    let capture = try collector.finish()
    consumer?.cancel()
    let quiet = Double(capture.samples.count - Int(capture.end)) / 16
    func result(_ text: String, _ hit: Bool) -> SpeechResult {
      SpeechResult(
        text: text, release: release, usedDraft: hit,
        heldMS: Double(capture.samples.count) / 16, quietMS: quiet,
        lastSignalNS: capture.lastSignalNS, firstBufferNS: capture.firstBufferNS)
    }
    try Task.checkCancellation()
    if let pending, reusable(true, true, stamp, capture.end),
      let text = try? await pending.value, !text.isEmpty
    {
      try Task.checkCancellation()
      return result(text, true)
    }
    pending?.cancel()
    try Task.checkCancellation()
    return result(try await engine.transcribe(samples: capture.samples), false)
  }

  func cancel() {
    consumer?.cancel()
    pending?.cancel()
    consumer = nil
    pending = nil
  }
}

@MainActor
public final class LocalMic {
  private var audio: AVAudioEngine?
  private var draft: DraftSession?
  public init() {}
  public func start(engine speechModel: ParakeetSession = .shared) throws {
    guard audio == nil else { return }
    let engine = AVAudioEngine()
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    let draft = try DraftSession(format: format, engine: speechModel)
    self.draft = draft
    self.audio = engine
    let collector = draft.collector
    node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable raw, time in
      collector.push(raw, time: time)
    }
    engine.prepare()
    do { try engine.start() } catch {
      cancel()
      throw error
    }
  }

  public func finish() async throws -> SpeechResult {
    let release = Tick.now
    guard let draft else { throw CancellationError() }
    self.draft = nil
    stopInput()
    let stopped = Tick.now
    var result = try await draft.finish(at: release)
    result.inputStoppedNS = stopped
    return result
  }

  private func stopInput() {
    if let audio {
      audio.inputNode.removeTap(onBus: 0)
      audio.stop()
    }
    audio = nil
  }

  public func cancel() {
    stopInput()
    draft?.cancel()
    draft = nil
  }

  public static func replay(
    _ url: URL, engine: ParakeetSession, drafts: Bool,
    originalPause: Bool = false
  ) async throws
    -> SpeechResult
  {
    let file = try AVAudioFile(forReading: url)
    let session =
      drafts
      ? try DraftSession(
        format: file.processingFormat, engine: engine, originalPause: originalPause) : nil
    defer { session?.cancel() }
    let collector = try session?.collector ?? SampleCollector(format: file.processingFormat)
    try await feed(file, to: collector, paced: true)
    let release = Tick.now
    if let session { return try await session.finish(at: release) }
    let capture = try collector.finish()
    return SpeechResult(
      text: try await engine.transcribe(samples: capture.samples),
      release: release, usedDraft: false, heldMS: Double(capture.samples.count) / 16,
      quietMS: Double(capture.samples.count - Int(capture.end)) / 16)
  }

  // Simulate real input taps without microphone access. Include every format conversion.
  public static func samples(from url: URL, paced: Bool = false) async throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let collector = try SampleCollector(format: file.processingFormat)
    try await feed(file, to: collector, paced: paced)
    return try collector.take()
  }

  private static func feed(_ file: AVAudioFile, to collector: SampleCollector, paced: Bool)
    async throws
  {
    guard let raw = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else {
      throw CueError.message("Couldn’t allocate a replay buffer.")
    }
    let origin = Tick.now
    while file.framePosition < file.length {
      try Task.checkCancellation()
      try file.read(into: raw)
      if raw.frameLength == 0 { break }
      if paced {
        let delay =
          Double(file.framePosition) / file.processingFormat.sampleRate * 1000 - Tick.ms(origin)
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
      }
      collector.push(raw)
    }
  }
}
