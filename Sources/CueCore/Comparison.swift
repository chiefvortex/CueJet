import Decision
import Foundation

public struct PairedScore: Sendable {
  public static let header = "trial\tlabel\tcuejet_ms\tcuejet_ok\tskydive_ms\tskydive_ok"
  public private(set) var count = 0
  public private(set) var leftCorrect = 0
  public private(set) var rightCorrect = 0
  public private(set) var leftWins = 0
  public private(set) var rightWins = 0
  public private(set) var leftTimes: [Double] = []
  public private(set) var rightTimes: [Double] = []
  public private(set) var pairedDeltas: [Double] = []

  public init(tsv: String) throws {
    let rows = tsv.split(whereSeparator: \.isNewline).map(String.init)
    guard rows.first == Self.header, rows.count > 1 else {
      throw CueError.message("Fill at least one paired trial using Benchmarks/paired.tsv.")
    }
    var seen = Set<String>()
    for (offset, row) in rows.dropFirst().enumerated() {
      let cells = row.components(separatedBy: "\t")
      guard cells.count == 6, !cells[0].isEmpty, seen.insert(cells[0]).inserted,
        !cells[1].isEmpty, let a = Double(cells[2]), let b = Double(cells[4]),
        a > 0, b > 0, a <= 60000, b <= 60000,
        ["1", "0"].contains(cells[3]), ["1", "0"].contains(cells[5])
      else {
        throw CueError.message(
          "Check row \(offset+2). Use unique trial IDs, a label, positive ms up to 60000 and 0 or 1 for success."
        )
      }
      let ours = cells[3] == "1"
      let theirs = cells[5] == "1"
      let left = UInt64((a * 1000).rounded())
      let right = UInt64((b * 1000).rounded())
      count += 1
      if ours { leftCorrect += 1 }
      if theirs { rightCorrect += 1 }
      if preferred(ours, theirs, left, right) { leftWins += 1 }
      if preferred(theirs, ours, right, left) { rightWins += 1 }
      if ours && theirs {
        leftTimes.append(a)
        rightTimes.append(b)
        pairedDeltas.append(b - a)
      }
    }
  }

  public var report: String {
    func latency(_ series: [Double]) -> String {
      guard let stats = Summary(series) else { return "no paired successes" }
      return String(format: "p50 %.2f ms · p95 %.2f ms", stats.p50, stats.p95)
    }
    let faster = pairedDeltas.filter { $0 > 0 }.count
    return """
      Matched tasks  \(count)
      CueJet   \(leftCorrect)/\(count) correct   \(leftWins) wins   \(latency(leftTimes))
      Skydive  \(rightCorrect)/\(count) correct   \(rightWins) wins   \(latency(rightTimes))
      CueJet was quicker on \(faster)/\(pairedDeltas.count) pairs where both succeeded.
      Wins prioritize correctness. Latencies include only paired successes.
      """
  }
}
