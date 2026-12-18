import AppKit
import CueCore
import Foundation

struct Case {
  let name: String
  let phrase: String
  let index: Int
  var file: String { String(format: "%03d.aiff", index + 1) }
  static func load(_ path: String) throws -> [Case] {
    let data = try String(contentsOfFile: path, encoding: .utf8)
    return try data.split(whereSeparator: \.isNewline).enumerated().map { i, row in
      let parts = row.split(separator: "\t")
      guard parts.count == 2 else { throw CueError.message("Invalid TSV row \(i+1).") }
      return Case(name: String(parts[0]), phrase: String(parts[1]), index: i)
    }
  }
}

struct Trial: Codable {
  let voice: String
  let expected: String
  let resolved: String
  let transcript: String
  let ms: Double
  var usedDraft: Bool? = nil
  var clipMS: Double? = nil
  var quietMS: Double? = nil
  var correct: Bool { expected == resolved }
}
struct Report: Codable {
  let source: String
  let preparationMS: Double
  let observations: [Trial]
  let verifiedPressMS: [Double]
  var summary: String {
    let correct = observations.filter(\.correct).count
    let wrong = observations.filter { !$0.correct && $0.resolved != "reject" }.count
    let unhandled = observations.count - correct - wrong
    func stats(_ summary: Summary?) -> String {
      guard let s = summary else { return "no samples" }
      return String(format: "n=%d   p50 %.2f    p95 %.2f    max %.2f", s.n, s.p50, s.p95, s.max)
    }
    let times = Summary(observations.map(\.ms))
    let buttons = Summary(verifiedPressMS)
    return """
      \(source)   \(correct)/\(observations.count) correct   \(wrong) mismatches   \(unhandled) unanswered
      Load ms   \(preparationMS)
      Decode + route ms   \(stats(times))
      Release to button ms   \(stats(buttons))
      """
  }
}

