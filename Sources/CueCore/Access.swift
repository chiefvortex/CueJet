import AppKit
import ApplicationServices
import CoreGraphics
import Decision
import Foundation

public struct Observation: Sendable {
  public let candidates: [Candidate]
  public let partial: Bool
  public let inspected: Int
  public let elapsed: Double
  public let generation: UUID
  public init(
    candidates: [Candidate], partial: Bool = false, inspected: Int, elapsed: Double,
    generation: UUID = UUID()
  ) {
    self.candidates = candidates
    self.partial = partial
    self.inspected = inspected
    self.elapsed = elapsed
    self.generation = generation
  }
}

// Distinct wrappers can refer to the same native accessibility object.
struct ElementIdentity: Hashable {
  let element: AXUIElement
  static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
  func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

private enum AX {
  static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else {
      return nil
    }
    return result
  }
  static func element(_ item: CFTypeRef?) -> AXUIElement? {
    guard let item, CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
    return unsafeDowncast(item, to: AXUIElement.self)
  }
  static func unbox<T>(_ object: Any?, _ type: AXValueType, into result: inout T) -> Bool {
    guard let object = object as CFTypeRef?, CFGetTypeID(object) == AXValueGetTypeID() else {
      return false
    }
    let value = unsafeDowncast(object, to: AXValue.self)
    guard AXValueGetType(value) == type else { return false }
    return withUnsafeMutablePointer(to: &result) { AXValueGetValue(value, type, $0) }
  }
  static func window(_ app: AXUIElement) -> AXUIElement? {
    element(value(app, kAXFocusedWindowAttribute)) ?? element(value(app, kAXMainWindowAttribute))
  }
  static let keys = [
    kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPositionAttribute,
    kAXSizeAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXSubroleAttribute,
  ]
  static let pressable: Set<String> = [
    kAXButtonRole, kAXMenuButtonRole, kAXCheckBoxRole, kAXRadioButtonRole,
    kAXPopUpButtonRole, "AXLink", kAXDisclosureTriangleRole,
  ]
  static func info(_ node: AXUIElement, index: Int) -> (Candidate?, [AXUIElement])? {
    var attrs: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &attrs) == .success,
      let a = attrs as? [Any], a.count == keys.count
    else { return nil }
    let role = a[0] as? String ?? ""
    let subRole = a[7] as? String ?? ""
    guard subRole != kAXSecureTextFieldSubrole, role != kAXTextAreaRole, role != kAXTextFieldRole
    else {
      return (nil, [])
    }
    let children = (a[6] as? [AXUIElement]) ?? []
    let label = [a[1], a[2]].compactMap {
      ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    .first { !$0.isEmpty && $0.count <= 120 }
    var pos = CGPoint.zero
    var size = CGSize.zero
    guard let label, role != kAXWindowRole, role != kAXGroupRole,
      unbox(a[3], .cgPoint, into: &pos), unbox(a[4], .cgSize, into: &size),
      size.width > 0, size.height > 0
    else { return (nil, children) }
    let enabled = (a[5] as? Bool) ?? false
    return (
      Candidate(
        id: index, label: label, detail: String(role.dropFirst(2)),
        frame: CGRect(origin: pos, size: size), clickable: enabled && pressable.contains(role)),
      children
    )
  }
}

