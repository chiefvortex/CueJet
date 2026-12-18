import AppKit
import Carbon.HIToolbox
import CueCore
import Foundation
import SwiftUI

@MainActor
final class CommandPanel: NSPanel {
  var takesKeyboardFocus = true
  override var canBecomeKey: Bool { takesKeyboardFocus }
  override var canBecomeMain: Bool { false }
  var escape: () -> Void = {}
  var confirm: () -> Void = {}
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == kVK_Escape {
      escape()
      return
    }
    if event.type == .keyDown, event.keyCode == kVK_Return,
      event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command
    {
      if !event.isARepeat { confirm() }
      return
    }
    super.sendEvent(event)
  }
}

@MainActor
final class PanelHost: NSHostingView<PanelView> {
  var onResize: ((NSSize) -> Void)?
  override func invalidateIntrinsicContentSize() {
    super.invalidateIntrinsicContentSize()
    guard let onResize else { return }
    Task { @MainActor [weak self] in
      guard let self else { return }
      let sz = self.fittingSize
      onResize(sz)
    }
  }
}

@MainActor
final class KeyBindings {
  private var references: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?
  var invoke: (UInt32, Bool) -> Void = { _, _ in }
  func start() -> Bool {
    var events = [
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
      EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
    ]
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
          key.signature == 0x4355_4A54
        else { return OSStatus(eventNotHandledErr) }
        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        let owner = Unmanaged<KeyBindings>.fromOpaque(context).takeUnretainedValue()
        let id = key.id
        MainActor.assumeIsolated { owner.invoke(id, down) }
        return noErr
      }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else { return false }
    for (i, code) in [kVK_Space, kVK_ANSI_V].enumerated() {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(code), UInt32(optionKey | shiftKey),
        EventHotKeyID(signature: 0x4355_4A54, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
        == noErr,
        let ref
      {
        references.append(ref)
      }
    }
    return references.count == 2
  }
  func stop() {
    for binding in references { UnregisterEventHotKey(binding) }
    references = []
    if let handler { RemoveEventHandler(handler) }
    handler = nil
  }
}

