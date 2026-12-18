import AVFoundation
import AppKit
import CueCore
import Speech
import SwiftUI

enum SpeechChoice: String, CaseIterable {
  case parakeet = "Parakeet v3"
  case apple = "Apple speech"
}

@MainActor
final class PanelModel: ObservableObject {
  @Published var entry = ""
  @Published var note = ""
  @Published var answer = ""
  @Published var settings = false
  @Published var working = false
  @Published var listening = false
  @Published var heard = ""
  @Published var numbered = false
  @Published var plans: [Plan] = []
  @Published var elapsed: Int?
  @Published var focus: Client?
  @Published var access = false
  @Published var modelInstalled = false
  @Published var speechReady = false
  @Published var downloading = false
  @Published var shortcutIssue = ""
  @Published var speech: SpeechChoice {
    didSet {
      UserDefaults.standard.set(speech.rawValue, forKey: "speech")
      warm()
    }
  }
  @Published var locale: String {
    didSet { UserDefaults.standard.set(locale, forKey: "locale") }
  }
  @Published var guide = false {
    didSet {
      UserDefaults.standard.set(guide, forKey: "guide")
      clearDecision()
    }
  }
  @Published var behind = false {
    didSet { UserDefaults.standard.set(behind, forKey: "behind") }
  }
  @Published var useOCR = false {
    didSet { UserDefaults.standard.set(useOCR, forKey: "optical") }
  }
  @Published var useInference = false {
    didSet { UserDefaults.standard.set(useInference, forKey: "inference") }
  }
  @Published var fastVoice = false {
    didSet { UserDefaults.standard.set(fastVoice, forKey: "fastVoice") }
  }

  private let desktop = Desktop()
  private var parser = CommandParser.standard
  func populateApps() {
    Task { parser = await AppInventory.catalog() }
  }
  private let mic = LocalMic()
  private var native: SpeechSession?
  private var session: UUID = UUID()
  private var job: Task<Void, Never>?
  private var recordingLimit: Task<Void, Never>?
  private var dismissTask: Task<Void, Never>?
  private var began = false
  private var finishPending = false
  private var selectionExpires: Task<Void, Never>?
  var badges: ([CGRect]) -> Void = { _ in }
  var hide: () -> Void = {}
  var point: (CGRect) -> Void = { _ in }
  var refocus: () -> Void = {}
  var openPreferences: (String) -> Void = { _ in }

  init() {
    let store = UserDefaults.standard
    let cached = FileManager.default.fileExists(atPath: ParakeetSession.defaultFolder.path)
    speech =
      store.string(forKey: "speech").flatMap(SpeechChoice.init) ?? (cached ? .parakeet : .apple)
    locale =
      store.string(forKey: "locale")
      ?? (Locale.current.region?.identifier == "IN" ? "en_IN" : "en_US")
    guide = store.bool(forKey: "guide")
    behind = store.bool(forKey: "behind")
    useOCR = store.bool(forKey: "optical")
    useInference = store.bool(forKey: "inference")
    fastVoice = store.bool(forKey: "fastVoice")
  }

  func warm() {
    speechReady = false
    Task {
      let installed = await ParakeetSession.shared.installed()
      modelInstalled = installed
      if speech == .parakeet && installed {
        do {
          try await ParakeetSession.shared.prepare()
          speechReady = true
        } catch { note = error.localizedDescription }
      } else if speech == .apple {
        speechReady = await SpeechSession.installed().contains(locale)
      }
    }
  }

  func downloadModel() {
    guard !downloading else { return }
    downloading = true
    note = "Downloading English and multilingual speech weights…"
    Task {
      defer { downloading = false }
      do {
        try await ParakeetSession.shared.prepare(download: true)
        modelInstalled = true
        speech = .parakeet
        note = "Parakeet is ready."
      } catch { note = error.localizedDescription }
    }
  }

  func begin(focus: Client?) {
    reset()
    self.focus = focus
    access = focus.map { ControlAccess.granted(for: $0) } ?? false
    if !shortcutIssue.isEmpty { note = shortcutIssue }
  }
  func clearDecision() {
    selectionExpires?.cancel()
    plans = []
    numbered = false
    badges([])
    dismissTask?.cancel()
  }
  func reset() {
    session = UUID()
    job?.cancel()
    job = nil
    recordingLimit?.cancel()
    clearDecision()
    mic.cancel()
    if let native { Task { await native.cancel() } }
    native = nil
    settings = false
    working = false
    listening = false
    began = false
    finishPending = false
    note = ""
    answer = ""
    heard = ""
    entry = ""
    elapsed = nil
  }
  func close() {
    reset()
    Task { await desktop.reader.clear() }
    hide()
  }
  func changed() {
    if !plans.isEmpty && !numbered { clearDecision() }
    dismissTask?.cancel()
    note = ""
    answer = ""
    elapsed = nil
  }
  func showSettings() {
    let next = !settings
    reset()
    settings = next
    access = focus.map { ControlAccess.granted(for: $0) } ?? false
    if !next { refocus() }
  }

  func requestAX() {
    openPreferences("Privacy_Accessibility")
  }

  func send(_ request: String? = nil) {
    guard !working, !listening else { return }
    let text = (request ?? entry).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    if numbered {
      var n = CommandParser.norm(text)
      if n.hasPrefix("click ") { n.removeFirst(6) }
      if let index = Int(n), index > 0, plans.indices.contains(index - 1) {
        // Selecting a number narrows the list. The final button remains explicit.
        let picked = plans[index - 1]
        plans = [picked]
        numbered = false
        badges([])
        note = "Check the target"
        return
      }
    }
    reset()
    entry = text
    let id = session
    let t = Tick.now
    working = true
    job = Task { await route(text, voice: false, id: id, since: t) }
  }

