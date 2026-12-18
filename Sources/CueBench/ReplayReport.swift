import CueCore
import Foundation

// Pair by source, voice, row and clip length. Reject partial or mismatched runs.
func replayReport(folder: URL) throws {
  func read(_ name: String) throws -> Report {
    let data = try Data(contentsOf: folder.appending(path: name + ".json"))
    return try JSONDecoder().decode(Report.self, from: data)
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
  try printTimes("Unpaced full decode to test button", original.flatMap(\.verifiedPressMS))
}
