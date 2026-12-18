import AVFoundation
import AppKit
import CueCore
import Speech
import SwiftUI

enum SpeechChoice: String, CaseIterable {
  case parakeet = "Parakeet v3"
  case ultra = "Ultra"
  case apple = "Apple speech"

  var model: ParakeetModel? {
    switch self {
    case .parakeet: .v3
    case .ultra: .ultra
    case .apple: nil
    }
  }
  var displayName: String { self == .ultra ? "Parakeet Ultra" : rawValue }
  var downloadSize: String { self == .ultra ? "640 MB" : "480 MB" }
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
  @Published var pendingAccessFor: String?
  var needsAccessSettings: Bool {
    Policy.needsAccessSettings(granted: access, pending: pendingAccessFor, in: focus)
  }
  @Published var modelInstalled = false
  @Published var speechReady = false
  @Published var downloading = false
  @Published var shortcutIssue = ""
  @Published private(set) var phrases: TimelinePhrases
  @Published var speech: SpeechChoice {
    didSet {
      guard loadedSettings else { return }
      store.set(speech.rawValue, forKey: "speech")
      warm()
    }
  }
  @Published var locale: String {
    didSet {
      guard loadedSettings else { return }
      store.set(locale, forKey: "locale")
    }
  }
  @Published var practice = false {
    didSet {
      guard practice != oldValue else { return }
      let inOptions = settings
      reset()
      settings = inOptions
    }
  }
  @Published var guide = false {
    didSet {
      guard loadedSettings else { return }
      store.set(guide, forKey: "guide")
      clearDecision()
    }
  }
  @Published var behind = false {
    didSet {
      guard loadedSettings else { return }
      store.set(behind, forKey: "behind")
    }
  }
  @Published var useOCR = false {
    didSet {
      guard loadedSettings else { return }
      store.set(useOCR, forKey: "optical")
    }
  }
  @Published var useInference = false {
    didSet {
      guard loadedSettings else { return }
      store.set(useInference, forKey: "inference")
    }
  }
  @Published var fastVoice = false {
    didSet {
      guard loadedSettings else { return }
      store.set(fastVoice, forKey: "fastVoice")
    }
  }

  private let desktop = Desktop()
  let markerLab = Trial.markerLab ? ResolveLab() : nil
  var selectResolve: () -> Void = {}
  private var parser = CommandParser.standard
  func populateApps() {
    Task { parser = await AppInventory.catalog() }
  }
  private var loadedSettings = false
  private let store: UserDefaults
  private let mic = LocalMic()
  private var engine: ParakeetSession?
  private var preparation: Task<Void, Never>?
  private var loading = UUID()
  private var native: SpeechSession?
  private var session: UUID = UUID()
  private var job: Task<Void, Never>?
  private var recordingLimit: Task<Void, Never>?
  private var dismissTask: Task<Void, Never>?
  private var began = false
  private var finishPending = false
  private var voiceStart: UInt64?
  private var voiceRelease: UInt64?
  private var previewTime: UInt64?
  private var selectionExpires: Task<Void, Never>?
  var badges: ([CGRect]) -> Void = { _ in }
  var hide: () -> Void = {}
  var point: (CGRect) -> Void = { _ in }
  var refocus: () -> Void = {}
  var openPreferences: (String) -> Void = { _ in }

  init(store: UserDefaults = .standard) {
    self.store = store
    phrases = TimelinePhrases(
      saved: store.dictionary(forKey: "timelinePhrases") as? [String: String] ?? [:])
    let model = Policy.firstModel(
      v3: FileManager.default.fileExists(atPath: ParakeetModel.v3.folder.path),
      ultra: FileManager.default.fileExists(atPath: ParakeetModel.ultra.folder.path))
    let initial: SpeechChoice = model == .v3 ? .parakeet : (model == .ultra ? .ultra : .apple)
    speech = store.string(forKey: "speech").flatMap(SpeechChoice.init) ?? initial
    locale =
      store.string(forKey: "locale")
      ?? (Locale.current.region?.identifier == "IN" ? "en_IN" : "en_US")
    guide = store.bool(forKey: "guide")
    behind = store.bool(forKey: "behind")
    useOCR = store.bool(forKey: "optical")
    useInference = store.bool(forKey: "inference")
    fastVoice = store.bool(forKey: "fastVoice")
    loadedSettings = true
  }

