import Foundation
import Testing

@testable import CueCore

struct CommandTests {
  let parser = CommandParser.standard
  @Test(arguments: ["voice.tsv", "extra.tsv", "rapid.tsv"])
  func publishedCases(_ file: String) throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let lines = try String(contentsOf: root.appending(path: "Benchmarks/" + file), encoding: .utf8)
      .split(separator: "\n")
    #expect(lines.count >= 30)
    for row in lines {
      let fields = row.split(separator: "\t")
      try #require(fields.count == 2)
      let text = String(fields[1])
      #expect(parser.parse(text).id == String(fields[0]), "Unexpected route for \(text)")
    }
  }
  @Test(arguments: [
    "  ", "then open Finder", "Please don't open Notes", "do not zoom in",
    "Go to Finder then click Preview", "Open Downloads\nOpen Photos", "I said press play",
    "Click here", "Press it", "Click the button", "Click preview and open Finder", "Open a site",
    String(repeating: "A", count: 5000),
  ])
  func abstainsOnUnclearInput(_ input: String) {
    #expect(parser.parse(input) == .unknown)
  }

  @Test(arguments: [
    "Do not launch Finder", "Please don’t open Slack", "If the browser is open click preview",
    "Never zoom", "Open Safari or Chrome", "Play and pause", "Wait until the export ends",
  ])
  func neverSuggestOnNegativeOrConditionalRequest(_ text: String) {
    #expect(!LocalReasoning.canSuggest(text, enabled: true))
  }
  @Test func inferenceIsOptional() {
    #expect(!LocalReasoning.canSuggest("Launch my editor", enabled: false))
    #expect(LocalReasoning.canSuggest("Launch my editor", enabled: true))
  }
  @Test func textIsNotReinterpreted() {
    #expect(parser.parse("Type Open Figma!") == .insert("Open Figma!"))
    #expect(parser.parse("Insert 42%\nhello") == .insert("42%\nhello"))
    #expect(parser.parse("Ask where is Save?") == .ask("where is Save?"))
    #expect(parser.parse("TYPE Text with UPPERCASE.") == .insert("Text with UPPERCASE."))
  }
  @Test func unknownOrConflictingAliasesDoNotChoose() {
    let parser = CommandParser(items: [
      LaunchItem("one", "Editor 1", ["one"], ["Editor"]),
      LaunchItem("two", "Editor 2", ["two"], ["Editor"]),
    ])
    #expect(parser.parse("open Editor") == .unknown)
    #expect(parser.parse("Open editor 2").id == "open.two")
  }
  @Test func transcriptionSpacing() {
    #expect(parser.parse("Open   Da Vinci Resolve.").id == "open.resolve")
    #expect(parser.parse("ShowFinder.").id == "open.finder")
    #expect(parser.parse("  OPEN Figma, please!  ").id == "open.figma")
    #expect(parser.parse("Come back to the Finder.").id == "reject")
  }
  @Test func explicitFolderAndAppAreDistinct() {
    #expect(parser.parse("Open Music folder") == .folder(.music))
    #expect(parser.parse("Open Music").id == "open.music")
  }
  @Test(arguments: LaunchItem.defaults)
  func everyBuiltinHasAWorkingTitle(_ app: LaunchItem) {
    #expect(parser.parse("Open " + app.title) == .open(app))
  }
  @Test(arguments: Shortcut.allCases)
  func everyShortcutRoundTrips(_ shortcut: Shortcut) {
    for phrase in shortcut.labels { #expect(parser.parse(phrase) == .key(shortcut)) }
  }
}

struct MatchingTests {
  let library = Candidate(id: 1, label: "Library")
  let librarySettings = Candidate(id: 2, label: "Library Settings")
  @Test func exactPrecedesPartial() {
    let result = Match(query: " library! ", candidates: [librarySettings, library])
    #expect(result.exact == library)
    #expect(result.choices == [library, librarySettings])
  }
  @Test func ambiguousLabelsAlwaysRequireSelection() {
    let result = Match(
      query: "Library", candidates: [library, Candidate(id: 3, label: "LIBRARY…")])
    #expect(result.exact == nil)
    #expect(result.choices.count == 2)
  }
  @Test func missingAndPartialLabels() {
    #expect(Match(query: "Details", candidates: [library]).choices.isEmpty)
    #expect(Match(query: "Lib", candidates: [library]).exact == nil)
    #expect(Match(query: "Library", candidates: [library], partial: true).exact == nil)
    #expect(Match(query: "..", candidates: [library]).choices.isEmpty)
  }
  @Test func tooManyChoicesRemainAmbiguous() {
    let candidates = (0..<1000).map { Candidate(id: $0, label: "Close") }
    let result = Match(query: "Close", candidates: candidates)
    #expect(result.choices.count == 8)
    #expect(result.exact == nil)
  }
}

struct GuideTests {
  @Test func questionsStaySeparate() {
    let parser = CommandParser.standard
    #expect(
      parser.parse("Ask screen where can I export?") == .windowQuestion("where can I export?"))
    #expect(parser.parse("Ask what is a marker?") == .ask("what is a marker?"))
    #expect(parser.parse("Show numbers") == .numbers)
    #expect(parser.parse("Show numbers").needsClient)
    #expect(parser.parse("Ask screen Which button?").needsClient)
    #expect(!parser.parse("Ask which button?").needsClient)
  }
  @Test func installedAppsPreserveCoreRoutes() async {
    let p = await AppInventory.catalog()
    #expect(p.parse("Open Finder").id == "open.finder")
    #expect(p.parse("Open my desktop folder").id == "folder.desktop")
    #expect(p.parse("Open System Settings") == .unknown)
    #expect(p.parse("Open Terminal") == .unknown)
    #expect(p.parse("Open CueJet") == .unknown)
  }
}