// All AX references live on this actor. The UI receives value snapshots only.
public actor DesktopReader {
  private var entries: [Int: AXUIElement] = [:]
  private var generation = UUID()
  private var window: AXUIElement?
  private var client: Client?
  private var textTarget: AXUIElement?

  public init() {}

  public func clear() {
    entries.removeAll(keepingCapacity: true)
    generation = UUID()
    window = nil
    client = nil
    textTarget = nil
  }

  public func scan(_ target: Client, budgetMS: UInt64 = 180) throws -> Observation {
    clear()
    guard !target.protected else { throw CueError.message("This app is excluded.") }
    try ControlAccess.require(target)
    let t = Tick.now
    let app = AXUIElementCreateApplication(target.pid)
    AXUIElementSetMessagingTimeout(app, 0.08)
    let focused = AX.window(app)
    let windows = focused == nil ? AX.value(app, kAXWindowsAttribute) as? [AXUIElement] : nil
    guard let root = focused ?? (windows?.count == 1 ? windows?.first : nil) else {
      throw CueError.message("No readable window in " + target.name + ".")
    }
    guard !CFEqual(root, app) else {
      throw CueError.message(
        "No accessible window. Check that the Mac is unlocked and the app is available.")
    }
    client = target
    window = root
    var queue = [root]
    var visited: Set<ElementIdentity> = [.init(element: root)]
    var result: [Candidate] = []
    var i = 0
    var incomplete = false
    while i < queue.count && withinBudget(UInt64(Tick.ms(t)), budgetMS, UInt32(i), 500) {
      try Task.checkCancellation()
      let node = queue[i]
      i += 1
      guard let (candidate, children) = AX.info(node, index: i) else {
        incomplete = true
        continue
      }
      if let candidate {
        result.append(candidate)
        entries[i] = node
      }
      for child in children.prefix(500) {
        if queue.count == 500 {
          incomplete = true
          break
        }
        guard visited.insert(.init(element: child)).inserted else { continue }
        queue.append(child)
      }
      if children.count > 500 { incomplete = true }
    }
    return Observation(
      candidates: result, partial: incomplete || i < queue.count, inspected: i,
      elapsed: Tick.ms(t), generation: generation)
  }

  public func press(_ item: Candidate, generation expected: UUID, target: Client) throws {
    defer { clear() }
    try Task.checkCancellation()
    try ControlAccess.require(target)
    guard generation == expected, client == target, !target.protected, let oldWindow = window,
      let element = entries[item.id]
    else { throw CueError.message("The control changed. Ask again.") }
    let app = AXUIElementCreateApplication(target.pid)
    guard let currentWindow = AX.window(app), CFEqual(currentWindow, oldWindow),
      let (candidate, _) = AX.info(element, index: item.id), let seen = candidate
    else {
      throw CueError.message("The window changed. Ask again.")
    }
    let same = seen.label == item.label && seen.detail == item.detail && seen.frame == item.frame
    let active = (AX.value(app, kAXFrontmostAttribute) as? Bool) == true
    try Task.checkCancellation()
    guard allowPress(item.clickable, active, same, seen.clickable) else {
      throw CueError.message("The target moved, lost focus or is disabled.")
    }
    guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else {
      throw CueError.message("This control didn’t accept a press.")
    }
  }

  public func prepareKey(in target: Client) throws -> UUID {
    clear()
    try ControlAccess.require(target)
    let app = AXUIElementCreateApplication(target.pid)
    AXUIElementSetMessagingTimeout(app, 0.10)
    guard let focused = AX.window(app), !CFEqual(focused, app) else {
      throw CueError.message("Select a window in " + target.name + " first.")
    }
    client = target
    window = focused
    return generation
  }

  public func verifyKey(_ key: Shortcut, generation expected: UUID, target: Client) throws {
    defer { clear() }
    guard generation == expected, client == target, let original = window else {
      throw CueError.message("The preview changed. Ask again.")
    }
    let app = AXUIElementCreateApplication(target.pid)
    AXUIElementSetMessagingTimeout(app, 0.10)
    let allowed = ControlAccess.granted(for: target)
    guard allowed, let current = AX.window(app) else {
      throw CueError.message("Select a permitted window in " + target.name + ".")
    }
    var editing = false
    if key.isEdit, let field = AX.element(AX.value(app, kAXFocusedUIElementAttribute)) {
      let role = AX.value(field, kAXRoleAttribute) as? String
      editing = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? "")
    }
    let active = AX.value(app, kAXFrontmostAttribute) as? Bool == true
    try Task.checkCancellation()
    guard allowKey(allowed, CFEqual(current, original), active, key.isEdit, editing) else {
      throw CueError.message(
        editing
          ? "Focus the timeline before sending an editor key."
          : "The active window changed. Ask again.")
    }
  }

  private func editableField(in target: Client) throws -> AXUIElement {
    let app = AXUIElementCreateApplication(target.pid)
    try ControlAccess.require(target)
    guard !target.protected, (AX.value(app, kAXFrontmostAttribute) as? Bool) == true,
      let field = AX.element(AX.value(app, kAXFocusedUIElementAttribute)),
      let role = AX.value(field, kAXRoleAttribute) as? String,
      [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
      AX.value(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole
    else {
      throw CueError.message("Focus a standard, editable text field first.")
    }
    return field
  }

  public func prepareInsert(in target: Client) throws -> UUID {
    clear()
    let field = try editableField(in: target)
    let app = AXUIElementCreateApplication(target.pid)
    guard let focused = AX.window(app), !CFEqual(focused, app) else {
      throw CueError.message("No focused window.")
    }
    client = target
    textTarget = field
    window = focused
    return generation
  }

  public func insert(_ text: String, generation expected: UUID, target: Client) throws {
    defer { clear() }
    let app = AXUIElementCreateApplication(target.pid)
    let field = try editableField(in: target)
    guard client == target, expected == generation, let original = textTarget,
      CFEqual(field, original),
      let previous = window, let current = AX.window(app), CFEqual(previous, current)
    else {
      throw CueError.message("The text field changed. Choose it again.")
    }
    try Task.checkCancellation()
    guard
      AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
        == .success
    else {
      throw CueError.message("This app doesn’t support direct text insertion.")
    }
  }
}
