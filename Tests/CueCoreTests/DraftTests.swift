import AVFoundation
import Decision
import Foundation
import Testing

@testable import CueCore

struct DraftTests {
  @Test func primesOnlyWhenLoadedAndIdle() async {
    #expect(primeDecoder(true, true, false, false, false))
    #expect(!primeDecoder(false, true, false, false, false))
    #expect(!primeDecoder(true, false, false, false, false))
    #expect(!primeDecoder(true, true, true, false, false))
    #expect(!primeDecoder(true, true, false, true, false))
    #expect(!primeDecoder(true, true, false, false, true))
    let engine = ParakeetSession(
      directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    #expect(!(await engine.primeIfIdle(current: true, busy: false)))
    #expect(!(await engine.installed()))
  }

  @Test func prefersReadyModelsOnly() {
    #expect(Policy.firstModel(v3: false, ultra: false) == nil)
    #expect(Policy.firstModel(v3: true, ultra: false) == .v3)
    #expect(Policy.firstModel(v3: true, ultra: true) == .ultra)
    #expect(Policy.firstModel(v3: false, ultra: true) == .ultra)
    let request = UUID()
    #expect(Policy.isCurrentLoad(request, active: request, sameModel: true))
    #expect(!Policy.isCurrentLoad(request, active: UUID(), sameModel: true))
    #expect(!Policy.isCurrentLoad(request, active: request, sameModel: false))
    #expect(!showReadiness(true, true, true))
    #expect(ParakeetModel.v3.folder != ParakeetModel.ultra.folder)
  }

  @Test func silenceTimingIsBounded() {
    #expect(!replayDraft(4800, 3265, 0, 0, true))
    #expect(replayDraft(4800, 3264, 0, 0, true))
    #expect(replayDraft(4800, 4288, 0, 0, false))
    #expect(!replayDraft(4800, 4288, 0, 0, true))
    #expect(!canDraft(4800, 4289, 0, 0))
    #expect(canDraft(4800, 4288, 0, 0))
    #expect(canDraft(4800, 3264, 0, 0))
    #expect(!canDraft(4799, 1600, 0, 0))
    #expect(!canDraft(6000, 3000, 3000, 1))
    #expect(!canDraft(321000, 3000, 0, 0))
    #expect(!canDraft(6000, 3000, 0, 4))
    #expect(!canDraft(6000, 6001, 0, 0))
  }

  @Test func neverUseSpeechBeforeRelease() {
    #expect(!reusable(false, true, 6000, 6000))
    #expect(!reusable(true, false, 6000, 6000))
    #expect(!reusable(true, true, 0, 0))
    #expect(!reusable(true, true, 6000, 6010))
    #expect(reusable(true, true, 6000, 6000))
  }

  @Test func continuingAfterAPauseDiscardsTheFirstDraft() async throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let (stream, sink) = AsyncStream.makeStream(of: Capture.self)
    let collector = try SampleCollector(format: format, drafts: sink)
    collector.append([Float](repeating: 0, count: 8000))
    collector.append([Float](repeating: 0.25, count: 5000))
    collector.append([Float](repeating: 0, count: 1536))
    collector.append([Float](repeating: 0, count: 5000))
    collector.append([0.0011])
    collector.append([Float](repeating: 0, count: 1600))
    let audio = try collector.finish()
    var seen = [UInt32]()
    for await event in stream { seen.append(event.end) }
    #expect(seen == [13000, 19537])
    #expect(!reusable(true, true, seen.first ?? 0, audio.end))
    #expect(reusable(true, true, seen.last ?? 0, audio.end))
    #expect(audio.samples.count == 21137)
  }

  @Test func noisyClipsWaitForReleaseAndBrokenClipsFail() async throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let (stream, sink) = AsyncStream.makeStream(of: Capture.self)
    let collector = try SampleCollector(format: format, drafts: sink)
    for _ in 0..<20 { collector.append([Float](repeating: 0.005, count: 1600)) }
    let clip = try collector.finish()
    #expect(clip.samples.count == 32000)
    for await _ in stream { Issue.record("No pause was present.") }
    let overlong = try SampleCollector(format: format)
    overlong.append([Float](repeating: 0.2, count: 319999))
    overlong.append([0.2, 0.1])
    #expect(throws: CueError.self) { try overlong.finish() }
  }
}