  var canSavePhrase: Bool {
    practice && !answer.isEmpty && !working && !listening
      && phrases.allowed(entry, key: .marker, practice: practice, parser: parser)
  }

  func savePhrase(_ key: Shortcut, matching original: String) {
    guard original == entry, canSavePhrase,
      phrases.add(entry, key: key, practice: practice, parser: parser)
    else { return }
    store.set(phrases.stored, forKey: "timelinePhrases")
    answer = "Saved “" + CommandParser.norm(entry) + "” for " + Intent.key(key).title + "."
    note = "Practice · Saved on this Mac"
    elapsed = nil
  }

  func removePhrase(_ phrase: String) {
    phrases.remove(phrase)
    store.set(phrases.stored, forKey: "timelinePhrases")
    clearDecision()
  }

  func warm() {
    preparation?.cancel()
    loading = UUID()
    let id = loading
    let selected = speech
    let local = selected.model.map { ParakeetSession(model: $0) }
    engine = local
    modelInstalled = false
    speechReady = false
    note = ""
    preparation = Task { [weak self] in
      guard let self else { return }
      @MainActor func current() -> Bool {
        Policy.isCurrentLoad(id, active: self.loading, sameModel: selected == self.speech)
      }
      if let local {
        let exists = await local.installed()
        guard current() else { return }
        modelInstalled = exists
        guard exists else { return }
        do {
          try await local.prepare()
          await local.primeIfIdle(current: current(), busy: listening || working)
          if current() { speechReady = true }
        } catch {
          if current() { note = error.localizedDescription }
        }
      } else {
        let exists = await SpeechSession.installed().contains(locale)
        if current() { speechReady = exists }
      }
    }
  }

  func downloadModel() {
    guard !downloading, let local = engine else { return }
    let selected = speech
    let id = loading
    downloading = true
    note = "Downloading " + selected.displayName + "…"
    Task {
      defer { downloading = false }
      do {
        try await local.prepare(download: true)
        let current = Policy.isCurrentLoad(
          id, active: self.loading, sameModel: selected == self.speech)
        await local.primeIfIdle(current: current, busy: listening || working)
        guard Policy.isCurrentLoad(id, active: self.loading, sameModel: selected == self.speech)
        else {
          return
        }
        modelInstalled = true
        speechReady = true
        note = selected.displayName + " is ready."
      } catch {
        if Policy.isCurrentLoad(id, active: self.loading, sameModel: selected == self.speech) {
          note = error.localizedDescription
        }
      }
    }
  }

  func begin(focus: Client?) {
    reset()
    self.focus = focus
    access = markerLab == nil && (focus.map { ControlAccess.granted(for: $0) } ?? false)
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
    voiceStart = nil
    voiceRelease = nil
    previewTime = nil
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
    if !numbered { heard = "" }
    dismissTask?.cancel()
    note = ""
    answer = ""
    elapsed = nil
  }
  func showSettings() {
    let next = !settings
    reset()
    settings = next
    access = markerLab == nil && (focus.map { ControlAccess.granted(for: $0) } ?? false)
    if !next { refocus() }
  }

  func requestAX() {
    guard markerLab == nil else { return }
    if let focus, !access, ControlAccess.granted(for: focus) {
      access = true
      pendingAccessFor = nil
      note = "Ready to control " + focus.name + "."
      return
    }
    if needsAccessSettings {
      openPreferences("Privacy_Accessibility")
      return
    }
    if let focus, !access, ControlAccess.requestScopedAccess(for: focus) {
      pendingAccessFor = focus.bundle
      note =
        "If no prompt appears, open Settings and choose + → CueJet → Choose Apps → " + focus.name
        + "."
      let id = session
      Task { [weak self] in
        for _ in 0..<100 {
          try? await Task.sleep(for: .milliseconds(400))
          guard let self, self.session == id, self.focus == focus else { return }
          if ControlAccess.granted(for: focus) {
            self.access = true
            self.pendingAccessFor = nil
            self.note = "Ready to control " + focus.name + "."
            return
          }
        }
      }
      return
    }
    openPreferences("Privacy_Accessibility")
  }