@MainActor
final class Application: NSObject, NSApplicationDelegate {
  let model = PanelModel()
  let keys = KeyBindings()
  var item: NSStatusItem?
  var panel: CommandPanel?
  var markers = [NSPanel]()
  var highlight: NSPanel?
  var anchor: CGPoint = .zero
  var sizeLimit: CGFloat = 680
  var overlayTask: Task<Void, Never>?
  var keyHeld = false
  var previous: Client?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    self.item = item
    if let b = item.button {
      let renderer = ImageRenderer(content: Wings().fill(.black).frame(width: 18, height: 18))
      renderer.scale = 2
      let glyph =
        renderer.nsImage
        ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "CueJet")
      glyph?.isTemplate = true
      b.image = glyph
      b.setAccessibilityLabel("CueJet")
      b.toolTip = Trial.markerLab ? "CueJet Marker Lab" : "CueJet  ⌥⇧Space"
      b.target = self
      b.action = #selector(toggle)
    }
    model.hide = { [weak self] in self?.panel?.orderOut(nil) }
    model.badges = { [weak self] frames in self?.number(frames) }
    model.point = { [weak self] box in self?.highlight(box) }
    model.refocus = { NotificationCenter.default.post(name: .cueFocus, object: nil) }
    model.selectResolve = { [weak self] in
      guard Trial.enabled, let self, !self.model.listening, !self.model.working else { return }
      Trial.event("selectResolve")
      guard
        let target = NSRunningApplication.runningApplications(withBundleIdentifier: Trial.resolveID)
          .first,
        target.isActive || target.activate(options: [])
      else {
        self.model.note = "Open the blank timeline in Resolve first."
        return
      }
      Task { @MainActor in
        for _ in 0..<25 {
          if target.isActive {
            self.show()
            return
          }
          try? await Task.sleep(for: .milliseconds(40))
        }
        self.model.note = "Select the Resolve window and press ⌥⇧Space."
      }
    }
    model.openPreferences = { [weak self] section in
      if let link = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?" + section)
      {
        self?.model.close()
        NSWorkspace.shared.open(link)
      }
    }
    keys.invoke = { [weak self] id, down in
      guard let self else { return }
      let pressedAt = Tick.now
      if id == 0 {
        if down {
          Trial.event("palette", at: pressedAt)
          self.presentCommand()
        }
      } else if down && !self.keyHeld {
        self.keyHeld = true
        self.show()
        self.model.startVoice(at: pressedAt)
      } else if !down, self.keyHeld {
        self.keyHeld = false
        self.model.stopVoice()
      }
    }
    let runningMainApp =
      Trial.standalone
      && !NSRunningApplication.runningApplications(
        withBundleIdentifier: "dev.cuejet.app"
      ).isEmpty
    if runningMainApp || !keys.start() {
      model.shortcutIssue =
        Trial.markerLab
        ? "The shortcut is in use. Click Speak here."
        : "Shortcut in use. Click the menu bar icon to open CueJet."
    }
    Trial.event("shortcuts", detail: model.shortcutIssue.isEmpty ? "ready" : "conflict")
    Trial.checkPermissions { [weak self] bundle in self?.model.pendingAccessFor = bundle }
    if let lab = model.markerLab { Task { await lab.warm() } }
    model.warm()
    model.populateApps()
    if !CommandLine.arguments.contains("--quiet") {
      show(chooseTarget: Trial.markerLab && CommandLine.arguments.contains("--show-chooser"))
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    presentCommand()
    return true
  }
  func applicationWillTerminate(_ notification: Notification) {
    keys.stop()
    model.markerLab?.close()
    model.reset()
  }

  @objc func toggle() {
    if panel?.isVisible == true, panel?.isOnActiveSpace == true, panel?.isKeyWindow == true {
      model.close()
    } else {
      presentCommand()
    }
  }

  func presentCommand() {
    let current = Desktop.frontmost()
    if let panel, panel.isVisible, panel.isOnActiveSpace,
      model.focus == current || current?.pid == ProcessInfo.processInfo.processIdentifier
    {
      if NSApp.isHidden { NSApp.unhideWithoutActivation() }
      panel.takesKeyboardFocus = true
      panel.makeKeyAndOrderFront(nil)
      panel.orderFrontRegardless()
      model.refocus()
      return
    }
    show()
  }

  func show(chooseTarget: Bool = false) {
    if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    let active = Desktop.frontmost()
    if active?.pid != ProcessInfo.processInfo.processIdentifier { previous = active }
    model.begin(focus: chooseTarget ? nil : previous)
    let screen =
      NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    let rect = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 760)
    anchor = .init(x: rect.midX, y: rect.maxY - 36)
    sizeLimit = rect.height - 54
    if panel == nil {
      let panel = CommandPanel(
        contentRect: .init(x: 0, y: 0, width: 560, height: 196),
        styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
        backing: .buffered, defer: false)
      panel.level = .floating
      panel.isFloatingPanel = true
      panel.becomesKeyOnlyIfNeeded = false
      panel.collectionBehavior =
        Trial.enabled
        ? [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        : [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
      panel.isReleasedWhenClosed = false
      panel.hidesOnDeactivate = false
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = true
      panel.escape = { [weak self] in self?.model.close() }
      panel.confirm = { [weak self] in
        guard let model = self?.model, model.plans.count == 1, !model.numbered else { return }
        model.approve(0)
      }
      let host = PanelHost(rootView: PanelView(model: model))
      host.sizingOptions = [.intrinsicContentSize]
      host.onResize = { [weak self] size in self?.resize(size) }
      panel.contentView = host
      self.panel = panel
    }
    if let size = panel?.contentView?.fittingSize { resize(size) }
    panel?.takesKeyboardFocus = !chooseTarget
    if !chooseTarget { panel?.makeKeyAndOrderFront(nil) }
    panel?.orderFrontRegardless()
    if chooseTarget {
      Trial.event("chooser", detail: panel?.isKeyWindow == true ? "key" : "passive")
    } else {
      model.refocus()
    }
  }
  private func resize(_ size: CGSize) {
    guard let panel, size.height > 0 else { return }
    let height = min(sizeLimit, ceil(size.height))
    let frame = NSRect(x: anchor.x - 280, y: anchor.y - height, width: 560, height: height)
    if frame != panel.frame { panel.setFrame(frame, display: true, animate: false) }
  }
  private func number(_ frames: [CGRect]) {
    for marker in markers { marker.orderOut(nil) }
    markers.removeAll()
    guard let top = NSScreen.screens.first?.frame.maxY else { return }
    for (n, box) in frames.enumerated() {
      var rect = NSRect(x: box.minX - 4, y: top - box.minY - 18, width: 28, height: 23)
      for _ in 0..<8 where markers.contains(where: { $0.frame.intersects(rect) }) {
        rect.origin.x += 28
      }
      let marker = NSPanel(
        contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
      marker.backgroundColor = .clear
      marker.isOpaque = false
      marker.ignoresMouseEvents = true
      marker.level = .floating
      marker.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
      marker.contentView = NSHostingView(
        rootView: Text(String(n + 1))
          .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(.white)
          .frame(width: 28, height: 23).background(.blue, in: RoundedRectangle(cornerRadius: 6)))
      marker.orderFrontRegardless()
      markers.append(marker)
    }
    panel?.orderFrontRegardless()
  }

  private func highlight(_ box: CGRect) {
    guard let top = NSScreen.screens.first?.frame.maxY else { return }
    overlayTask?.cancel()
    highlight?.orderOut(nil)
    let rect = NSRect(x: box.minX, y: top - box.maxY, width: box.width, height: box.height).insetBy(
      dx: -6, dy: -6)
    let panel = NSPanel(
      contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.level = .statusBar
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.contentView = NSHostingView(
      rootView: RoundedRectangle(cornerRadius: 9).strokeBorder(.blue, lineWidth: 3))
    panel.orderFrontRegardless()
    highlight = panel
    overlayTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled {
        self?.highlight?.orderOut(nil)
        self?.highlight = nil
      }
    }
  }
}

@main struct CueJet {
  @MainActor static func main() {
    let args = CommandLine.arguments
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if args.contains("--check-resolve-lab") {
      Task { @MainActor in
        let lab = ResolveLab()
        do {
          _ = try await lab.preview(id: UUID())
          lab.close()
          print("Resolve marker preview verified. No marker sent.")
          exit(0)
        } catch {
          lab.close()
          print(error.localizedDescription)
          exit(1)
        }
      }
      app.run()
      return
    }
    if args.contains("--check") {
      print("CueJet ready")
      if Trial.markerLab { print("Marker lab only") }
      print("Apple Intelligence", LocalReasoning.available)
      let expected = [
        ("Open Finder", "open.finder"), ("Open downloads", "folder.downloads"),
        ("Click Library", "click.library"), ("Set in point", "key.markIn"),
        ("Do not launch Finder", "reject"),
      ]
      for (input, expectedID) in expected {
        let actual = CommandParser.standard.parse(input).id
        guard actual == expectedID else {
          print("Smoke check failed", input, actual)
          exit(1)
        }
        print(input, actual)
      }
      let model = PanelModel()
      print("Selected speech", model.speech.displayName)
      model.begin(focus: nil)
      model.entry = "Scratch input"
      model.reset()
      guard !model.listening && !model.working && !model.settings && model.entry.isEmpty else {
        print("Panel reset failed")
        exit(1)
      }
      return
    }
    if args.count >= 3
      && ["--icon", "--preview", "--settings-preview", "--practice-preview"].contains(args[1])
    {
      do {
        if args[1] == "--icon" {
          try render(CueIcon(), args[2], scale: 1)
        } else {
          let suite = "dev.cuejet.preview." + UUID().uuidString
          guard let prefs = UserDefaults(suiteName: suite) else {
            throw CueError.message("Preview failed.")
          }
          defer { prefs.removePersistentDomain(forName: suite) }
          prefs.set(SpeechChoice.ultra.rawValue, forKey: "speech")
          let model = PanelModel(store: prefs)
          model.focus = Client(
            pid: 42, bundle: "com.blackmagic-design.DaVinciResolve", name: "DaVinci Resolve")
          if args.contains("--choose-target") { model.focus = nil }
          model.settings = args[1] == "--settings-preview"
          model.modelInstalled = true
          model.speechReady = true
          if args[1] == "--practice-preview" {
            model.practice = true
            model.send("Roll tape")
            RunLoop.current.run(until: Date().addingTimeInterval(0.10))
            guard model.canSavePhrase, model.plans.isEmpty else {
              throw CueError.message("Missing practice phrase.")
            }
          }
          let scheme: ColorScheme = args.contains("--light") ? .light : .dark
          try panelPreview(model, light: scheme == .light, file: args[2])
          if args[1] == "--practice-preview" {
            guard model.canSavePhrase, model.elapsed != nil, model.note.hasPrefix("Practice") else {
              throw CueError.message("Practice result lost when the field was focused.")
            }
          }
        }
      } catch {
        print(error.localizedDescription)
        exit(1)
      }
      return
    }
    let delegate = Application()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }

  @MainActor static func panelPreview(_ model: PanelModel, light: Bool, file: String) throws {
    let root = PanelView(model: model).environment(\.colorScheme, light ? .light : .dark)
      .fixedSize()
    let host = NSHostingView(rootView: root)
    let size = host.fittingSize
    let rect = NSRect(origin: .zero, size: size)
    let window = NSPanel(
      contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.contentView = host
    window.setFrameOrigin(
      NSPoint(x: (NSScreen.screens.map { $0.frame.minX }.min() ?? 0) - 1600, y: 0))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.22))
    host.displayIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
      throw CueError.message("Preview unavailable.")
    }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
      throw CueError.message("Preview missing.")
    }
    try data.write(to: URL(filePath: file))
  }

  @MainActor static func render<V: View>(_ content: V, _ file: String, scale: CGFloat) throws {
    let renderer = ImageRenderer(content: content)
    renderer.scale = scale
    guard let cg = renderer.cgImage,
      let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    else {
      throw CueError.message("Can’t render.")
    }
    try data.write(to: URL(filePath: file))
  }
}
