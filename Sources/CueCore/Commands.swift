import CoreGraphics
import Decision
import Foundation

public struct Client: Sendable, Hashable {
  public let pid: Int32
  public let bundle: String
  public let name: String
  public init(pid: Int32, bundle: String, name: String) {
    self.pid = pid
    self.bundle = bundle
    self.name = name
  }
  public var protected: Bool {
    let blocked = [
      "com.apple.securityagent", "com.apple.keychainaccess", "com.apple.passwords",
      "com.apple.systempreferences", "com.apple.terminal", "com.googlecode.iterm2",
      "com.1password", "com.agilebits", "com.bitwarden", "org.keepass", "org.whispersystems.signal",
      "com.apple.loginwindow", "com.apple.authorizationhost", "com.apple.security.",
      "com.apple.localAuthentication".lowercased(), "dev.cuejet.app",
    ]
    let id = bundle.lowercased()
    return pid <= 0 || id.isEmpty || blocked.contains(where: id.hasPrefix)
  }
  public var editor: Bool {
    bundle.hasPrefix("com.adobe.PremierePro") || bundle == "com.blackmagic-design.DaVinciResolve"
      || bundle == "com.apple.FinalCut"
  }
  public var browser: Bool {
    [
      "com.google.Chrome", "com.apple.Safari", "com.brave.Browser", "com.browseros.BrowserClaw",
      "org.mozilla.firefox", "company.thebrowser.Browser", "com.microsoft.edgemac",
    ].contains(bundle)
  }
}

public struct LaunchItem: Sendable, Equatable {
  public let id: String
  public let title: String
  public let bundleIDs: [String]
  public let aliases: [String]
  public init(_ id: String, _ title: String, _ bundles: [String], _ aliases: [String] = []) {
    self.id = id
    self.title = title
    self.bundleIDs = bundles
    self.aliases = aliases
  }

  public static let defaults: [LaunchItem] = [
    .init(
      "resolve", "DaVinci Resolve", ["com.blackmagic-design.DaVinciResolve"],
      ["resolve", "da vinci resolve", "davinci", "da vinci"]),
    .init(
      "premiere", "Adobe Premiere Pro", (23...30).reversed().map { "com.adobe.PremierePro.\($0)" },
      ["premiere", "premiere pro", "premier pro", "adobe premiere"]),
    .init("finalcut", "Final Cut Pro", ["com.apple.FinalCut"], ["final cut"]),
    .init("figma", "Figma", ["com.figma.Desktop"]),
    .init("codex", "Codex", ["com.openai.codex"], ["chatgpt", "chat gpt", "code x", "codecs"]),
    .init("opencode", "OpenCode", ["ai.opencode.desktop"], ["open code"]),
    .init(
      "browseros", "BrowserOS Neo", ["com.browseros.BrowserClaw"],
      ["browser os neo", "browser os", "browseros"]),
    .init("obsidian", "Obsidian", ["md.obsidian"]),
    .init("finder", "Finder", ["com.apple.finder"]),
    .init("slack", "Slack", ["com.tinyspeck.slackmacgap"]),
    .init("notes", "Notes", ["com.apple.Notes"], ["apple notes"]),
    .init("music", "Music", ["com.apple.Music"], ["apple music"]),
    .init("calendar", "Calendar", ["com.apple.iCal"]),
    .init("calculator", "Calculator", ["com.apple.calculator"]),
    .init("textedit", "TextEdit", ["com.apple.TextEdit"], ["text edit"]),
    .init("safari", "Safari", ["com.apple.Safari"]),
    .init("chrome", "Google Chrome", ["com.google.Chrome"], ["chrome"]),
    .init("brave", "Brave Browser", ["com.brave.Browser"], ["brave"]),
    .init("xcode", "Xcode", ["com.apple.dt.Xcode"], ["x code"]),
    .init("mail", "Mail", ["com.apple.mail"], ["apple mail"]),
    .init("spotify", "Spotify", ["com.spotify.client"]),
    .init("photos", "Photos", ["com.apple.Photos"]),
    .init("preview", "Preview", ["com.apple.Preview"]),
    .init("reminders", "Reminders", ["com.apple.reminders"]),
    .init("vscode", "Visual Studio Code", ["com.microsoft.VSCode"], ["vs code", "v s code"]),
    .init("cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"]),
  ]
}

public enum Folder: String, CaseIterable, Sendable {
  case downloads, desktop, documents, pictures, movies, music, applications
}

public enum Shortcut: String, CaseIterable, Sendable {
  case nextTab, previousTab, newTab, find, zoomIn, zoomOut, undo, redo, scrollDown, scrollUp
  case play, markIn, markOut, marker, nextFrame, previousFrame, forward, reverse, pause

