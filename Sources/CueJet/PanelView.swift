import AppKit
import CueCore
import SwiftUI

struct Wings: Shape {
  func path(in box: CGRect) -> Path {
    var path = Path()
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: box.minX + box.width * x, y: box.minY + box.height * y)
    }
    for (offset, width) in [(0.0, 0.98), (0.27, 0.68), (0.54, 0.38)] {
      path.move(to: p(0.02, 0.14 + offset))
      path.addLine(to: p(width, 0.14 + offset))
      path.addLine(to: p(width - 0.17, 0.32 + offset))
      path.addLine(to: p(0.02, 0.32 + offset))
      path.closeSubpath()
    }
    return path
  }
}

struct CueIcon: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 198, style: .continuous)
        .fill(
          LinearGradient(
            colors: [Color(white: 0.22), Color(white: 0.055)], startPoint: .top, endPoint: .bottom)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 198, style: .continuous).stroke(
            .white.opacity(0.18), lineWidth: 4)
        )
        .frame(width: 842, height: 842).shadow(color: .black.opacity(0.3), radius: 22, y: 14)
      Wings().fill(.white).frame(width: 532, height: 532).offset(x: 4, y: 12)
    }
    .frame(width: 1024, height: 1024)
  }
}

struct PanelView: View {
  @ObservedObject var model: PanelModel
  @FocusState private var input: Bool
  @Environment(\.colorScheme) private var scheme
  let width: CGFloat = 560
  private var needsResolve: Bool {
    Trial.enabled && model.focus?.bundle != Trial.resolveID && !model.settings && !model.practice
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if model.settings {
        settings
      } else if needsResolve {
        HStack(spacing: 16) {
          VStack(alignment: .leading, spacing: 6) {
            Text("Select the blank timeline").font(.system(size: 19, weight: .semibold))
            Text(Trial.markerLab ? "Voice test  /  Edit page" : "DaVinci Resolve  /  Edit page")
              .font(.system(size: 13)).foregroundStyle(.secondary)
          }
          Spacer()
          Button("Select Resolve") { model.selectResolve() }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }.padding(.horizontal, 20).padding(.vertical, 16)
      } else {
        composer
        if !model.plans.isEmpty {
          decisions
        } else if !model.answer.isEmpty {
          result
        } else if model.note.isEmpty && model.entry.isEmpty && !model.working {
          examples
        }
      }
      footer
    }
    .frame(width: width)
    .background(scheme == .dark ? Color(white: 0.115) : Color(white: 0.987))
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.13))
    )
    .onAppear { input = true }
    .onChange(of: model.settings) { _, active in input = !active }
    .onReceive(NotificationCenter.default.publisher(for: .cueFocus)) { _ in input = true }
    .onExitCommand { model.close() }
  }

  private var header: some View {
    HStack(spacing: 9) {
      Wings().frame(width: 19, height: 19)
      Text("CueJet").font(.system(size: 14, weight: .semibold))
      if Trial.enabled {
        Text(Trial.markerLab ? "Marker test" : "Voice test").foregroundStyle(.secondary)
      }
      if !model.settings && model.practice {
        Text("/").foregroundStyle(.tertiary)
        Text("Practice").fontWeight(.medium)
      } else if !model.settings && !needsResolve, let current = model.focus {
        Text("/").foregroundStyle(.tertiary)
        Text(current.name).lineLimit(1).foregroundStyle(.secondary)
      }
      Spacer()
      if model.settings {
        Button("Done") { model.showSettings() }.buttonStyle(.plain).fontWeight(.medium)
      } else {
        Button {
          model.showSettings()
        } label: {
          Image(systemName: "slider.horizontal.3").frame(width: 28, height: 26)
        }.buttonStyle(.plain).help("Options").accessibilityLabel("Options")
      }
      Button {
        model.close()
      } label: {
        Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).frame(
          width: 22, height: 26)
      }.buttonStyle(.plain).help("Close · Esc").accessibilityLabel("Close")
    }.font(.system(size: 13)).padding(.horizontal, 20).padding(.top, 13).padding(.bottom, 9)
  }

  private var composer: some View {
    HStack(spacing: 12) {
      if model.listening {
        Text(
          model.heard.isEmpty
            ? (model.note == "Starting microphone…" ? "Starting…" : "Listening…") : model.heard
        )
        .font(.system(size: 22, weight: .medium)).lineLimit(2)
        Spacer()
      } else {
        TextField(
          model.practice
            ? "Try a command"
            : model.numbered
              ? "Choose a number"
              : Trial.markerLab
                ? "Say “Mark this frame”"
                : Trial.enabled ? "Say “Set in point”" : "What should I do?",
          text: Binding(
            get: { model.entry },
            set: { new in
              // AppKit can echo the same value when the field regains focus.
              // Only an actual edit should invalidate the preview or a practice result.
              guard new != model.entry else { return }
              model.changed()
              model.entry = new
            })
        )
        .accessibilityLabel("Command")
        .textFieldStyle(.plain)
        .font(.system(size: 23, weight: .medium))
        .focused($input)
        .onSubmit {
          // A repeated Return key can refresh a preview but cannot authorize an action.
          if model.plans.isEmpty || model.numbered { model.send() }
        }
        .disabled(model.working)
      }
      Button {
        if model.listening { model.stopVoice() } else { model.startVoice() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: model.listening ? "stop.fill" : "mic.fill")
            .font(.system(size: 16, weight: .medium))
          Text(model.listening ? "Finish" : "Speak").font(.system(size: 14, weight: .semibold))
        }
        .padding(.horizontal, 14).frame(height: 38).fixedSize()
        .foregroundStyle(model.listening ? Color.white : Color.primary)
        .background(
          model.listening ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
      }.buttonStyle(.plain).accessibilityLabel(
        model.listening ? "Finish command" : "Start voice command"
      )
      .disabled(model.working).help("Speak · hold ⌥⇧V")
    }
    .padding(.horizontal, 20).padding(.vertical, 10)
  }

  @ViewBuilder private var examples: some View {
    let options =
      Trial.markerLab
      ? ["Mark this frame"]
      : Trial.enabled
        ? ["Set in point", "Set out point", "Mark this frame"]
        : model.focus?.editor == true
          ? ["Mark this frame", "Set in point", "Show me Export"]
          : ["Open Finder", "Show numbers", "Ask how to zoom"]
    HStack(spacing: 8) {
      ForEach(options, id: \.self) { phrase in
        Button {
          if Trial.enabled {
            model.send(phrase)
          } else {
            model.entry = phrase
            input = true
          }
        } label: {
          HStack(spacing: 5) {
            Text(phrase)
            Image(systemName: "arrow.up.left").font(.system(size: 9)).foregroundStyle(.secondary)
          }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 7)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
      }
    }.padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 18)
  }

  private var decisions: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !model.heard.isEmpty {
        Text("“" + model.heard + "”").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(
          2)
      }
      ScrollView {
        VStack(spacing: 6) {
          ForEach(Array(model.plans.enumerated()), id: \.offset) { i, plan in
            HStack(spacing: 10) {
              if model.numbered {
                Text(String(i + 1)).font(.system(size: 14, weight: .medium, design: .monospaced))
                  .frame(width: 24)
              }
              VStack(alignment: .leading, spacing: 4) {
                if case .text = plan.operation {
                  ScrollView {
                    Text(plan.intent.title).textSelection(.enabled).frame(
                      maxWidth: .infinity, alignment: .leading)
                  }.frame(maxHeight: 140)
                } else {
                  Text(plan.intent.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                }
                Text(plan.detail).foregroundStyle(.secondary).font(.system(size: 12)).lineLimit(1)
              }
              Spacer()
              Button(
                (plan.intent.modifies ? "Confirm" : "Run")
                  + (model.plans.count == 1 && !model.numbered ? "  ⌘↵" : "")
              ) { model.approve(i) }
              .buttonStyle(.borderedProminent).controlSize(.large)
              .accessibilityLabel("Confirm " + plan.intent.title)
            }.padding(12).background(
              .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
          }
        }
      }.frame(
        height: min(CGFloat(model.plans.count) * 76, 330)
          + (model.plans.first?.intent.id == "insert" ? 118 : 0))
    }.padding(.horizontal, 20).padding(.bottom, 14)
  }
  private var result: some View {
    ScrollView {
      Text(model.answer).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxHeight: 185).padding(.horizontal, 20).padding(.bottom, 16)
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 0) {
      Divider()
      HStack(alignment: .center, spacing: 8) {
        if model.working || model.downloading { ProgressView().controlSize(.small) }
        if !model.note.isEmpty {
          Text(model.note).font(.system(size: 12, weight: .medium)).lineLimit(3)
        } else if !model.settings {
          Image(systemName: "waveform").font(.system(size: 13))
          Text(model.speech.displayName).lineLimit(1)
          if Trial.markerLab { Text("· Resolve API") } else if model.guide { Text("· Guide") }
        } else {
          Text("On device").fontWeight(.medium)
        }
        Spacer(minLength: 8)
        if model.settings {
          Button(Trial.standalone ? "Quit Marker Lab" : "Quit CueJet") { NSApp.terminate(nil) }
            .buttonStyle(.plain)
        } else if needsResolve {
          Text("Microphone off")
        } else if Trial.enabled && !Trial.markerLab && !model.access && !model.listening
          && !model.working
          && model.focus?.bundle == "com.blackmagic-design.DaVinciResolve" && !model.practice
        {
          Button(model.needsAccessSettings ? "Open Settings…" : "Allow Resolve…") {
            model.requestAX()
          }.buttonStyle(.bordered)
            .foregroundStyle(.primary)
        } else if let ms = model.elapsed {
          if model.canSavePhrase {
            let original = model.entry
            Menu("Save phrase for…") {
              ForEach(Shortcut.allCases.filter(\.isEdit), id: \.rawValue) { key in
                Button(Intent.key(key).title) { model.savePhrase(key, matching: original) }
              }
            }.fixedSize().accessibilityLabel("Save this phrase for an editor shortcut")
          }
          Text(ms == 0 ? "<1 ms" : "\(ms) ms").font(.system(size: 12, design: .monospaced))
        } else if model.listening {
          Text("Esc to discard")
        } else if !model.entry.isEmpty && !model.working {
          Button(model.practice ? "Check  ↵" : "Run  ↵") { model.send() }.buttonStyle(.plain)
            .foregroundStyle(.primary)
        } else if !model.working && model.shortcutIssue.isEmpty {
          Text("Hold ⌥⇧V to talk").font(.system(size: 12, weight: .medium))
        }
      }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(
        .vertical, 13)
    }
  }

  private var settings: some View {
    VStack(alignment: .leading, spacing: 13) {
      Divider()
      HStack {
        Text("Voice").fontWeight(.medium)
        Spacer()
        Picker("Voice", selection: $model.speech) {
          ForEach(SpeechChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 338).disabled(model.downloading)
      }
      if model.speech.model != nil {
        if model.modelInstalled {
          Text(
            model.speechReady
              ? model.speech.displayName + " is ready on this Mac."
              : "Preparing the local speech model…"
          ).foregroundStyle(.secondary)
        } else {
          Button(
            "Download " + model.speech.displayName + " (about " + model.speech.downloadSize + ")"
          ) { model.downloadModel() }
          .disabled(model.downloading)
        }
      } else {
        Picker("English", selection: $model.locale) {
          ForEach(["en_IN", "en_US", "en_GB", "en_AU", "en_CA", "en_SG"], id: \.self) { tag in
            Text(Locale.current.localizedString(forIdentifier: tag) ?? tag).tag(tag)
          }
        }.onChange(of: model.locale) { _, _ in model.warm() }
        if !model.speechReady {
          Text("No installed speech model for this locale yet.").foregroundStyle(.secondary)
        }
      }
      Divider()
      toggle(
        "Practice", "Check a phrase and its timing without acting. Resets on quit.", $model.practice
      )
      if !model.phrases.items.isEmpty {
        Menu("Remove a saved phrase…") {
          ForEach(model.phrases.items.keys.sorted(), id: \.self) { phrase in
            if let key = model.phrases.items[phrase] {
              Button("Remove “" + phrase + "” · " + Intent.key(key).title) {
                model.removePhrase(phrase)
              }
            }
          }
        }.fixedSize()
      }
      toggle("Guide clicks", "Point to a control instead of pressing it.", $model.guide)
      toggle(
        "Keep focus when opening apps",
        "Launch apps in the background. Finder folders still open normally.", $model.behind)
      toggle(
        "Quick voice commands", "Skip review for direct navigation. Edits and clicks always ask.",
        $model.fastVoice)
      toggle(
        "Local suggestions", "Ask Apple Intelligence to suggest one command when there’s no match.",
        $model.useInference
      )
      .disabled(!LocalReasoning.available)
      toggle(
        "Read visible labels", "Use on-device OCR in one app window when a label is missing.",
        $model.useOCR)
      Text(
        Trial.markerLab
          ? "This marker test uses Resolve’s local scripting interface."
          : "Choose which apps CueJet may control under \(ControlAccess.displayName)."
      )
      .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
      HStack {
        if !Trial.markerLab {
          Button(
            model.needsAccessSettings
              ? "Open Settings…" : model.access ? "Manage app control…" : "Allow app control…"
          ) {
            model.requestAX()
          }
        }
        if model.useOCR && !Trial.markerLab {
          Button("Screen Recording…") { model.openPreferences("Privacy_ScreenCapture") }
        }
        Spacer()
        Button("Microphone…") { model.openPreferences("Privacy_Microphone") }
      }
      Text("⌥⇧Space opens CueJet. Hold ⌥⇧V to talk. Esc cancels.")
        .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
    }.font(.system(size: 13)).padding(.horizontal, 20).padding(.bottom, 16)
  }
  private func toggle(_ title: String, _ hint: String, _ state: Binding<Bool>) -> some View {
    Toggle(isOn: state) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).fontWeight(.medium)
        Text(hint).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.toggleStyle(.switch).controlSize(.small)
  }
}
extension Notification.Name { static let cueFocus = Notification.Name("CueJetInputFocus") }
