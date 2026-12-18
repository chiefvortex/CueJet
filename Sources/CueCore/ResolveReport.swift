import Decision
import Foundation

/// The marker helper confirms its own write. The separate observer scores an independent read.
public struct MarkerReceipt: Sendable {
  public let total: Double
  public let ready: Double
  public let review: Double
  public let editor: Double
  public let fromPress: Double

  public init?(
    down: UInt64, release: UInt64, preview: UInt64, confirm: UInt64, sent: UInt64, verified: UInt64
  ) {
    guard timedTrial(true, true, down, release, preview, confirm, sent, verified) else {
      return nil
    }
    total = Tick.ms(release, verified)
    ready = Tick.ms(release, preview)
    review = Tick.ms(preview, confirm)
    editor = Tick.ms(confirm, verified)
    fromPress = Tick.ms(down, verified)
  }

  public var text: String {
    String(
      format:
        "Release to marker %.1f ms\nPreview %.1f ms  ·  Review %.1f ms  ·  Resolve %.1f ms\nStart to marker %.1f ms",
      total, ready, review, editor, fromPress)
  }
}

/// Match a session in CueJet's opt-in trace to an independently observed change in Resolve.
/// Explicitly count failed attempts. No transcript is accepted as proof of a successful action.
public struct ResolveReport: Sendable {
  struct Observation: Decodable {
    var event: String
    var sid: UUID
    var action: String?
    var tagged: Bool?
    var readStart: UInt64?
    var readEnd: UInt64?
    var time: UInt64
  }

  struct Attempt {
    var times: [String: UInt64] = [:]
    var command: String?
    var state = "incomplete"
    var duplicate = false
    var missingControl = false
    var markerAPI = false
  }

  public struct Row: Sendable {
    public let command: String
    public let outcome: String
    public let voice: Bool
    public let missingControl: Bool
    public let timesMS: [String: Double]
  }

  public let rows: [Row]
  public var voice: [Row] { rows.filter(\.voice) }
  public var finished: [Row] { voice.filter { $0.outcome == "observed" } }

