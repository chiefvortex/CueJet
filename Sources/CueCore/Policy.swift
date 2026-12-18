import Decision
import Foundation

public enum Policy {
  public static func mayAct(practice: Bool, current: Bool) -> Bool {
    canAct(practice, current, Task.isCancelled)
  }

  public static func firstModel(v3: Bool, ultra: Bool) -> ParakeetModel? {
    switch starter(v3, ultra) {
    case 1: .v3
    case 2: .ultra
    default: nil
    }
  }

  public static func isCurrentLoad(_ load: UUID, active: UUID, sameModel: Bool) -> Bool {
    showReadiness(load == active, sameModel, Task.isCancelled)
  }

  public static func needsReview(_ intent: Intent, voice: Bool, inferred: Bool, verified: Bool)
    -> Bool
  {
    requiresReview(intent.modifies, inferred, voice, verified)
  }

  public static func valid(original: Client?, now: Client?, since: UInt64) -> Bool {
    guard let original, let now else { return false }
    return canTarget(
      original.pid == now.pid, original.bundle == now.bundle, now.protected,
      UInt64(Tick.ms(since)))
  }

  public static func authorize(
    _ intent: Intent, expected: Client?, current: Client?, since: UInt64,
    voice: Bool, inferred: Bool, verified: Bool, approved: Bool,
    cancelled: Bool = Task.isCancelled
  ) -> Bool {
    let targeted = intent.needsClient
    let matches =
      targeted ? valid(original: expected, now: current, since: since) : Tick.ms(since) < 12000
    let decision = route(
      intent == .unknown || intent == .stop ? 0 : 1, 0, !matches,
      targeted && current?.protected == true)
    return canCommit(
      decision, needsReview(intent, voice: voice, inferred: inferred, verified: verified),
      approved, matches, cancelled)
  }
}

public struct Summary: Codable, Sendable {
  public let n: Int
  public let p50: Double
  public let p95: Double
  public let max: Double
  public init?(_ values: [Double]) {
    let sorted = values.sorted()
    guard let max = sorted.last, sorted.count <= 10_000_000,
      sorted.allSatisfy({ $0 >= 0 && $0.isFinite })
    else { return nil }
    n = values.count
    self.max = max
    p50 = sorted[Int(percentileIndex(UInt32(n), 50))]
    p95 = sorted[Int(percentileIndex(UInt32(n), 95))]
  }
}
