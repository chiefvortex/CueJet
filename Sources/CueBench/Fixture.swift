import AppKit
import ApplicationServices
import CueCore
import Foundation

private let names = ["Preview", "Library", "Details", "Blue", "Cancel", "Export"]

@MainActor
final class Fixture: NSObject, NSApplicationDelegate {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  let visible: Bool
  private let feedback = NSTextField(labelWithString: "Choose one of the six controls")
  private let heading = NSTextField(labelWithString: "Test window")
  private var watch: DispatchSourceRead?
  init(visible: Bool) { self.visible = visible }
  func applicationDidFinishLaunching(_ notification: Notification) {
    window.title = "CueJet • Test window"
    window.isReleasedWhenClosed = false
    let content = NSView(frame: window.contentLayoutRect)
    content.wantsLayer = true
    content.layer?.backgroundColor = NSColor(white: 0.09, alpha: 1).cgColor
    window.contentView = content
    window.appearance = NSAppearance(named: .darkAqua)
    heading.font = .systemFont(ofSize: 27, weight: .semibold)
    heading.frame = .init(x: 42, y: 320, width: 550, height: 44)
    content.addSubview(heading)
    feedback.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    feedback.frame = .init(x: 44, y: 285, width: 560, height: 30)
    content.addSubview(feedback)
    for (n, name) in names.enumerated() {
      let b = NSButton(title: name, target: self, action: #selector(hit(_:)))
      b.tag = n
      b.bezelStyle = .regularSquare
      b.font = .systemFont(ofSize: 20, weight: .medium)
      b.setAccessibilityLabel(name)
      b.frame = NSRect(x: 42 + (n % 3) * 188, y: 166 - (n / 3) * 104, width: 178, height: 92)
      content.addSubview(b)
    }
    if visible {
      window.center()
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      let minX = NSScreen.screens.map { $0.frame.minX }.min() ?? 0
      window.setFrameOrigin(NSPoint(x: minX - 1500, y: 0))
      window.orderBack(nil)
      let watcher = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
      watcher.setEventHandler { NSApp.terminate(nil) }
      watch = watcher
      watcher.resume()
    }
    emit("ready")
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  @objc private func hit(_ sender: NSButton) {
    let instant = Tick.now
    feedback.stringValue = "Pressed  " + sender.title
    emit(sender.title, at: instant)
  }
  func emit(_ text: String, at t: UInt64 = Tick.now) {
    FileHandle.standardOutput.write(Data("\(text)\t\(t)\n".utf8))
  }
  static func start(visible: Bool) {
    let app = NSApplication.shared
    app.setActivationPolicy(visible ? .regular : .accessory)
    let delegate = Fixture(visible: visible)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

// Isolated runner. Only its own child receives a press, never an application found by title or user PID.
@MainActor
final class FixtureDriver {
  let process = Process()
  private let output = Pipe()
  private let input = Pipe()
  let reader = DesktopReader()
  private var target: Client {
    Client(pid: process.processIdentifier, bundle: "dev.cuejet.bench", name: "Test window")
  }
  func start() throws {
    guard AXIsProcessTrusted() else {
      throw CueError.message("The benchmark host needs access under \(ControlAccess.displayName).")
    }
    process.executableURL = URL(filePath: CommandLine.arguments[0]).standardizedFileURL
    process.arguments = ["--child"]
    process.standardOutput = output
    process.standardInput = input
    try process.run()
    let (status, _) = try receive()
    guard status == "ready" else { throw CueError.message("Test window failed to start.") }
  }
  func stop() {
    try? input.fileHandleForWriting.close()
    if process.isRunning { process.terminate() }
  }
  func receive() throws -> (String, UInt64) {
    let stream = output.fileHandleForReading
    var fd = pollfd(fd: stream.fileDescriptor, events: Int16(POLLIN), revents: 0)
    guard poll(&fd, 1, 4000) > 0 else { throw CueError.message("The test window did not respond.") }
    let parts = String(decoding: stream.availableData, as: UTF8.self).split(
      whereSeparator: \.isWhitespace)
    guard parts.count == 2, let time = UInt64(parts[1]) else {
      throw CueError.message("Invalid test event.")
    }
    return (String(parts[0]), time)
  }

  // An independent readback of the native button. Unlike a normal interactive commit,
  // this harness touches an offscreen fixture and measures the target's own event clock.
  func invoke(_ text: String, origin: UInt64? = nil) async throws -> Double {
    let t = origin ?? Tick.now
    guard case .click(let label) = CommandParser.standard.parse(text) else {
      throw CueError.message("Not a click.")
    }
    let view = try await reader.scan(target)
    let m = Match(
      query: label, candidates: view.candidates.filter(\.clickable), partial: view.partial)
    guard let found = m.exact else {
      throw CueError.message(
        "No exact enabled test button. Saw \(view.inspected) nodes, \(view.candidates.map(\.label))."
      )
    }
    guard process.isRunning else { throw CueError.message("Test window exited.") }
    let app = AXUIElementCreateApplication(process.processIdentifier)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
      let w = (value as? [AXUIElement])?.first,
      AXUIElementCopyAttributeValue(w, kAXChildrenAttribute as CFString, &value) == .success,
      let nodes = value as? [AXUIElement]
    else { throw CueError.message("Test window disappeared.") }
    for node in nodes {
      var title: CFTypeRef?
      guard AXUIElementCopyAttributeValue(node, kAXTitleAttribute as CFString, &title) == .success,
        title as? String == found.label
      else { continue }
      guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else {
        throw CueError.message("Test button didn’t respond.")
      }
      let (ack, at) = try receive()
      guard ack == found.label, at >= t else { throw CueError.message("Unexpected event.") }
      return Tick.ms(t, at)
    }
    throw CueError.message("No test button for the resolved label.")
  }
  func run(count: Int) async throws {
    defer { stop() }
    try start()
    try await Task.sleep(for: .milliseconds(100))
    var samples = [Double]()
    let first = try await invoke("Click Preview")
    for n in 0..<count { samples.append(try await invoke("Click " + names[n % names.count])) }
    print("Start to first press, excluding process launch, ms", first)
    if let s = Summary(samples) { print("Typed -> test button", s) }
  }
}
