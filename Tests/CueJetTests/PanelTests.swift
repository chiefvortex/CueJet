import CueCore
import Foundation
import Testing

@testable import CueJet

@MainActor
struct PanelTests {
  @Test func shortReplyDoesNotWaitForThePersistentHelperToExit() async throws {
    let pipe = Pipe()
    let writer = pipe.fileHandleForWriting
    let fallback = Task.detached {
      try? await Task.sleep(for: .milliseconds(800))
      if !Task.isCancelled { try? writer.close() }
    }
    defer {
      fallback.cancel()
      try? writer.close()
    }
    try writer.write(contentsOf: Data("ready 356\n".utf8))
    let began = Tick.now
    let reply = try await ResolveLab.readReply(
      pipe.fileHandleForReading, expecting: "ready", timeoutMS: 250)
    #expect(reply == 356)
    #expect(Tick.ms(began) < 250)
  }

  @Test func incompleteHelperReplyTimesOutAndFragmentedReplySucceeds() async throws {
    let pipe = Pipe()
    let reader = pipe.fileHandleForReading
    let writer = pipe.fileHandleForWriting
    try writer.write(contentsOf: Data("rea".utf8))
    let second = Task { @MainActor in
      try await Task.sleep(for: .milliseconds(5))
      try writer.write(contentsOf: Data("dy 88\n".utf8))
    }
    let reply = try await ResolveLab.readReply(reader, expecting: "ready", timeoutMS: 300)
    try await second.value
    #expect(reply == 88)
    try writer.write(contentsOf: Data("incomplete".utf8))
    await #expect(throws: CueError.self) {
      try await ResolveLab.readReply(reader, expecting: "observed", timeoutMS: 12)
    }
  }

  private func withPanel(_ check: @MainActor (PanelModel) async throws -> Void) async throws {
    let suite = "dev.cuejet.check." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set(false, forKey: "inference")
    store.set(false, forKey: "fastVoice")
    let panel = PanelModel(store: store)
    defer { panel.reset() }
    try await check(panel)
  }
  private func ready(_ panel: PanelModel) async throws {
    for _ in 0..<100 {
      if !panel.working { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Panel stayed busy.")
  }
  @Test func unrecognizedCommandDoesNotAct() async throws {
    try await withPanel { panel in
      panel.begin(focus: nil)
      panel.send("Please do not open Finder")
      try await ready(panel)
      #expect(panel.plans.isEmpty)
      #expect(panel.note.hasPrefix("No match"))
    }
  }
  @Test func settingsFallbackIsSpecificToTheRequestedApplication() async throws {
    try await withPanel { panel in
      let resolve = Client(pid: 1, bundle: "com.blackmagic-design.DaVinciResolve", name: "Resolve")
      panel.focus = resolve
      #expect(!panel.needsAccessSettings)
      panel.pendingAccessFor = resolve.bundle
      #expect(panel.needsAccessSettings)
      panel.access = true
      #expect(!panel.needsAccessSettings)
      panel.access = false
      panel.focus = Client(pid: 2, bundle: "com.apple.FinalCut", name: "Final Cut Pro")
      #expect(!panel.needsAccessSettings)
      panel.focus = nil
      #expect(!panel.needsAccessSettings)
    }
  }
  @Test func voiceShowsReviewAndAnyEditInvalidatesIt() async throws {
    try await withPanel { panel in
      panel.begin(focus: nil)
      panel.send("Ask what is a cut?", voice: true)
      try await ready(panel)
      let first = try #require(panel.plans.first)
      #expect(first.review)
      #expect(first.intent == .ask("what is a cut?"))
      #expect(panel.heard == "Ask what is a cut?")
      panel.changed()
      #expect(panel.plans.isEmpty)
      panel.approve(0)
      #expect(!panel.working)
      #expect(panel.answer.isEmpty)
    }
  }
  @Test func missedSpeechCanBeCorrectedImmediately() async throws {
    try await withPanel { panel in
      var focused = false
      panel.refocus = { focused = true }
      panel.send("Next time", voice: true)
      try await ready(panel)
      #expect(panel.entry == "Next time")
      #expect(focused)
      #expect(panel.plans.isEmpty)
      panel.changed()
      #expect(panel.heard.isEmpty)
    }
  }

  @Test func practiceNeverCreatesAnAction() async throws {
    try await withPanel { panel in
      panel.showSettings()
      panel.practice = true
      panel.useInference = true
      panel.fastVoice = true
      #expect(panel.settings)
      panel.showSettings()
      for phrase in [
        "Click Export", "Toggle playback", "Ask what is a cut?", "Show numbers", "Next time",
        "Stop",
      ] {
        panel.send(phrase, voice: true)
        try await ready(panel)
        #expect(panel.note == "Practice · Nothing sent")
        #expect(panel.entry == phrase)
        #expect(panel.heard == phrase)
        #expect(panel.elapsed != nil)
        #expect(panel.plans.isEmpty && !panel.numbered)
        #expect(panel.answer.hasPrefix(phrase == "Next time" ? "No exact match" : "Matched"))
        panel.approve(0)
        #expect(!panel.working)
      }
      panel.close()
      #expect(panel.practice)
      panel.begin(focus: nil)
      panel.send("Mark this frame")
      try await ready(panel)
      #expect(panel.answer == "Matched · Add marker")
    }
  }

  @Test func switchingToPracticeCancelsARealPreview() async throws {
    try await withPanel { panel in
      panel.send("Ask what is a cut?", voice: true)
      try await ready(panel)
      #expect(panel.plans.count == 1)
      panel.practice = true
      panel.approve(0)
      #expect(!panel.working && panel.plans.isEmpty && panel.answer.isEmpty)
      panel.practice = false
      panel.send("Ask what is a cut?", voice: true)
      panel.practice = true
      await Task.yield()
      #expect(!panel.working && panel.plans.isEmpty && panel.answer.isEmpty)
    }
  }

  @Test func onlyAnExplicitSavePersistsATimelinePhrase() async throws {
    let suite = "dev.cuejet.check." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let panel = PanelModel(store: store)
    panel.practice = true
    panel.send("Roll tape.", voice: true)
    try await ready(panel)
    #expect(panel.canSavePhrase)
    panel.savePhrase(.play, matching: "stale")
    #expect(panel.phrases.items.isEmpty)
    #expect(store.dictionary(forKey: "timelinePhrases") == nil)
    panel.savePhrase(.play, matching: panel.entry)
    #expect(panel.phrases.items["roll tape"] == .play)
    #expect(!panel.canSavePhrase)
    let next = PanelModel(store: store)
    #expect(!next.practice)
    next.practice = true
    next.send("Roll tape!")
    try await ready(next)
    #expect(next.answer == "Matched · Play timeline")
    #expect(next.plans.isEmpty)
    next.showSettings()
    next.removePhrase("roll tape")
    #expect(PanelModel(store: store).phrases.items.isEmpty)
  }

  @Test func firstLaunchDoesNotSaveAnUnchosenVoice() throws {
    let suite = "dev.cuejet.check." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let panel = PanelModel(store: store)
    #expect(store.persistentDomain(forName: suite)?["speech"] == nil)
    panel.speech = .apple
    #expect(store.string(forKey: "speech") == "Apple speech")
  }

  @Test func closeDiscardsWork() async throws {
    try await withPanel { panel in
      var hidden = false
      panel.hide = { hidden = true }
      panel.begin(focus: nil)
      panel.send("Ask what is a keyframe?", voice: true)
      panel.close()
      try await Task.sleep(for: .milliseconds(25))
      #expect(hidden)
      #expect(!panel.working && !panel.listening)
      #expect(panel.entry.isEmpty && panel.heard.isEmpty)
      #expect(panel.plans.isEmpty && panel.answer.isEmpty && panel.note.isEmpty)
    }
  }
  @Test func changingOptionsEndsAnUnfinishedPreview() async throws {
    try await withPanel { panel in
      panel.send("Ask what is a cut?", voice: true)
      try await ready(panel)
      #expect(panel.plans.count == 1)
      panel.showSettings()
      #expect(panel.settings && panel.plans.isEmpty)
      panel.speech = .ultra
      panel.speech = .parakeet
      panel.speech = .apple
      await Task.yield()
      #expect(!panel.modelInstalled && panel.speech == .apple)
      #expect(panel.note.isEmpty)
      panel.showSettings()
      #expect(!panel.settings)
    }
  }
}
