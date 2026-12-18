import Decision
import Foundation

/// Explicit, local names for existing editor keys. Never store audio or learn from a miss.
public struct TimelinePhrases: Sendable {
  public private(set) var items = [String: Shortcut]()
  public var stored: [String: String] { items.mapValues(\.rawValue) }

  public init(saved: [String: String] = [:]) {
    // A newly added built-in command takes priority over a previously saved name.
    for name in saved.keys.sorted() {
      guard let raw = saved[name], let key = Shortcut(rawValue: raw),
        name == CommandParser.norm(name)
      else { continue }
      if allowed(name, key: key, practice: true, parser: .standard) {
        items[name] = key
      }
    }
  }

  private static func simple(_ raw: String) -> Bool {
    guard raw.utf8.count <= 160, !raw.contains(where: \.isNewline),
      !raw.contains("?"), !raw.contains(";")
    else { return false }
    let name = CommandParser.norm(raw)
    let words = name.split(separator: " ")
    guard (3...48).contains(name.count), (1...6).contains(words.count),
      name.allSatisfy({ $0.isLetter || $0 == " " }),
      let first = words.first,
      ![
        "ask", "open", "switch", "launch", "go", "show", "type", "insert", "dictate",
        "click", "press", "point", "highlight", "where", "what", "how", "why", "delete",
        "send", "quit", "run",
      ].contains(String(first))
    else { return false }
    return LocalReasoning.canSuggest(name, enabled: true)
  }

  public func allowed(_ raw: String, key: Shortcut, practice: Bool, parser: CommandParser) -> Bool {
    guard raw.utf8.count <= 160 else { return false }
    let free = parser.parse(raw) == .unknown && items[CommandParser.norm(raw)] == nil
    return canSavePhrase(
      practice, free, Self.simple(raw), key.isEdit, UInt32(clamping: items.count))
  }

  @discardableResult
  public mutating func add(_ raw: String, key: Shortcut, practice: Bool, parser: CommandParser)
    -> Bool
  {
    guard allowed(raw, key: key, practice: practice, parser: parser) else { return false }
    items[CommandParser.norm(raw)] = key
    return true
  }

  public mutating func remove(_ name: String) {
    items.removeValue(forKey: CommandParser.norm(name))
  }

  public func match(_ raw: String, direct: Intent) -> Shortcut? {
    guard direct == .unknown, !items.isEmpty, Self.simple(raw) else { return nil }
    return items[CommandParser.norm(raw)]
  }
}