  func send(_ request: String? = nil, voice: Bool = false) {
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
    let fromSpeech = voice || (request == nil && !heard.isEmpty && heard == text)
    reset()
    if fromSpeech { heard = text } else { entry = text }
    let id = session
    let t = Tick.now
    working = true
    job = Task { await route(text, voice: fromSpeech, id: id, since: t) }
  }

  func startVoice(at trigger: UInt64 = Tick.now) {
    guard !working, !listening else { return }
    reset()
    let id = session
    voiceStart = trigger
    Trial.event("down", id, at: trigger)
    if Trial.enabled && (focus?.bundle != Trial.resolveID || focus != Desktop.frontmost()) {
      focus = Desktop.frontmost()
      note = "Select the Resolve window, then click Speak."
      Trial.event("wrongApp", id)
      return
    }
    listening = true
    note = "Starting microphone…"
    job = Task { [weak self] in
      guard let self else { return }
      do {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
          throw CueError.message("Allow Microphone in System Settings to speak.")
        }
        guard session == id, !Task.isCancelled, !finishPending else { throw CancellationError() }
        if let engine {
          guard modelInstalled else {
            throw CueError.message("Download Parakeet in options or choose Apple speech.")
          }
          try mic.start(engine: engine)
          Task { try? await engine.prepare() }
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
        Trial.event("listening", id)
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
        Trial.event("startFailed", id)
        reset()
        note =
          error is CancellationError
          ? "Hold until the microphone is ready." : error.localizedDescription
      }
    }
  }

  func stopVoice() {
    guard listening else { return }
    if voiceRelease == nil {
      let released = Tick.now
      voiceRelease = released
      Trial.event("up", session, at: released)
    }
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
          let result = try await mic.finish()
          let decoded = Tick.now
          text = result.text
          if let t = result.firstBufferNS { Trial.event("firstPCM", id, at: t) }
          if let t = result.lastSignalNS { Trial.event("signalEnd", id, at: t) }
          if let t = result.inputStoppedNS { Trial.event("inputStopped", id, at: t) }
          Trial.event("decoded", id, at: decoded, detail: result.usedDraft ? "early" : "full")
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
    if markerLab != nil {
      Trial.event("failed", id, detail: "markerAPI")
    } else if Trial.enabled {
      access = focus.map { ControlAccess.granted(for: $0) } ?? false
      Trial.event("failed", id, detail: access ? "permitted" : "noControl")
    }
    note = error.localizedDescription
    working = false
    listening = false
    clearDecision()
    if entry.isEmpty && !heard.isEmpty {
      entry = heard
      refocus()
    }
  }
  private func route(_ text: String, voice: Bool, id: UUID, since t: UInt64) async {
    do {
      guard session == id, !Task.isCancelled else { return }
      var intent = parser.parse(text)
      let custom = phrases.match(text, direct: intent)
      if let custom { intent = .key(custom) }
      guard Policy.mayAct(practice: practice, current: session == id) else {
        guard practice else { return }
        elapsed = Int(Tick.ms(t).rounded())
        if intent == .unknown {
          answer =
            phrases.allowed(text, key: .marker, practice: practice, parser: parser)
            ? "No exact match. Save this phrase for a timeline shortcut."
            : "No exact match. Try another phrase."
        } else {
          answer = "Matched · " + intent.title
        }
        note = custom == nil ? "Practice · Nothing sent" : "Practice · Saved phrase · Nothing sent"
        entry = text
        working = false
        refocus()
        return
      }
      if intent == .stop {
        close()
        return
      }
      if Trial.enabled {
        guard Policy.permitsTrial(intent, in: focus, inferred: false, practice: practice),
          markerLab == nil || intent == .key(.marker)
        else {
          Trial.event("unmatched", id)
          if markerLab != nil {
            throw CueError.message("This test only accepts a marker. Say “Mark this frame”.")
          }
          throw CueError.message(
            "Resolve test · Say “Mark this frame”, “Set in point” or “Set out point”.")
        }
        Trial.event(voice ? "recognized" : "typed", id, detail: intent.id)
      }
      var inferred = false
      if intent == .unknown && useInference && LocalReasoning.canSuggest(text, enabled: true) {
        note = "Looking for a local suggestion…"
        if let guess = try await LocalReasoning.proposal(text, for: focus) {
          inferred = true
          intent = guess
        }
      }
      guard Policy.mayAct(practice: practice, current: session == id) else { return }
      guard intent != .unknown else {
        throw CueError.message("No match. Try “Open Figma”, “Show me Export” or “Ask …”.")
      }
      if case .ask = intent { note = "Thinking on this Mac…" }
      if case .windowQuestion = intent { note = "Reading named controls locally…" }
      let found: [Plan]
      if let markerLab {
        guard let focus, focus == Desktop.frontmost(), intent == .key(.marker), !inferred else {
          throw CueError.message("Select the blank Resolve timeline first.")
        }
        let frame = try await markerLab.preview(id: id)
        guard focus == Desktop.frontmost() else { throw CueError.message("Return to Resolve.") }
        found = [.markerPreview(in: focus, id: id, frame: frame, voice: voice)]
      } else {
        found = try await desktop.plans(
          for: intent, in: focus, voice: voice, inferred: inferred,
          guideOnly: guide, verified: fastVoice, useOCR: useOCR)
      }
      guard Policy.mayAct(practice: practice, current: session == id) else { return }
      guard let first = found.first else { throw CueError.message("No matching action.") }
      if !first.review && found.count == 1 {
        try await perform(first, approved: false, id: id, since: t)
      } else {
        plans = found
        if Trial.enabled && markerLab == nil { access = true }
        let ready = Tick.now
        previewTime = ready
        Trial.event(
          "preview", id, at: ready,
          detail: markerLab != nil ? "markerAPI" : access ? "permitted" : "rechecked"
        )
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
          : custom != nil
            ? "Saved phrase · Check the shortcut"
            : inferred
              ? "Local suggestion · review first"
              : found.count == 1 ? "Check the target" : "Choose a match"
        selectionExpires = Task {
          try? await Task.sleep(for: .seconds(12))
          guard !Task.isCancelled, self.session == id else { return }
          Trial.event("expired", id)
          let restore = self.numbered ? "Show numbers" : self.heard
          self.clearDecision()
          if !restore.isEmpty { self.entry = restore }
          self.note = "Preview expired. Press Return to refresh."
          self.refocus()
          await self.desktop.reader.clear()
        }
      }
    } catch { fail(error, id: id) }
  }