  func startVoice() {
    guard !working, !listening else { return }
    reset()
    let id = session
    listening = true
    note = "Starting microphone…"
    job = Task { [weak self] in
      guard let self else { return }
      do {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
          throw CueError.message("Allow Microphone in System Settings to speak.")
        }
        guard session == id, !Task.isCancelled, !finishPending else { throw CancellationError() }
        if speech == .parakeet {
          guard modelInstalled else {
            throw CueError.message("Download Parakeet in options or choose Apple speech.")
          }
          try mic.start()
          Task { try? await ParakeetSession.shared.prepare() }
        } else {
          guard await SpeechSession.installed().contains(locale) else {
            throw CueError.message(
              "This Apple speech locale isn’t installed. Choose a different voice option.")
          }
          guard session == id, !Task.isCancelled, !finishPending else { throw CancellationError() }
          let native = SpeechSession(locale: locale, hints: CommandParser.hints)
          self.native = native
          try await native.listen { [weak self] text in
            if let self, self.session == id, self.listening { self.heard = text }
          }
        }
        guard session == id else { return }
        began = true
        note = "Listening on this Mac"
        if finishPending {
          stopVoice()
          return
        }
        recordingLimit = Task {
          try? await Task.sleep(for: .seconds(19))
          if !Task.isCancelled, session == id, listening {
            reset()
            note = "Recording stopped. Try a shorter command."
          }
        }
      } catch {
        guard session == id else { return }
        reset()
        note =
          error is CancellationError
          ? "Hold until the microphone is ready." : error.localizedDescription
      }
    }
  }

  func stopVoice() {
    guard listening else { return }
    if !began {
      finishPending = true
      return
    }
    let t = Tick.now
    recordingLimit?.cancel()
    listening = false
    working = true
    note = "Transcribing…"
    let id = session
    job = Task {
      do {
        let text: String
        if let native {
          text = try await native.finish()
          guard session == id else { return }
          self.native = nil
        } else {
          text = try await mic.finish().text
        }
        guard session == id, !Task.isCancelled else { return }
        guard !text.isEmpty else { throw CueError.message("No speech detected.") }
        heard = text
        await route(text, voice: true, id: id, since: t)
      } catch { fail(error, id: id) }
    }
  }
  func fail(_ error: any Error, id: UUID) {
    guard session == id, !Task.isCancelled else { return }
    note = error.localizedDescription
    working = false
    listening = false
    clearDecision()
  }
  private func route(_ text: String, voice: Bool, id: UUID, since t: UInt64) async {
    do {
      var intent = parser.parse(text)
      if intent == .stop {
        close()
        return
      }
      var inferred = false
      if intent == .unknown && useInference && LocalReasoning.canSuggest(text, enabled: true) {
        note = "Looking for a local suggestion…"
        if let guess = try await LocalReasoning.proposal(text, for: focus) {
          inferred = true
          intent = guess
        }
      }
      guard session == id, !Task.isCancelled else { return }
      guard intent != .unknown else {
        throw CueError.message("No match. Try “Open Figma”, “Show me Export” or “Ask …”.")
      }
      if case .ask = intent { note = "Thinking on this Mac…" }
      if case .windowQuestion = intent { note = "Reading named controls locally…" }
      let found = try await desktop.plans(
        for: intent, in: focus, voice: voice, inferred: inferred,
        guideOnly: guide, verified: fastVoice, useOCR: useOCR)
      guard session == id, !Task.isCancelled else { return }
      guard let first = found.first else { throw CueError.message("No matching action.") }
      if !first.review && found.count == 1 {
        try await perform(first, approved: false, id: id, since: t)
      } else {
        plans = found
        if intent == .numbers {
          numbered = true
          entry = ""
          badges(
            found.compactMap { plan in
              switch plan.operation {
              case .press(let item, _), .highlight(let item): item.frame
              default: nil
              }
            })
          refocus()
        }
        working = false
        elapsed = Int(Tick.ms(t).rounded())
        note =
          numbered
          ? "Type a number or select a control"
          : inferred
            ? "Local suggestion · review first"
            : found.count == 1 ? "Check the target" : "Choose a match"
        selectionExpires = Task {
          try? await Task.sleep(for: .seconds(12))
          guard !Task.isCancelled, self.session == id else { return }
          self.clearDecision()
          self.note = "Preview expired. Press Return to refresh."
          await self.desktop.reader.clear()
        }
      }
    } catch { fail(error, id: id) }
  }

  func approve(_ index: Int) {
    guard !working, plans.indices.contains(index) else { return }
    let plan = plans[index]
    let id = session
    let t = Tick.now
    clearDecision()
    working = true
    job = Task {
      do { try await perform(plan, approved: true, id: id, since: t) } catch { fail(error, id: id) }
    }
  }
  private func perform(_ plan: Plan, approved: Bool, id: UUID, since t: UInt64) async throws {
    guard session == id else { return }
    let response = try await desktop.commit(plan, approved: approved, background: behind)
    guard session == id, !Task.isCancelled else { return }
    elapsed = Int(Tick.ms(t).rounded())
    working = false
    switch plan.operation {
    case .highlight(let item):
      point(item.frame)
      note = response
    case .answer, .windowQuestion:
      answer = response
      note = "On this Mac"
      return
    default: note = response
    }
    dismissTask = Task {
      try? await Task.sleep(for: .milliseconds(950))
      if !Task.isCancelled, session == id { close() }
    }
  }
}
