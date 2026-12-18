import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

public enum Operation: Sendable {
  case launch(URL)
  case command(Shortcut, UUID)
  case resolveMarker(UUID, UInt64)
  case text(String, UUID)
  case highlight(Candidate)
  case press(Candidate, UUID)
  case answer(String)
  case windowQuestion(String)
}
public struct Plan: Sendable {
  public let intent: Intent
  public let operation: Operation
  public let target: Client?
  public let created: UInt64
  public let voice: Bool
  public let inferred: Bool
  public let verified: Bool
  public var review: Bool {
    Policy.needsReview(intent, voice: voice, inferred: inferred, verified: verified)
  }
  public static func markerPreview(in client: Client, id: UUID, frame: UInt64, voice: Bool) -> Plan
  {
    Plan(
      intent: .key(.marker), operation: .resolveMarker(id, frame), target: client,
      created: Tick.now, voice: voice, inferred: false, verified: false)
  }
  public var detail: String {
    switch operation {
    case .press(let item, _), .highlight(let item):
      return [target?.name, item.detail, item.label].compactMap { $0 }.joined(separator: "  ·  ")
    case .command, .text: return target?.name ?? "No active window"
    case .resolveMarker(_, let frame): return "Resolve API · Voice test · Frame \(frame)"
    case .launch(let url): return url.lastPathComponent
    case .answer: return "On device"
    case .windowQuestion: return "Named buttons only"
    }
  }
}