  func approve(_ index: Int) {
    guard !practice, !working, plans.indices.contains(index) else { return }
    let plan = plans[index]
    let id = session
    let t = Tick.now
    Trial.event("confirm", id, at: t)
    clearDecision()
    working = true
    job = Task {
      do { try await perform(plan, approved: true, id: id, since: t) } catch { fail(error, id: id) }
    }
  }
  private func perform(_ plan: Plan, approved: Bool, id: UUID, since t: UInt64) async throws {
    guard Policy.mayAct(practice: practice, current: session == id) else { return }
    if Trial.enabled {
      guard approved,
        Policy.permitsTrial(
          plan.intent, in: plan.target, inferred: plan.inferred, practice: practice)
      else {
        throw CueError.message("The trial needs a confirmed Resolve key.")
      }
    }
    let response: String
    if let markerLab {
      let sent = try await markerLab.confirm(
        plan: plan, approved: approved, session: id, practice: practice)
      let verified = Tick.now
      Trial.event("posted", id, at: sent, detail: "markerAPI")
      Trial.event("verified", id, at: verified, detail: "markerAPI")
      guard session == id, !Task.isCancelled else { return }
      working = false
      elapsed = nil
      note = "Marker verified in Resolve"
      if let voiceStart, let voiceRelease, let previewTime,
        let receipt = MarkerReceipt(
          down: voiceStart, release: voiceRelease, preview: previewTime,
          confirm: t, sent: sent, verified: verified)
      {
        answer = receipt.text
      } else {
        answer = "Move the playhead to an empty frame, then choose Speak for a voice time."
      }
      return
    } else {
      response = try await desktop.commit(plan, approved: approved, background: behind)
      Trial.event("posted", id)
    }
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
