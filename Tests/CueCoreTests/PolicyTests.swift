import Decision
import Foundation
import Testing

@testable import CueCore

private let browser = Client(pid: 42, bundle: "com.apple.Safari", name: "Safari")
private let editor = Client(pid: 7, bundle: "com.blackmagic-design.DaVinciResolve", name: "Resolve")
private let excluded = Client(pid: 12, bundle: "com.apple.Passwords", name: "Passwords")

struct DecisionTests {
  @Test func practiceAndSessionGate() {
    for practice in [false, true] {
      for current in [false, true] {
        for cancelled in [false, true] {
          #expect(canAct(practice, current, cancelled) == (!practice && current && !cancelled))
        }
      }
    }
  }

  @Test(arguments: [false, true])
  func everyClickNeedsApproval(voice: Bool) {
    let click = Intent.click("Preview")
    #expect(Policy.needsReview(click, voice: voice, inferred: false, verified: true))
    #expect(
      !Policy.authorize(
        click, expected: browser, current: browser, since: Tick.now, voice: voice, inferred: false,
        verified: true, approved: false))
    #expect(
      Policy.authorize(
        click, expected: browser, current: browser, since: Tick.now, voice: voice, inferred: false,
        verified: true, approved: true))
  }

  @Test(arguments: [
    Intent.insert("One word"), .key(.marker), .click("Next"), .key(.undo), .key(.newTab),
  ])
  func mutationsAreAlwaysReviewed(_ intent: Intent) {
    #expect(Policy.needsReview(intent, voice: false, inferred: false, verified: true))
  }

  @Test func inferenceIsReviewed() {
    #expect(Policy.needsReview(.folder(.downloads), voice: false, inferred: true, verified: true))
    #expect(
      !Policy.needsReview(.folder(.downloads), voice: false, inferred: false, verified: false))
    #expect(Policy.needsReview(.key(.find), voice: true, inferred: false, verified: false))
    #expect(!Policy.needsReview(.key(.find), voice: true, inferred: false, verified: true))
  }

  @Test func staleTargetRefusedEvenAfterApproval() {
    #expect(!canTarget(true, true, false, 12000))
    #expect(canTarget(true, true, false, 11999))
    #expect(!canTarget(true, false, false, 0))
    #expect(!canTarget(false, true, false, 0))
    #expect(!Policy.valid(original: editor, now: browser, since: Tick.now))
    #expect(!Policy.valid(original: editor, now: nil, since: Tick.now))
    #expect(!Policy.valid(original: nil, now: nil, since: Tick.now))
    #expect(!Policy.valid(original: excluded, now: excluded, since: Tick.now))
    #expect(
      !Policy.authorize(
        .click("Preview"), expected: browser, current: editor, since: Tick.now, voice: true,
        inferred: false, verified: true, approved: true))
  }

  @Test func cancelledCommandIsNeverAuthorized() {
    #expect(
      !Policy.authorize(
        .folder(.documents), expected: nil, current: nil, since: Tick.now, voice: false,
        inferred: false, verified: true, approved: true, cancelled: true))
    #expect(
      !Policy.authorize(
        .stop, expected: nil, current: nil, since: Tick.now, voice: false, inferred: false,
        verified: true, approved: true))
    #expect(
      !Policy.authorize(
        .unknown, expected: nil, current: nil, since: Tick.now, voice: false, inferred: false,
        verified: true, approved: true))
  }
  @Test(arguments: [
    "com.apple.SecurityAgent", "com.apple.Terminal", "com.1password.1password",
    "com.apple.Passwords", "com.bitwarden.desktop", "com.apple.systempreferences", "dev.cuejet.app",
    "",
  ])
  func excludedContexts(_ bundle: String) {
    let c = Client(pid: 20, bundle: bundle, name: "Excluded app")
    #expect(c.protected)
    #expect(!Shortcut.find.supports(c))
  }
  @Test func audioBounds() {
    #expect(!voiceSize(1599))
    #expect(voiceSize(1600))
    #expect(voiceSize(320000))
    #expect(!voiceSize(320001))
  }
  @Test func pressHasFourPreconditions() {
    for bits in 0...15 {
      let value = allowPress(bits & 1 > 0, bits & 2 > 0, bits & 4 > 0, bits & 8 > 0)
      #expect(value == (bits == 15))
    }
  }
  @Test func keysRequireTheSameActivePermittedWindow() {
    for bits in 0..<32 {
      let actual = allowKey(bits & 1 > 0, bits & 2 > 0, bits & 4 > 0, bits & 8 > 0, bits & 16 > 0)
      #expect(actual == (bits & 7 == 7 && bits & 24 != 24))
    }
    #expect(!ControlAccess.granted(for: excluded))
  }
  @Test func editorAndBrowserShortcutsAreScoped() {
    #expect(Shortcut.markIn.supports(editor))
    #expect(!Shortcut.markIn.supports(browser))
    #expect(!Shortcut.nextTab.supports(editor))
    #expect(Shortcut.nextTab.supports(browser))
    #expect(
      Shortcut.play.supports(
        Client(pid: 4, bundle: "com.adobe.PremierePro.27", name: "Premiere Pro")))
  }
  @Test func zeroOrInvalidTimingIsNotFabricated() {
    #expect(Summary([]) == nil)
    #expect(Summary([1.0, -1.0]) == nil)
    #expect(Summary([.infinity]) == nil)
    #expect(Summary([.nan]) == nil)
    #expect(Summary([2, 4, 3, 1])?.p50 == 2)
    #expect(Summary((1...20).map(Double.init))?.p95 == 19)
  }
}

struct ComparisonTests {
  @Test func pairsAndErrors() throws {
    let table =
      PairedScore.header + "\n" + """
        01\tPreview\t30\t1\t45\t1
        02\tLibrary\t12\t0\t110\t1
        03\tDetails\t90\t1\t80\t1
        04\tPreview\t130\t1\t99\t0
        05\tLibrary\t10000\t0\t10000\t0
        06\tCancel\t44\t1\t44\t1
        """
    let score = try PairedScore(tsv: table)
    #expect(score.count == 6)
    #expect(score.leftCorrect == 4)
    #expect(score.rightCorrect == 4)
    #expect(score.leftWins == 2)
    #expect(score.rightWins == 2)
    #expect(score.pairedDeltas == [15, -10, 0])
    #expect(score.leftTimes == [30, 90, 44])
    #expect(score.rightTimes == [45, 80, 44])
  }
  @Test(arguments: [
    "", "1\tA\t0\t1\t1\t1", "1\tB\tnan\t0\t1\t1", "1\tB\t20\tx\t1\t1",
    "1\tA\t1\t1\t1\t1\n1\tB\t1\t1\t1\t1",
  ])
  func noInventedTimings(_ line: String) {
    #expect(throws: CueError.self) { try PairedScore(tsv: PairedScore.header + "\n" + line) }
  }
}