  public init(events: String, observations: String) throws {
    let permitted = Set([
      "key.markIn", "key.markOut", "key.marker", "key.nextFrame", "key.previousFrame",
    ])
    var trials: [UUID: Attempt] = [:]
    var order = [UUID]()
    let fields = Set([
      "down", "listening", "up", "firstPCM", "signalEnd", "inputStopped", "decoded",
      "typed", "recognized", "preview", "confirm", "posted", "failed", "expired", "startFailed",
      "wrongApp", "unmatched", "verified",
    ])
    let failures = Set(["failed", "expired", "startFailed", "wrongApp", "unmatched"])
    for row in events.split(whereSeparator: \.isNewline) where row.hasPrefix("CJ\t") {
      let parts = row.split(separator: "\t", omittingEmptySubsequences: false)
      guard parts.count == 5, let ns = UInt64(parts[1]) else {
        throw CueError.message("Invalid timing row.")
      }
      if parts[2] == "-" { continue }
      guard let id = UUID(uuidString: String(parts[2])) else {
        throw CueError.message("Invalid timing session.")
      }
      let key = String(parts[3])
      guard fields.contains(key) else { continue }
      if trials[id] == nil { order.append(id) }
      var attempt = trials[id] ?? Attempt()
      if attempt.times.updateValue(ns, forKey: key) != nil { attempt.duplicate = true }
      if key == "recognized" || key == "typed" {
        let command = String(parts[4])
        guard permitted.contains(command) else { throw CueError.message("Unknown trial command.") }
        attempt.command = command
      }
      if failures.contains(key), attempt.state == "incomplete" { attempt.state = key }
      if key == "failed", parts[4] == "noControl" { attempt.missingControl = true }
      if ["preview", "posted", "verified"].contains(key), parts[4] == "markerAPI" {
        attempt.markerAPI = true
      }
      trials[id] = attempt
    }
    var effects: [UUID: [Observation]] = [:]
    var baselines: [UUID: [Observation]] = [:]
    for row in observations.split(whereSeparator: \.isNewline) {
      let item = try JSONDecoder().decode(Observation.self, from: Data(row.utf8))
      if item.event == "baseline" {
        baselines[item.sid, default: []].append(item)
        continue
      }
      effects[item.sid, default: []].append(item)
    }
    rows = order.compactMap { id in
      guard let a = trials[id] else { return nil }
      let t = a.times
      let isVoice = t["down"] != nil && t["typed"] == nil
      let candidates = effects[id] ?? []
      let effect = candidates.first
      let initial = baselines[id] ?? []
      let baseline = initial.first
      let command = a.command ?? "—"
      let recognized =
        isVoice && !a.duplicate
        && measuredCommand(
          t["down"] ?? 0, t["listening"] ?? 0,
          t["up"] ?? 0, t["recognized"] ?? 0)
      let receipt: MarkerReceipt? =
        if recognized, a.markerAPI, a.state == "incomplete", command == "key.marker",
          let down = t["down"], let up = t["up"], let preview = t["preview"],
          let confirm = t["confirm"], let sent = t["posted"], let verified = t["verified"],
          (t["recognized"] ?? .max) <= preview
        {
          MarkerReceipt(
            down: down, release: up, preview: preview, confirm: confirm, sent: sent,
            verified: verified)
        } else { nil }
      let typedOnly = t["typed"] != nil && t["down"] == nil && t["recognized"] == nil
      let typedReceipt = editorProbe(
        typedOnly, command == "key.marker", t["typed"] ?? 0,
        t["preview"] ?? 0, t["confirm"] ?? 0, t["posted"] ?? 0, t["verified"] ?? 0)
      let match =
        !a.duplicate && candidates.count == 1 && effect?.event == "observed"
        && initial.count == 1 && baseline?.action == command
        && (!a.markerAPI || ((receipt != nil || typedReceipt) && effect?.tagged == true))
        && effect?.action == command && effect?.readEnd != nil
        && (effect?.readEnd ?? .max) <= (effect?.time ?? 0)
        && a.state == "incomplete" && t["preview"] != nil && t["confirm"] != nil
        && t["posted"] != nil
        && measuredChange(
          t["recognized"] ?? t["typed"] ?? 0, t["preview"] ?? 0, baseline?.time ?? 0,
          t["confirm"] ?? 0, t["posted"] ?? 0, effect?.readStart ?? 0, effect?.readEnd ?? 0)
      let valid = timedTrial(
        isVoice, recognized && match, t["down"] ?? 0, t["up"] ?? 0,
        t["preview"] ?? 0, t["confirm"] ?? 0, t["posted"] ?? 0, effect?.readEnd ?? 0)
      let probe = editorProbe(
        typedOnly, match, t["typed"] ?? 0, t["preview"] ?? 0,
        t["confirm"] ?? 0, t["posted"] ?? 0, effect?.readEnd ?? 0)
      var state = a.state
      if a.duplicate || candidates.count > 1 || initial.count > 1 {
        state = "ambiguous"
      } else if valid {
        state = "observed"
      } else if probe {
        state = "editorOnly"
      } else if state == "incomplete", let e = effect {
        state =
          ["noEffect", "unexpected", "targetChanged", "unconfirmed"].contains(e.event)
          ? e.event : "unverified"
      } else if !isVoice && state == "incomplete" {
        state = "typed"
      } else if receipt != nil && state == "incomplete" {
        state = "helperOnly"
      }
      var ms = [String: Double]()
      func duration(_ label: String, _ first: UInt64?, _ last: UInt64?) {
        if let first, let last, first <= last { ms[label] = Tick.ms(first, last) }
      }
      duration("startup", t["down"], t["listening"])
      if let receipt {
        ms["helperReleaseToRead"] = receipt.total
        ms["helperConfirmToRead"] = receipt.editor
      }
      duration("micStop", t["up"], t["inputStopped"])
      duration("inference", t["inputStopped"], t["decoded"])
      if recognized {
        duration("recognition", t["up"], t["recognized"])
        duration("route", t["decoded"], t["recognized"])
        duration("planning", t["recognized"], t["preview"])
      }
      duration("ready", t["up"], t["preview"])
      duration("review", t["preview"], t["confirm"])
      duration("dispatch", t["confirm"], t["posted"])
      if let signal = t["signalEnd"], let begin = t["down"], let up = t["up"],
        begin <= signal && signal <= up
      {
        duration("quietTail", signal, up)
        if recognized { duration("signalToCommand", signal, t["recognized"]) }
        if valid { duration("signalToEffect", signal, effect?.readEnd) }
      }
      if valid || probe {
        duration("editor", t["posted"], effect?.readEnd)
        duration("confirmToEffect", t["confirm"], effect?.readEnd)
      }
      if valid {
        duration("releaseToEffect", t["up"], effect?.readEnd)
        duration("pressToEffect", t["down"], effect?.readEnd)
        if let ready = ms["ready"], let after = ms["confirmToEffect"] {
          ms["excludingReview"] = ready + after
        }
      }
      return Row(
        command: command, outcome: state, voice: isVoice,
        missingControl: a.missingControl, timesMS: ms)
    }
  }

  public var report: String {
    var text = [
      "Observed voice actions \(finished.count)/\(voice.count) · typed attempts \(rows.count-voice.count)"
    ]
    for (n, row) in rows.enumerated() {
      let figures = row.timesMS.sorted { $0.key < $1.key }.map {
        "\($0.key) " + String(format: "%.2f ms", $0.value)
      }.joined(separator: " · ")
      let note = row.missingControl ? " (editor control unavailable)" : ""
      text.append(
        "\(n+1) \(row.voice ? "voice":"typed") \(row.command) \(row.outcome)" + note + "  "
          + figures)
    }
    if let s = Summary(voice.compactMap { $0.timesMS["recognition"] }) {
      text.append(
        String(
          format: "Recognized voice commands, release to match  n=%d  p50 %.2f  p95 %.2f ms", s.n,
          s.p50, s.p95))
    }
    if !finished.isEmpty { text.append("Observed voice actions only") }
    for field in [
      "startup", "ready", "review", "dispatch", "editor", "confirmToEffect", "excludingReview",
      "releaseToEffect", "signalToEffect",
      "pressToEffect",
    ] {
      if let s = Summary(finished.compactMap { $0.timesMS[field] }) {
        text.append(field + String(format: "  n=%d  p50 %.2f  p95 %.2f ms", s.n, s.p50, s.p95))
      }
    }
    return text.joined(separator: "\n")
  }
}
