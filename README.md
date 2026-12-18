# CueJet

Type a command or hold a key and speak. CueJet can open an app, point to a control, show numbered buttons, or send a shortcut to the active editor. Common commands stay on the Mac and skip language-model inference.

<img src="Docs/panel.png" alt="CueJet’s Mac command panel showing three timeline commands in a simulated Resolve context" width="560">

[Build](#build-and-run) · [Commands](#commands) · [Measurements](Docs/BENCHMARKS.md) · [Options](Docs/options.png) · [License](LICENSE)

## Build and run

Use an Apple silicon Mac on macOS 26 or later with Xcode 26 or later and Swift 6.2+. The first build needs network access for [FluidAudio](NOTICE.md) and its Swift Package Manager artifacts.

```sh
git clone https://github.com/chiefvortex/CueJet.git
cd CueJet
Scripts/build.sh
open dist/CueJet.app
```

This is an early source release. The script makes a local ad-hoc signed app. It does not install a login item, request elevated privileges or modify privacy settings. Keep the built app in one location. After a rebuild, macOS may ask for permission again. You can set `CUEJET_SIGN_IDENTITY` to a signing identity you control.

1. Press **⌥⇧Space** or click the menu bar icon. Enter `Open Finder` and press Return. You can type without a speech model.
2. In Options, choose **Parakeet v3** and download the optional model once, about 470 MB. It stays in `~/Library/Application Support/CueJet/parakeet-tdt-0.6b-v3`. If present at first launch it is selected automatically. Otherwise the default is an installed Apple speech locale. The first model preparation can take several seconds.
3. Hold **⌥⇧V**, speak when the microphone is ready and release. You can also click the microphone to start and stop. Speech is push-to-talk or manual only. The recording limit is 19 seconds. Press **Esc** to discard.
4. For a reviewed action, check the app and target. Click **Confirm** or **Run**, or press **⌘Return** for the single selected action. Ordinary Return cannot approve an edit. A preview expires after 12 seconds. Escape can cancel a pending action. It cannot reverse an input already sent.

## Commands

| Say or type | Behavior |
|---|---|
| `Open Resolve`, `Open Premiere Pro`, `Switch to Figma` | Resolve a known app or an unambiguous app from the local Applications folders. |
| `Open Downloads`, `Open the movies folder` | Open a standard Finder folder. |
| `Show me Export`, `Point to Library` | Highlight a named control for two seconds. |
| `Show numbers` | Number up to 20 named controls. Type a number, press Return and confirm, or choose a row. |
| `Click Preview` | Present an accessible control for review. Ambiguity produces choices. |
| `Type Rough cut 04` | Insert literal text into a supported focused text field after review. The clipboard stays untouched. |
| `Next tab`, `Find on this page`, `Zoom in`, `Page down` | Send a built-in shortcut. Tab commands require a recognized browser or Finder. |
| `Add marker`, `Set in point`, `Mark out`, `Next frame`, `Play backwards` | Review and send the default timeline shortcut in Resolve, Premiere Pro or Final Cut Pro. |
| `Ask what is a J-cut?` | Ask Apple’s on-device language model if available. |
| `Ask screen which button opens settings?` | Ask about the names of accessible buttons in the current window. |

Use English, one request at a time. The [command catalog](Sources/CueCore/Commands.swift) lists the exact phrases and application identifiers. Timeline shortcuts depend on the focused panel, keyboard layout and your keymap. Test them on a scratch project. A sent key confirms dispatch only. Custom-drawn canvases may omit accessibility labels.

## Options

- **Guide clicks** changes presses into highlights.
- **Keep focus when opening apps** asks macOS to launch applications in the background. Finder folders open normally. Controls and shortcuts target the foreground application.
- **Quick voice commands** skips the default voice preview for direct, non-editing requests. Presses, text insertion, timeline actions, undo, redo, new tabs and inferred suggestions still require review.
- **Local suggestions** lets Apple Intelligence propose one command from a bounded catalog after a miss. The proposal always needs approval. The model cannot run a tool.
- **Read visible labels** uses Vision OCR when the accessibility lookup finds no match and the target has one visible window. An OCR match can only be highlighted.

All five switches start off. See [the options panel](Docs/options.png). The two built-in hotkeys are fixed in this version. The menu icon remains available if another application owns one of them.

## Data and permissions

Ordinary commands use local processing. There is no hosted planner, account, telemetry service or shell executor. The app stores preferences in UserDefaults and optional weights in Application Support. It keeps audio in memory for the current command. You can remove the downloaded model after quitting by deleting the CueJet model folder described above. Model downloads contact the upstream host. Apple services and the applications you control have their own data policies.

- **Microphone** is needed for voice. Apple speech depends on an installed local locale. Parakeet uses a separate Core ML model.
- **App control** is needed for reading named buttons, sending shortcuts or inserting text. In System Settings → Privacy & Security, look for [System & App Protection Override](https://support.apple.com/en-us/149699) on macOS 27.3 and later, or Accessibility on earlier systems. Choose only the apps you intend to control where the system provides that choice.
- **Screen Recording** is needed only for the optional optical fallback. The app analyzes a single window on the device and does not save the image.
- A short exclusion list covers several sensitive apps. It is incomplete. Do not ask the app to handle passwords, private keys or other sensitive content. Always check the destination before confirming.

## How it keeps latency low

The app indexes installed application metadata once. It prepares the chosen Parakeet model in advance and converts audio while you talk. A pause can start a provisional decode. More speech invalidates that draft. Only release can pass a transcript to the router. Known text goes straight to a lookup or an OS service. UI discovery batches accessibility attributes, tracks visited elements and bounds the scan by time and node count. The scan budget cannot interrupt an in-flight macOS call.

See [the reproducible measurements and misses](Docs/BENCHMARKS.md). They distinguish recognition, time after release, native button handling and human review. There is no verified speed comparison with Skydive.

## Test or contribute

```sh
Scripts/check.sh
```

The check runs release tests, both typed command lists, app packaging, the bundled entry-point smoke check and a separate test-window build. The test window opens only when you launch it. The optional [benchmark harness](Sources/CueBench) includes synthetic voice replay and scoring for paired trials.

[CleverLang rules](Policy/Decision.clvr) define eligibility, ranking, review, expiry, audio limits and comparison scoring. Generated [C bindings](Sources/Decision) are checked in, so the ordinary build needs no CleverLang installation. To edit policy, use CleverLang 0.2.1 and run the following.

```sh
Scripts/policy.sh
clever prove Policy/Decision.clvr --verify Policy/Decision.proofs.json
Scripts/check.sh
```

The [proof manifest](Policy/Decision.proofs.json) covers the stated decision rules. Speech quality, signal thresholds, application identity, permissions and external user interfaces still need empirical checks.

MIT for CueJet. See [credits and model licenses](NOTICE.md).
