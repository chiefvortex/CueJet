# A voice test on an empty Resolve timeline

The test is available on the [Resolve timing branch](https://github.com/chiefvortex/CueJet/tree/codex/resolve-voice-timing). Use **CueJet Marker Lab** to see how long a real command takes on your Mac. Each run can add one blue marker after you confirm it. The app reports the time to preview, the time spent reviewing, and the time from confirmation until Resolve reports the marker.

<img src="marker-lab.png" width="560" alt="CueJet Marker Lab ready to hear Mark this frame in DaVinci Resolve">

## Set up

Use the branch checkout below if you are starting from scratch. The 0.1.0 release does not include Marker Lab.

```sh
git clone --branch codex/resolve-voice-timing https://github.com/chiefvortex/CueJet.git
cd CueJet
```

1. Build from this checkout with `Scripts/build.sh --with-marker-lab`. It creates both apps in `dist/`. Use **CueJet Marker Lab.app** for this test. Keep the same copy in place to avoid repeated permission prompts after a rebuild.
2. In a **local** Resolve library, make a project named `CueJet Voice Lab`. Give it one empty timeline called `Voice test`. Use **24 fps**, non-drop timecode and the **Edit** page. Click a blank part of the timeline. No footage is needed.
3. Open Marker Lab. If it shows [Select Resolve](marker-start.png), click it. Choose **Parakeet Ultra** in Options if it is available. Wait for the local model to be ready. The first load can take several seconds.
4. Click **Speak** and allow microphone access for this app if asked. Wait for **Listening…**. Say **“Mark this frame”**, then click **Finish**. With the other CueJet app closed, you can also hold **⌥⇧V** until you finish speaking.
5. Check the action, timeline and frame number. **Confirm** or **⌘Return** adds the marker. **Esc** cancels a pending action. The preview expires after 12 seconds.
6. Read the times in the panel. Move the playhead to a fresh frame for the next run. Keep misses in the count. Test once from cold, then repeat at least five times after the model has warmed up.

The marker example button runs a **typed** preview. It does not start the microphone. If the panel is on another desktop, switch to Resolve and press **⌥⇧Space**. If the global shortcut is in use, click the menu bar icon or reopen **CueJet Marker Lab.app** in Finder. If the microphone was denied, use **Options → Microphone**. The two apps have separate permission records.

## What Marker Lab can change

This mode uses [ResolvePython](../Resources/ResolveMarker.py) from a standard DaVinci Resolve installation on macOS. It requires an available local scripting interface. It does not enable scripting, change macOS privacy settings or send keyboard events. It is a separate launch choice. A declined keyboard command never switches to the API.

The helper only accepts preview and confirm messages with a session ID. The dedicated project may have a ` YYYYMMDD-HHMMSS` suffix. The helper rejects other project and timeline names, non-local libraries, media on the timeline, unsupported timecode, an existing marker at the playhead, or a changed project, timeline or playhead between preview and confirmation. It supports whole-number rates of 24, 25, 30, 48, 50 and 60 fps. It writes a marker called `CueJet test` with a one-time ID. It checks the marker in Resolve before reporting success. If the response is uncertain, inspect the timeline before trying again. The application never removes markers.

Run the following with the lab project open for a read-only connection check.

```sh
"dist/CueJet Marker Lab.app/Contents/MacOS/CueJet" --check-resolve-lab
```

## Reading the numbers

| Interval | What it includes |
|---|---|
| Start to marker | Press or Speak through verified marker, including microphone setup, speech, review and the editor |
| Release to marker | Release or Finish through the verified marker, including review |
| Preview | Release through the prepared action, including stopping input, recognition and target checks |
| Review | Prepared action through confirmation, including drawing the preview and your reaction |
| Resolve | Confirmation through the app receiving a verified marker response |

The display measures state reported by the application. It does not time the next visible monitor refresh. The interval after release depends on when you stop speaking. The optional signal estimate uses the last above-threshold converted sample at −60 dBFS. Noise, audio device buffering and resampling can affect it.

## Independent measurement

For a separate read from another ResolvePython process, quit the lab app first. In a terminal at the repository root, run the following. The command creates a private temporary folder. Only the opt-in trace includes timing events. It contains no recorded audio, transcripts, timeline names or screen images.

```sh
umask 077
trial="$(mktemp -d)"
touch "$trial/events.tsv"
rp="/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Applications/ResolvePython"
"$rp" -I -B Scripts/observe-resolve.py --check
open -g --stdout "$trial/events.tsv" "dist/CueJet Marker Lab.app"
"$rp" -I -B -u Scripts/observe-resolve.py \
  --events "$trial/events.tsv" --out "$trial/observations.jsonl"
```

Wait for the observer to say it is watching. Run the test without clicking elsewhere during review. Stop the observer with **Control-C** when finished, or let it stop after 15 minutes. Run the report in the same terminal.

```sh
swift build -c release --product cuebench --disable-automatic-resolution
.build/release/cuebench resolve "$trial/events.tsv" "$trial/observations.jsonl"
```

The [scorer](../Sources/CueCore/ResolveReport.swift) counts a voice success only with ordered voice events, a baseline for that session, confirmation, dispatch, and an independent matching read within two seconds of confirmation. Marker Lab also requires a successful app receipt and the exact session tag. A single read may lag the actual change by the polling interval and the cost of the call. `helperOnly` means the app verified the write without an independent observation. `excludingReview` subtracts the entire review interval, including drawing. It is a diagnostic estimate. Keep the actual total in comparisons.

## Test the keyboard path separately

For [regular shortcuts](resolve-keys.png), quit the two apps and use `open -g --stdout "$trial/events.tsv" dist/CueJet.app --args --resolve-trial` in a new trial folder. Use the same observer and report. The foreground target must be Resolve. The supported commands are **Set in point**, **Set out point**, **Mark this frame**, **Next frame** and **Previous frame**. Use the default Resolve keymap. Keep the scratch timeline selected throughout. The keyboard path checks the active app and window. Only the API helper enforces the scratch project name and playhead at execution.

Keyboard delivery needs macOS permission to control the editor. Where available, [choose just DaVinci Resolve](https://support.apple.com/en-us/149699). In the macOS 27.3 test, the first request appeared in the **+** menu under **System & App Protection Override**. If there is no dialog, use **Open Settings → + → CueJet → Choose Apps**. Marker Lab needs no such override.

[Replay and editor measurements](RESOLVE_BENCHMARKS.md) · [Back to CueJet](../README.md)