@MainActor
public final class Desktop {
  public let reader = DesktopReader()
  public init() {}
  public static func frontmost() -> Client? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      let id = app.bundleIdentifier
    else { return nil }
    return Client(pid: app.processIdentifier, bundle: id, name: app.localizedName ?? id)
  }

  public static func destination(_ app: LaunchItem) -> URL? {
    for id in app.bundleIDs {
      if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
    }
    return nil
  }
  public static func destination(_ folder: Folder) -> URL? {
    let kind: FileManager.SearchPathDirectory =
      switch folder {
      case .downloads: .downloadsDirectory
      case .desktop: .desktopDirectory
      case .documents: .documentDirectory
      case .pictures: .picturesDirectory
      case .music: .musicDirectory
      case .movies: .moviesDirectory
      case .applications: .applicationDirectory
      }
    return FileManager.default.urls(
      for: kind, in: folder == .applications ? .localDomainMask : .userDomainMask
    ).first
  }

  public func plans(
    for intent: Intent, in client: Client?, voice: Bool = false, inferred: Bool = false,
    guideOnly: Bool = false, verified: Bool = false, useOCR: Bool = false
  ) async throws -> [Plan] {
    let t = Tick.now
    func make(_ kind: Intent, _ operation: Operation, suggested: Bool = false) -> Plan {
      Plan(
        intent: kind, operation: operation, target: client, created: t, voice: voice,
        inferred: inferred || suggested, verified: verified)
    }
    if intent.needsClient && (client?.protected != false || client != Self.frontmost()) {
      throw CueError.message("Select a supported app and try again.")
    }
    switch intent {
    case .open(let app):
      guard let url = Self.destination(app) else {
        throw CueError.message(app.title + " isn’t installed.")
      }
      return [make(intent, .launch(url))]
    case .folder(let folder):
      guard let url = Self.destination(folder) else {
        throw CueError.message("Folder unavailable.")
      }
      return [make(intent, .launch(url))]
    case .key(let shortcut):
      guard let client, shortcut.supports(client) else {
        throw CueError.message(
          shortcut.isEdit
            ? "Open a timeline in Resolve, Premiere or Final Cut first."
            : "This shortcut doesn’t apply here.")
      }
      let token = try await reader.prepareKey(in: client)
      return [make(intent, .command(shortcut, token))]
    case .insert(let text):
      guard let client else { return [] }
      let token = try await reader.prepareInsert(in: client)
      return [make(intent, .text(text, token))]
    case .show(let query), .click(let query):
      guard let client else { return [] }
      let wantsPress: Bool
      if case .click = intent { wantsPress = !guideOnly } else { wantsPress = false }
      var observation: Observation
      do { observation = try await reader.scan(client) } catch {
        guard useOCR && !Task.isCancelled else { throw error }
        observation = Observation(candidates: [], inspected: 0, elapsed: 0)
      }
      try Task.checkCancellation()
      let items = observation.candidates
      let actionable = items.filter(\.clickable)
      let preferred = Match(
        query: query, candidates: wantsPress ? actionable : items, partial: observation.partial)
      if let item = preferred.exact {
        return [
          make(
            wantsPress ? .click(item.label) : .show(item.label),
            wantsPress ? .press(item, observation.generation) : .highlight(item))
        ]
      }
      var choices = preferred.choices
      if choices.isEmpty, wantsPress { choices = Match(query: query, candidates: items).choices }
      if choices.isEmpty && useOCR {
        guard client == Self.frontmost() else {
          throw CueError.message("The active window changed.")
        }
        let visual = try await OpticalReader.read(client)
        choices = Match(query: query, candidates: visual).choices
      }
      guard !choices.isEmpty else {
        throw CueError.message("No matching control in " + client.name + ".")
      }
      return choices.map { item in
        let press = wantsPress && item.clickable
        return make(
          press ? .click(item.label) : .show(item.label),
          press ? .press(item, observation.generation) : .highlight(item), suggested: true)
      }
    case .ask(let query): return [make(intent, .answer(query))]
    case .windowQuestion(let query): return [make(intent, .windowQuestion(query))]
    case .numbers:
      guard let client else { return [] }
      let result = try await reader.scan(client)
      let displays = NSScreen.screens.map(\.frame)
      let top = displays.first?.maxY ?? 0
      let items = result.candidates.filter { item in
        let point = CGPoint(x: item.frame.midX, y: top - item.frame.midY)
        return item.clickable && displays.contains { $0.contains(point) }
      }.prefix(20)
      guard !items.isEmpty else {
        throw CueError.message("No named buttons here. Try another window.")
      }
      return items.map { item in
        make(
          guideOnly ? .show(item.label) : .click(item.label),
          guideOnly ? .highlight(item) : .press(item, result.generation), suggested: true)
      }
    case .unknown, .stop: return []
    }
  }

  public func commit(_ plan: Plan, approved: Bool, background: Bool = false) async throws -> String
  {
    try Task.checkCancellation()
    guard
      Policy.authorize(
        plan.intent, expected: plan.target, current: Self.frontmost(), since: plan.created,
        voice: plan.voice, inferred: plan.inferred, verified: plan.verified, approved: approved)
    else {
      throw CueError.message("The preview expired or the target changed. Ask again.")
    }
    switch plan.operation {
    case .resolveMarker:
      throw CueError.message("The marker lab cannot send keyboard shortcuts.")
    case .launch(let url):
      if url.pathExtension == "app" {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !background
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
      } else {
        guard NSWorkspace.shared.open(url) else {
          throw CueError.message("Finder didn’t open the folder.")
        }
      }
      return (background && url.pathExtension == "app")
        ? "Opened in background" : "Opened " + url.deletingPathExtension().lastPathComponent
    case .command(let key, let token):
      guard let client = plan.target, key.supports(client) else {
        throw CueError.message("Wrong target.")
      }
      try await reader.verifyKey(key, generation: token, target: client)
      try Task.checkCancellation()
      try Self.send(key, to: client)
      return "Sent to " + client.name
    case .press(let item, let id):
      guard let client = plan.target else { throw CueError.message("No target.") }
      try await reader.press(item, generation: id, target: client)
      return "Pressed " + item.label
    case .text(let text, let token):
      guard let client = plan.target else { throw CueError.message("No target.") }
      try await reader.insert(text, generation: token, target: client)
      return "Inserted in " + client.name
    case .highlight(let item): return "Showing " + item.label
    case .answer(let query): return try await LocalReasoning.answer(query)
    case .windowQuestion(let query):
      guard let client = plan.target else { throw CueError.message("Select an app window.") }
      let result = try await reader.scan(client)
      try Task.checkCancellation()
      guard Self.frontmost() == client else { throw CueError.message("Target changed.") }
      return try await LocalReasoning.explain(
        query, in: client.name, labels: result.candidates.filter(\.clickable).map(\.label))
    }
  }

  private static func send(_ key: Shortcut, to client: Client) throws {
    guard Self.frontmost() == client else { throw CueError.message("The target changed.") }
    let source = CGEventSource(stateID: .privateState)
    let (code, flags): (Int, CGEventFlags) =
      switch key {
      case .find: (kVK_ANSI_F, .maskCommand)
      case .nextTab: (kVK_Tab, .maskControl)
      case .previousTab: (kVK_Tab, [.maskControl, .maskShift])
      case .newTab: (kVK_ANSI_T, .maskCommand)
      case .zoomIn: (kVK_ANSI_Equal, .maskCommand)
      case .zoomOut: (kVK_ANSI_Minus, .maskCommand)
      case .undo: (kVK_ANSI_Z, .maskCommand)
      case .redo: (kVK_ANSI_Z, [.maskCommand, .maskShift])
      case .play: (kVK_Space, [])
      case .markIn: (kVK_ANSI_I, [])
      case .markOut: (kVK_ANSI_O, [])
      case .marker: (kVK_ANSI_M, [])
      case .nextFrame: (kVK_RightArrow, [])
      case .previousFrame: (kVK_LeftArrow, [])
      case .forward: (kVK_ANSI_L, [])
      case .reverse: (kVK_ANSI_J, [])
      case .pause: (kVK_ANSI_K, [])
      case .scrollDown: (kVK_PageDown, [])
      case .scrollUp: (kVK_PageUp, [])
      }
    guard
      let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true),
      let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false)
    else {
      throw CueError.message("Couldn’t create the shortcut.")
    }
    down.flags = flags
    up.flags = flags
    down.postToPid(client.pid)
    up.postToPid(client.pid)
  }
}