  public var labels: [String] {
    switch self {
    case .nextTab: ["next tab", "go to the next tab", "switch to next tab"]
    case .previousTab:
      ["previous tab", "last tab", "go to the previous tab", "switch to previous tab"]
    case .newTab: ["new tab", "open a new tab", "open new tab"]
    case .find: ["find on this page", "find on page", "search on this page", "find", "open find"]
    case .zoomIn: ["zoom in", "zoom in once"]
    case .zoomOut: ["zoom out", "zoom out once"]
    case .undo: ["undo", "undo that", "undo last change"]
    case .redo: ["redo", "redo that"]
    case .scrollDown: ["scroll down", "page down", "go down a page"]
    case .scrollUp: ["scroll up", "page up", "go up a page"]
    case .play: ["play timeline", "play the timeline", "play pause", "toggle playback"]
    case .markIn: ["set in point", "mark in", "set an in point", "mark in point"]
    case .markOut: ["set out point", "mark out", "set an out point", "mark out point"]
    case .marker:
      [
        "add marker", "add a marker", "drop a marker", "drop marker", "place a marker",
        "mark this frame", "mark this moment", "mark this spot", "set a marker",
        "add a timeline marker", "place a timeline marker", "drop a marker here",
      ]
    case .nextFrame: ["next frame", "one frame forward", "move forward one frame"]
    case .previousFrame: ["previous frame", "one frame back", "move back one frame"]
    case .forward: ["play forward", "shuttle forward", "play the timeline forward"]
    case .reverse:
      [
        "play backwards", "play backward", "shuttle backwards", "play the timeline backwards",
        "play in reverse",
      ]
    case .pause: ["pause timeline", "pause the timeline", "stop playback"]
    }
  }

  public var isEdit: Bool {
    switch self {
    case .play, .markIn, .markOut, .marker, .nextFrame, .previousFrame, .forward, .reverse, .pause:
      true
    default: false
    }
  }
  public func supports(_ client: Client) -> Bool {
    if client.protected { return false }
    if isEdit { return client.editor }
    if [.newTab, .previousTab, .nextTab].contains(self) {
      return client.browser || client.bundle == "com.apple.finder"
    }
    return true
  }
}

public enum Intent: Sendable, Equatable {
  case open(LaunchItem)
  case folder(Folder)
  case key(Shortcut)
  case show(String)
  case click(String)
  case insert(String)
  case ask(String)
  case windowQuestion(String)
  case numbers
  case stop
  case unknown
  public var id: String {
    switch self {
    case .open(let app): "open." + app.id
    case .folder(let folder): "folder." + folder.rawValue
    case .key(let key): "key." + key.rawValue
    case .show(let text): "show." + CommandParser.norm(text)
    case .click(let text): "click." + CommandParser.norm(text)
    case .insert: "insert"
    case .ask: "ask"
    case .windowQuestion: "screen"
    case .numbers: "numbers"
    case .stop: "stop"
    case .unknown: "reject"
    }
  }
  public var title: String {
    switch self {
    case .open(let app): "Open " + app.title
    case .folder(let folder): "Open " + folder.rawValue.capitalized
    case .key(let key): key.labels[0].prefix(1).uppercased() + key.labels[0].dropFirst()
    case .show(let name): "Show " + name
    case .click(let name): "Click " + name
    case .insert(let text): "Type “" + text + "”"
    case .ask(let text): "Ask “" + text + "”"
    case .windowQuestion(let text): "Ask about controls · " + text
    case .numbers: "Show numbers"
    case .stop: "Stop"
    case .unknown: "No exact match"
    }
  }
  public var modifies: Bool {
    switch self {
    case .click, .insert: true
    case .key(let key): key.isEdit || [.redo, .undo, .newTab].contains(key)
    default: false
    }
  }
  public var needsClient: Bool {
    switch self {
    case .click, .show, .key, .insert, .windowQuestion, .numbers: true
    default: false
    }
  }
}

public struct CommandParser: Sendable {
  public static let hints =
    LaunchItem.defaults.map(\.title) + ["mark in", "mark out", "add marker", "timeline"]
  private let lookup: [String: Intent]
  private let joined: [String: Intent]
  public static let standard = CommandParser()

  public init(items: [LaunchItem] = LaunchItem.defaults) {
    var aliases: [String: Intent] = [:]
    func add(_ phrase: String, _ intent: Intent) {
      let key = Self.norm(phrase)
      if let existing = aliases[key], existing != intent {
        aliases[key] = .unknown
      } else {
        aliases[key] = intent
      }
    }
    for item in items {
      for label in item.aliases + [item.title] {
        add(label, .open(item))
        add(label + " app", .open(item))
      }
    }
    for folder in Folder.allCases {
      if folder != .music { add(folder.rawValue, .folder(folder)) }
      add(folder.rawValue + " folder", .folder(folder))
    }
    lookup = aliases
    // ASR sometimes joins command words. Accept only an entire known phrase, never a substring.
    var noSpaces: [String: Intent] = [:]
    func compact(_ phrase: String, _ intent: Intent) {
      let key = phrase.filter { !$0.isWhitespace }
      if let known = noSpaces[key], known != intent {
        noSpaces[key] = .unknown
      } else {
        noSpaces[key] = intent
      }
    }
    for (label, intent) in aliases {
      for verb in ["open", "launch", "show", "switch to"] { compact(verb + label, intent) }
    }
    for (phrase, key) in Self.shortcuts { compact(phrase, .key(key)) }
    joined = noSpaces
  }

