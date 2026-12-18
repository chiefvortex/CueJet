import Foundation
import Testing

@testable import CueCore

struct ResolveReportTests {
  @Test func markerReceiptSeparatesTheReviewAndNeverCountsATypedPress() throws {
    let r = try #require(
      MarkerReceipt(
        down: 5_000_000, release: 800_000_000, preview: 842_000_000,
        confirm: 1_100_000_000, sent: 1_101_000_000, verified: 1_105_000_000))
    #expect(r.total == 305)
    #expect(r.fromPress == 1100)
    #expect(r.review == 258)
    #expect(r.editor == 5)
    #expect(r.ready + r.review + r.editor == r.total)
    #expect(
      MarkerReceipt(down: 0, release: 0, preview: 842, confirm: 1100, sent: 1101, verified: 1105)
        == nil)
    #expect(
      MarkerReceipt(down: 5, release: 800, preview: 842, confirm: 1100, sent: 1106, verified: 1105)
        == nil)
  }

  let id = UUID()
  func line(_ stage: String, _ ms: UInt64, _ value: String = "-") -> String {
    "CJ\t\(ms * 1_000_000)\t\(id.uuidString)\t\(stage)\t\(value)\n"
  }
  var trace: String {
    line("down", 100) + line("listening", 140) + line("up", 1000) + line("signalEnd", 950)
      + line("inputStopped", 1008) + line("decoded", 1040) + line("recognized", 1041, "key.markIn")
      + line("preview", 1045) + line("confirm", 1300) + line("posted", 1304)
  }
  func initial(_ ms: UInt64 = 1047, action: String = "key.markIn") -> String {
    #"{"sid":"\#(id.uuidString)","action":"\#(action)","time":\#(ms*1_000_000),"event":"baseline"}"#
      + "\n"
  }
  func effect(
    _ ms: UInt64, action: String = "key.markIn", state: String = "observed", start: UInt64? = nil
  ) -> String {
    #"{"sid":"\#(id.uuidString)","action":"\#(action)","time":\#(ms*1_000_000+200),"readStart":\#((start ?? ms-1)*1_000_000),"readEnd":\#(ms*1_000_000),"event":"\#(state)"}"#
      + "\n"
  }
  @Test func observationIncludesHumanReviewAndAppDelay() throws {
    let parsed = try ResolveReport(events: trace, observations: initial() + effect(1310))
    let a = try #require(parsed.finished.first)
    #expect(parsed.voice.count == 1)
    #expect(a.timesMS["releaseToEffect"] == 310)
    #expect(a.timesMS["signalToEffect"] == 360)
    #expect(a.timesMS["review"] == 255)
    #expect(a.timesMS["editor"] == 6)
    #expect(a.timesMS["ready"] == 45)
    #expect(a.timesMS["startup"] == 40)
    #expect(a.timesMS["pressToEffect"] == 1210)
    #expect(a.timesMS["confirmToEffect"] == 10)
    #expect(a.timesMS["recognition"] == 41)
    #expect(a.timesMS["planning"] == 4)
    #expect(a.timesMS["excludingReview"] == 55)
    #expect(a.timesMS["signalToCommand"] == 91)
    #expect(a.timesMS["quietTail"] == 50)
  }
  @Test func noCreditForMissingDuplicateOrWrongObservations() throws {
    for obs in [
      "", effect(1301), effect(1310, action: "key.marker"), effect(1310, state: "noEffect"),
      effect(3301), effect(1310) + effect(1320),
    ] {
      let parsed = try ResolveReport(events: trace, observations: initial() + obs)
      #expect(parsed.finished.isEmpty)
      #expect(parsed.rows.first?.timesMS["releaseToEffect"] == nil)
    }
  }
  @Test func labRequiresBothAReceiptAndAnIndependentlyTaggedMarker() throws {
    let lab = trace.replacingOccurrences(of: "key.markIn", with: "key.marker")
      .replacingOccurrences(of: line("preview", 1045), with: line("preview", 1045, "markerAPI"))
    let completed = lab + line("verified", 1312, "markerAPI")
    let raw = initial(action: "key.marker") + effect(1310, action: "key.marker")
    let tagged = raw.replacingOccurrences(of: "\"readEnd\":", with: "\"tagged\":true,\"readEnd\":")
    let valid = try ResolveReport(events: completed, observations: tagged)
    #expect(valid.finished.count == 1)
    #expect(valid.finished.first?.timesMS["helperConfirmToRead"] == 12)
    #expect(valid.finished.first?.timesMS["confirmToEffect"] == 10)
    let helper = try ResolveReport(events: completed, observations: "")
    #expect(helper.finished.isEmpty)
    #expect(helper.voice.first?.outcome == "helperOnly")
    #expect(helper.voice.first?.timesMS["helperReleaseToRead"] == 312)
    let incomplete = try ResolveReport(events: lab, observations: tagged)
    #expect(incomplete.finished.isEmpty)
    let untagged = try ResolveReport(events: completed, observations: raw)
    #expect(untagged.finished.isEmpty)
  }
  @Test func typedAndFailedTrialsStaySeparate() throws {
    let a = try ResolveReport(
      events: line("typed", 400, "key.markIn") + line("failed", 405),
      observations: initial() + effect(1310))
    #expect(a.voice.isEmpty)
    #expect(a.finished.isEmpty)
    #expect(a.rows.first?.outcome == "failed")
    let failed = try ResolveReport(
      events: trace + line("failed", 1310), observations: initial() + effect(1320))
    #expect(failed.finished.isEmpty)
    let duplicate = try ResolveReport(
      events: trace + line("up", 1310), observations: initial() + effect(1320))
    #expect(duplicate.finished.isEmpty)
  }
  @Test func independentlyVerifiedTypedCommandsOnlyMeasureTheEditor() throws {
    let events =
      line("typed", 1041, "key.markIn") + line("preview", 1045)
      + line("confirm", 1300) + line("posted", 1304)
    let result = try ResolveReport(events: events, observations: initial() + effect(1310))
    let probe = try #require(result.rows.first)
    #expect(result.voice.isEmpty)
    #expect(result.finished.isEmpty)
    #expect(probe.outcome == "editorOnly")
    #expect(probe.timesMS["releaseToEffect"] == nil)
    #expect(probe.timesMS["confirmToEffect"] == 10)
    let expired = try ResolveReport(events: events, observations: initial() + effect(3500))
    #expect(expired.rows.first?.outcome == "unverified")
  }
  @Test func missingPermissionStillReportsRecognition() throws {
    let blocked =
      line("down", 200) + line("listening", 244) + line("up", 840)
      + line("recognized", 874, "key.markIn") + line("failed", 882, "noControl")
    let parsed = try ResolveReport(events: blocked, observations: initial())
    let a = try #require(parsed.voice.first)
    #expect(parsed.finished.isEmpty)
    #expect(a.missingControl)
    #expect(a.timesMS["recognition"] == 34)
    #expect(a.timesMS["releaseToEffect"] == nil)
    #expect(parsed.report.contains("editor control unavailable"))
  }
  @Test func requireFreshBaselineAndRead() throws {
    for obs in [
      effect(1310), initial(999) + effect(1310), initial(1301) + effect(1310),
      initial(action: "key.markOut") + effect(1310), initial() + initial() + effect(1310),
      initial() + effect(1310, start: 1301), initial() + effect(1310, start: 1311),
    ] {
      let parsed = try ResolveReport(events: trace, observations: obs)
      #expect(parsed.finished.isEmpty)
    }
  }
  @Test func reversedTimesCannotCrashOrScore() throws {
    let changed = trace.replacingOccurrences(of: line("up", 1000), with: line("up", 50))
    let parsed = try ResolveReport(events: changed, observations: initial() + effect(1310))
    #expect(parsed.finished.isEmpty)
    #expect(parsed.voice.first?.timesMS["recognition"] == nil)
    #expect(parsed.voice.first?.timesMS["quietTail"] == nil)
  }
}
