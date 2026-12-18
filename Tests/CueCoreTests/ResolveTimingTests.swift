import AVFoundation
import Decision
import Foundation
import Testing

@testable import CueCore

struct ResolveTimingTests {
  let client = Client(pid: 18, bundle: "com.blackmagic-design.DaVinciResolve", name: "Resolve")
  @Test func markerPlanRequiresAReviewedMatchingSession() {
    let id = UUID()
    let plan = Plan.markerPreview(in: client, id: id, frame: 356, voice: true)
    func authorized(
      _ enabled: Bool = true, approved: Bool = true, session: UUID? = nil,
      target: Client? = nil, practice: Bool = false
    ) -> Bool {
      Policy.mayAddLabMarker(
        plan, enabled: enabled, approved: approved, session: session ?? id,
        current: target ?? client, practice: practice)
    }
    #expect(plan.review)
    #expect(plan.detail.contains("356"))
    #expect(authorized())
    #expect(!authorized(false))
    #expect(!authorized(approved: false))
    #expect(!authorized(session: UUID()))
    #expect(!authorized(practice: true))
    #expect(!authorized(target: Client(pid: 19, bundle: client.bundle, name: "Resolve")))
    let spoofed = Plan(
      intent: .key(.markIn), operation: plan.operation, target: client,
      created: plan.created, voice: false, inferred: false, verified: false)
    #expect(
      !Policy.mayAddLabMarker(
        spoofed, enabled: true, approved: true, session: id,
        current: client, practice: false))
  }

  @Test func ordinaryKeyboardPlanCannotConfirmAnAPIMarker() {
    let id = UUID()
    let plan = Plan(
      intent: .key(.marker), operation: .command(.marker, id), target: client,
      created: Tick.now, voice: true, inferred: false, verified: false)
    #expect(
      !Policy.mayAddLabMarker(
        plan, enabled: true, approved: true, session: id,
        current: client, practice: false))
  }

  @Test func trialRequiresTheIntendedTargetAndConfirmation() {
    let allowed: Set<Shortcut> = [.marker, .markIn, .markOut, .nextFrame, .previousFrame]
    for key in Shortcut.allCases {
      let action = Intent.key(key)
      #expect(
        Policy.permitsTrial(action, in: client, inferred: false, practice: false)
          == allowed.contains(key))
      #expect(!Policy.permitsTrial(action, in: client, inferred: true, practice: false))
      #expect(!Policy.permitsTrial(action, in: client, inferred: false, practice: true))
      #expect(!Policy.permitsTrial(action, in: nil, inferred: false, practice: false))
      if allowed.contains(key) {
        #expect(Policy.needsReview(action, voice: true, inferred: false, verified: true))
      }
    }
    let other = Client(pid: 2, bundle: "com.apple.FinalCut", name: "Final Cut Pro")
    #expect(!Policy.permitsTrial(.key(.marker), in: other, inferred: false, practice: false))
    for command in [
      Intent.click("Export"), .folder(.documents), .insert("hello"), .unknown, .ask("what"),
      .numbers,
    ] {
      #expect(!Policy.permitsTrial(command, in: client, inferred: false, practice: false))
    }
  }

  @Test func timestampFollowsSignalNotTrailingQuiet() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
    let c = try SampleCollector(format: format)
    let t: UInt64 = 65_000_000_000
    c.append(Array(repeating: 0.04, count: 1600), hostNS: t)
    c.append(Array(repeating: 0, count: 800), hostNS: t + 100_000_000)
    let a = try c.finish()
    #expect(a.firstBufferNS == t)
    #expect(a.lastSignalNS == t + 100_000_000)
    #expect(a.samples.count == 2400)
    c.append(Array(repeating: 0.04, count: 1600), hostNS: t)
    c.append([0.002, 0.00], hostNS: t + 180_000_000)
    let b = try c.finish()
    #expect(b.lastSignalNS == t + 180_062_500)
    c.append(Array(repeating: 0.04, count: 1600))
    let noTime = try c.finish()
    #expect(noTime.firstBufferNS == nil && noTime.lastSignalNS == nil)
    #expect(intervalNS(UInt64.max, 0) == 0)
    #expect(Tick.ms(t, t + 1_500_000) == 1.5)
  }
}