  private static let shortcuts: [String: Shortcut] = Dictionary(
    uniqueKeysWithValues:
      Shortcut.allCases.flatMap { shortcut in shortcut.labels.map { ($0, shortcut) } })

  public static func norm(_ text: String) -> String {
    let lower = text.lowercased()
    if lower.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 32 }),
      lower.first != " ", lower.last != " ", !lower.contains("  ")
    {
      return lower
    }
    return lower.split { $0.isWhitespace || ".,!?…:;".contains($0) }.joined(separator: " ")
  }

  public func parse(_ raw: String) -> Intent {
    guard raw.utf8.count <= 4096 else { return .unknown }
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = clean.lowercased()
    for prefix in ["type ", "insert ", "dictate ", "ask screen ", "ask about this window ", "ask "]
    where lower.hasPrefix(prefix) {
      let payload = clean.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !payload.isEmpty else { return .unknown }
      if prefix == "ask " { return .ask(payload) }
      return prefix.hasPrefix("ask") ? .windowQuestion(payload) : .insert(payload)
    }
    guard clean.count <= 160, !clean.contains(where: { $0.isNewline }) else { return .unknown }
    var query = Self.norm(clean)
    for prefix in ["please ", "can you ", "could you "] where query.hasPrefix(prefix) {
      query.removeFirst(prefix.count)
    }
    if query.hasSuffix(" please") { query.removeLast(7) }
    if ["stop", "cancel", "never mind", "nevermind"].contains(query) { return .stop }
    if ["show numbers", "show controls", "number the buttons", "number controls"].contains(query) {
      return .numbers
    }
    if let shortcut = Self.shortcuts[query] { return .key(shortcut) }
    for prefix in ["switch to ", "go to ", "open up ", "open ", "launch ", "bring up ", "show "]
    where query.hasPrefix(prefix) {
      var name = String(query.dropFirst(prefix.count))
      if name.hasPrefix("my ") { name.removeFirst(3) }
      if name.hasPrefix("the ") { name.removeFirst(4) }
      if let result = lookup[name] { return result }
      break
    }
    if let exact = joined[query.filter({ !$0.isWhitespace })] { return exact }
    for prefix in [
      "click on ", "click ", "press ", "show me ", "show ", "where is ", "point to ", "highlight ",
    ] where query.hasPrefix(prefix) {
      var label = String(query.dropFirst(prefix.count))
      if label.hasPrefix("the ") { label.removeFirst(4) }
      if label.hasSuffix(" button") { label.removeLast(7) }
      guard !label.isEmpty, label.count <= 80, !label.contains(" then "), !label.contains(" and "),
        !["here", "it", "there", "that", "this", "button", "the", "a", "one"].contains(label)
      else { return .unknown }
      return prefix.hasPrefix("click") || prefix == "press " ? .click(label) : .show(label)
    }
    return .unknown
  }
}

public struct Candidate: Sendable, Equatable, Identifiable {
  public let id: Int
  public let label: String
  public let detail: String
  public let frame: CGRect
  public let clickable: Bool
  public init(
    id: Int, label: String, detail: String = "", frame: CGRect = .zero, clickable: Bool = true
  ) {
    self.id = id
    self.label = label
    self.detail = detail
    self.frame = frame
    self.clickable = clickable
  }
}

public struct Match: Sendable {
  public let choices: [Candidate]
  public let exact: Candidate?
  public init(query: String, candidates: [Candidate], partial: Bool = false) {
    let key = CommandParser.norm(query)
    var results: [(UInt32, Candidate)] = []
    var count: UInt32 = 0
    if !key.isEmpty {
      for candidate in candidates {
        let text = CommandParser.norm(candidate.label)
        guard text.contains(key) else { continue }
        let same = text == key
        let score = rank(same, text.hasPrefix(key), text.contains(" " + key), true)
        results.append((score, candidate))
        if same { count += 1 }
      }
    }
    results.sort { $0.0 == $1.0 ? $0.1.id < $1.1.id : $0.0 > $1.0 }
    choices = results.prefix(8).map { $0.1 }
    exact = route(count, UInt32(clamping: results.count), partial, false) == 1 ? choices.first : nil
  }
}
