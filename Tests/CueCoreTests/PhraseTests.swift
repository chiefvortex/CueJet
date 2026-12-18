import Foundation
import Testing

@testable import CueCore

struct PhraseTests {
  @Test func onlyAnExplicitLocalChoice() {
    var p = TimelinePhrases()
    let outsidePractice = p.add("Roll tape", key: .play, practice: false, parser: .standard)
    let nonEditor = p.add("Roll tape", key: .undo, practice: true, parser: .standard)
    let requested = p.add("Roll tape.", key: .play, practice: true, parser: .standard)
    let collision = p.add("ROLL TAPE", key: .marker, practice: true, parser: .standard)
    #expect(!outsidePractice && !nonEditor && requested && !collision)
    #expect(p.match("Roll tape!", direct: .unknown) == .play)
    #expect(p.match("Roll tape?", direct: .unknown) == nil)
    #expect(p.match("Roll tape now", direct: .unknown) == nil)
    #expect(p.match("Roll tape", direct: .stop) == nil)
    #expect(p.match("Roll tape", direct: .key(.marker)) == nil)
    #expect(!Shortcut.play.supports(Client(pid: 42, bundle: "com.apple.Safari", name: "Safari")))
    #expect(Policy.needsReview(.key(.play), voice: true, inferred: false, verified: true))
    let restored = TimelinePhrases(saved: p.stored)
    #expect(restored.items == ["roll tape": .play])
    p.remove("Roll tape")
    #expect(p.items.isEmpty)
  }

  @Test(arguments: [
    "", "M", "Next frame", "Stop", "Show numbers", "Do not move",
    "Open a mystery", "If I were to roll", "Roll then pause", "Go ahead?",
    "Run tool", "Click Preview", "Never do that", "Ask why", "Don't play",
    "One\ntwo", "Number 42", "Type hello", "roll; undo", "press", "Go to Figma",
    "Wait and see", "One two three four five six seven", String(repeating: "x", count: 49),
  ])
  func reservedOrUnsafeNames(_ name: String) {
    var p = TimelinePhrases()
    let added = p.add(name, key: .marker, practice: true, parser: .standard)
    #expect(!added)
  }

  @Test func storedValuesGetRecheckedAndLimited() {
    var saved = [
      "wrong": "unknown", "ask": "play", "stop": "marker", "roll tape": "undo",
      "OPEN FINDER": "play", "add marker": "play",
    ]
    for char in "abcdefghijklmnopqrstuvwxyz" { saved["letter " + String(char)] = "play" }
    let phrases = TimelinePhrases(saved: saved)
    #expect(phrases.items.count == 24)
    #expect(phrases.items.keys.allSatisfy { $0.hasPrefix("letter ") })
    #expect(!phrases.allowed("one more", key: .nextFrame, practice: true, parser: .standard))
  }
}
