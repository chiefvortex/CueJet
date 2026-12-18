import CueCore
import Foundation

// Pair by source, voice, row and clip length. Reject partial or mismatched runs.
func replayReport(folder: URL) throws {
  func read(_ name: String) throws -> Report {
    let data = try Data(contentsOf: folder.appending(path: name + ".json"))
    let report = try JSONDecoder().decode(Report.self, from: data)
    let parser = CommandParser.standard
    for (index, trial) in report.observations.enumerated() {
      guard trial.ms.isFinite, trial.ms >= 0,
        parser.parse(trial.transcript).id == trial.resolved
      else {
        throw CueError.message("Timing or route changed in \(name), row \(index+1).")
      }
    }
    return report
  }
  func printTimes(_ title: String, _ times: [Double]) throws {
    guard let s = Summary(times) else { throw CueError.message("Missing or invalid timing data.") }
    print(
      title, String(format: "n=%d   p50 %.3f   p95 %.3f   max %.3f ms", s.n, s.p50, s.p95, s.max))
  }
  var fast = [Trial]()
  var baseline = [Trial]()
  var matches = 0
  var shorter = 0
  var completed = 0
  var fromSignal = [Double]()
  var originalSignal = [Double]()
  for name in ["voice", "extra"] {
    let x = try read("draft-" + name)
    let y = try read("paced-" + name)
    let expected = try Case.load("Benchmarks/" + name + ".tsv")
    guard x.source == "v3", x.source == y.source, !expected.isEmpty,
      x.observations.count == y.observations.count,
      x.observations.count.isMultiple(of: expected.count), !x.observations.isEmpty
    else {
      throw CueError.message("Incomplete pair for " + name)
    }
    var seen = Set<String>()
    for (index, pair) in zip(x.observations, y.observations).enumerated() {
      let (a, b) = pair
      let row = index % expected.count
      guard a.voice == b.voice, a.expected == b.expected, a.expected == expected[row].name,
        !a.voice.isEmpty, a.usedDraft != nil, b.usedDraft == false,
        seen.insert(a.voice + "/" + String(row)).inserted,
        let duration = a.clipMS, duration > 0, a.clipMS == b.clipMS,
        let gap = a.quietMS, gap >= 0, gap <= duration, a.quietMS == b.quietMS
      else {
        throw CueError.message("Unmatched recordings for " + name + " at row " + String(index + 1))
      }
      fromSignal.append(gap + a.ms)
      originalSignal.append(gap + b.ms)
      if a.resolved == b.resolved { matches += 1 }
      if a.correct && b.correct {
        completed += 1
        if a.ms < b.ms { shorter += 1 }
      }
    }
    fast += x.observations
    baseline += y.observations
  }
  let positive = fast.filter { !["reject", "stop"].contains($0.expected) }
  print(
    "Correct with draft", fast.filter(\.correct).count, "of", fast.count,
    "· without", baseline.filter(\.correct).count, "· same decisions", matches)
  print("Positive commands", positive.filter(\.correct).count, "of", positive.count)
  print(
    "Draft used", fast.filter { $0.usedDraft == true }.count,
    "· shorter release time on mutually correct clips", shorter, "of", completed)
  try printTimes("Release, with draft", fast.map(\.ms))
  try printTimes("Release, without draft", baseline.map(\.ms))
  try printTimes("From signal end, with draft", fromSignal)
  try printTimes("From signal end, without draft", originalSignal)
  try printTimes("Quiet at end", fast.compactMap(\.quietMS))
  let original = try [read("v3"), read("extra")]
  try printTimes("Unpaced full decode + route", original.flatMap(\.observations).map(\.ms))
  let presses = original.flatMap(\.verifiedPressMS)
  if !presses.isEmpty { try printTimes("Unpaced full decode to test button", presses) }

  // Preserve support for smaller v3-only runs. An Ultra run must contain all three lists.
  let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
  guard files.contains(where: { $0.hasPrefix("ultra-") && $0.hasSuffix(".json") }) else { return }
  var full = [Trial]()
  var paced = [Trial]()
  var signal = [Double]()
  var delayed = [Trial]()
  var delayedSignal = [Double]()
  var identical = 0
  var shorterOnCorrect = 0
  var mutual = 0
  var same = 0
  for (name, voices) in [
    ("voice", ["Daniel", "Karen", "Rishi", "Samantha"]),
    ("extra", ["Aman", "Moira", "Samantha"]),
    ("rapid", ["Aman", "Daniel", "Karen", "Moira", "Rishi", "Samantha"]),
  ] {
    let list = try Case.load("Benchmarks/\(name).tsv")
    let x = try read("ultra-" + name)
    let y = try read("ultra-paced-" + name)
    let z = try read("ultra-wait-" + name)
    let count = voices.count * list.count
    guard count > 0, x.source == "ultra", y.source == "ultra", z.source == "ultra",
      x.observations.count == count, y.observations.count == count, z.observations.count == count
    else {
      throw CueError.message("Incomplete Ultra pair for " + name)
    }
    for i in 0..<count {
      let a = x.observations[i]
      let b = y.observations[i]
      let c = z.observations[i]
      guard a.voice == voices[i / list.count], a.voice == b.voice,
        a.expected == list[i % list.count].name, a.expected == b.expected,
        a.usedDraft == nil, b.usedDraft != nil, let clip = b.clipMS, clip > 0,
        let quiet = b.quietMS, quiet >= 0, quiet <= clip,
        c.usedDraft == false, c.voice == b.voice, c.expected == b.expected,
        c.clipMS == clip, c.quietMS == quiet
      else {
        throw CueError.message("Unmatched Ultra recording in \(name), row \(i+1).")
      }
      if a.resolved == b.resolved { same += 1 }
      if b.resolved == c.resolved { identical += 1 }
      if b.correct && c.correct {
        mutual += 1
        if b.ms < c.ms { shorterOnCorrect += 1 }
      }
      signal.append(b.ms + quiet)
      delayedSignal.append(c.ms + quiet)
    }
    full += x.observations
    paced += y.observations
    delayed += z.observations
  }
  let actions = paced.filter { !["reject", "stop"].contains($0.expected) }
  print(
    "Ultra correct", paced.filter(\.correct).count, "of", paced.count,
    "· unpaced", full.filter(\.correct).count, "· same decisions", same)
  print(
    "Ultra positive commands", actions.filter(\.correct).count, "of", actions.count,
    "· drafts used", paced.filter { $0.usedDraft == true }.count)
  try printTimes("Ultra full decode + route", full.map(\.ms))
  try printTimes("Ultra from signal end", signal)
  try printTimes("Ultra release", paced.map(\.ms))
  try printTimes("Ultra quiet at end", paced.compactMap(\.quietMS))
  print(
    "Ultra without drafts correct", delayed.filter(\.correct).count, "· same decisions", identical,
    "· shorter release time with drafts", shorterOnCorrect, "of", mutual)
  try printTimes("Ultra from signal end without drafts", delayedSignal)
  try printTimes("Ultra release without drafts", delayed.map(\.ms))
}