@main struct Bench {
  static let usage = """
    cuebench buttons [count]    Test a separate offscreen macOS window
    cuebench fixture            Show a harmless window for a manual comparison
    cuebench routes [tsv]       Check the command parser on typed phrases
    cuebench voice <folder> [v3|ultra|v2|apple] [--locale en_IN] [--tsv path] [--model path] [--json path] [--buttons] [--paced] [--draft [--original-pause]] [--wav] [--warm clip|--prime]
    cuebench compare <tsv>     Score measured paired attempts, including wrong answers
    cuebench resolve <events.tsv> <observations.jsonl>  Check real Resolve outcomes
    cuebench report [folder]   Check the paired replay data and calculate timings
    cuebench install [v3|ultra] Download one selected speech model
    cuebench local              Check optional on-device language model routing
    """
  @MainActor static func main() async {
    do {
      try await run(Array(CommandLine.arguments.dropFirst()))
    } catch {
      FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
      exit(1)
    }
  }
  @MainActor static func run(_ args: [String]) async throws {
    if Bundle.main.bundleIdentifier == "dev.cuejet.bench",
      args.first == nil || args.first?.hasPrefix("-psn_") == true
    {
      Fixture.start(visible: true)
      return
    }
    let parser = CommandParser.standard
    switch args.first {
    case "--child": Fixture.start(visible: false)
    case "fixture": Fixture.start(visible: true)
    case "buttons":
      let n = args.count > 1 ? Int(args[1]) ?? 0 : 100
      guard (1...1000).contains(n) else { throw CueError.message("Use 1 to 1000 trials.") }
      try await FixtureDriver().run(count: n)
    case "routes":
      let cases = try Case.load(args.count > 1 ? args[1] : "Benchmarks/voice.tsv")
      var hits = 0
      for test in cases {
        let actual = parser.parse(test.phrase).id
        print(
          test.phrase, actual, actual == test.name ? "ok" : "wanted " + test.name, separator: "\t")
        if test.name == actual { hits += 1 }
      }
      print("\(hits)/\(cases.count) typed routes")
      if hits != cases.count { throw CueError.message("Route mismatch.") }
    case "voice":
      try await voice(args)
    case "report":
      try replayReport(folder: URL(filePath: args.count > 1 ? args[1] : "Docs/results"))
    case "resolve":
      guard args.count == 3 else { throw CueError.message(usage) }
      let report = try ResolveReport(
        events: String(contentsOfFile: args[1], encoding: .utf8),
        observations: String(contentsOfFile: args[2], encoding: .utf8))
      print(report.report)
    case "compare":
      guard args.count == 2 else { throw CueError.message(usage) }
      let pairs = try PairedScore(tsv: String(contentsOfFile: args[1], encoding: .utf8))
      print(pairs.report)
    case "local":
      guard LocalReasoning.available else {
        throw CueError.message("On-device language model unavailable.")
      }
      for prompt in [
        "Take me to the app I use for making vector designs, Figma", "Do not launch Finder",
        "Switch over to Resolve",
      ] {
        let t = Tick.now
        let intent = try await LocalReasoning.proposal(prompt, for: nil)
        print(prompt, intent?.id ?? "none", Tick.ms(t))
      }
      print(try await LocalReasoning.answer("What shortcut is used to find text on a Mac?"))
    case "install":
      let name = args.count == 2 ? args[1] : "v3"
      guard args.count < 3, let model = ParakeetModel(rawValue: name), model != .v2 else {
        throw CueError.message(usage)
      }
      try await ParakeetSession(model: model).prepare(download: true)
      print("Parakeet", name, "is ready.")
    default:
      print(usage)
    }
  }
  @MainActor static func voice(_ args: [String]) async throws {
    guard args.count >= 2 else { throw CueError.message(usage) }
    func opt(_ arg: String) -> String? {
      guard let n = args.firstIndex(of: arg), n + 1 < args.count else { return nil }
      return args[n + 1]
    }
    let clips = URL(filePath: args[1])
    let source = args.count > 2 && !args[2].hasPrefix("-") ? args[2] : "v3"
    guard ["v2", "v3", "ultra", "apple"].contains(source) else { throw CueError.message(usage) }
    if args.contains("--draft") && (!args.contains("--paced") || source == "apple") {
      throw CueError.message("Use --draft with --paced and a Parakeet model.")
    }
    if args.contains("--original-pause") && !args.contains("--draft") {
      throw CueError.message("Use --original-pause only with --paced --draft.")
    }
    let model = opt("--model").map { URL(filePath: $0) }
    let engine = ParakeetSession(model: ParakeetModel(rawValue: source) ?? .v3, directory: model)
    let cases = try Case.load(opt("--tsv") ?? "Benchmarks/voice.tsv")
    let voices = try FileManager.default.contentsOfDirectory(
      at: clips, includingPropertiesForKeys: [.isDirectoryKey]
    )
    .filter { $0.hasDirectoryPath && !$0.lastPathComponent.hasPrefix(".") }.sorted {
      $0.path < $1.path
    }
    guard !voices.isEmpty, !cases.isEmpty else { throw CueError.message("No fixtures.") }
    let buttons = args.contains("--buttons") ? FixtureDriver() : nil
    defer { buttons?.stop() }
    try buttons?.start()
    let locale = opt("--locale") ?? "en_IN"
    let parser = CommandParser.standard
    let start = Tick.now
    if source != "apple" { try await engine.prepare() }
    if args.contains("--prime") {
      guard source != "apple", !args.contains("--warm") else {
        throw CueError.message("Use --prime alone with a Parakeet model.")
      }
      guard await engine.primeIfIdle(current: true, busy: false) else {
        throw CueError.message("Decoder warm-up did not complete.")
      }
    }
    let load = Tick.ms(start)
    if let warm = opt("--warm"), source != "apple" {
      _ = try await engine.transcribe(samples: LocalMic.samples(from: URL(filePath: warm)))
    }
    var records = [Trial]()
    var times = [Double]()
    for voice in voices {
      for test in cases {
        let file = args.contains("--wav") ? String(test.file.dropLast(4)) + "wav" : test.file
        let path = voice.appending(path: file)
        let text: String
        let t: UInt64
        var result: SpeechResult?
        if source == "apple" {
          let asr = SpeechSession(locale: locale, hints: CommandParser.hints)
          let response = try await asr.replay(url: path, paced: args.contains("--paced"))
          text = response.text
          t = Tick.now - UInt64(response.tailMS * 1e6)
        } else if args.contains("--paced") {
          let response = try await LocalMic.replay(
            path, engine: engine, drafts: args.contains("--draft"),
            originalPause: args.contains("--original-pause"))
          result = response
          text = response.text
          t = response.release
        } else {
          let frames = try await LocalMic.samples(from: path, paced: args.contains("--paced"))
          t = Tick.now
          text = try await engine.transcribe(samples: frames)
        }
        let intent = parser.parse(text)
        let ms = Tick.ms(t)
        let record = Trial(
          voice: voice.lastPathComponent, expected: test.name, resolved: intent.id,
          transcript: text, ms: ms, usedDraft: result?.usedDraft, clipMS: result?.heldMS,
          quietMS: result?.quietMS)
        records.append(record)
        if record.correct, case .click = intent, let buttons {
          times.append(try await buttons.invoke(text, origin: t))
        }
        if !record.correct { print(record.voice, test.phrase, text, intent.id, separator: " | ") }
      }
    }
    let report = Report(
      source: source, preparationMS: load, observations: records, verifiedPressMS: times)
    print(report.summary)
    if let json = opt("--json") {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(report).write(to: URL(filePath: json), options: .atomic)
    }
  }
}
