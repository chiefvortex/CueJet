# Measuring CueJet

**December 18, 2026 · Apple M5 Pro · 64 GB · macOS 27.3 · arm64 release build**

How much time do you wait after you stop speaking? How often did the command mean what you intended? These are separate measurements. The tests below use synthesized English, local inference and purpose-built test windows. There is no direct Skydive measurement.

## Voice at speaking speed

I replayed 218 generated clips through the same format converter and speech collector as the app. Each clip was replayed twice at its recorded pace. One pass waited for the last buffer to start Parakeet v3. The other allowed a speculative decode during a pause. Both passes ended at the same parsed command on all 218 recordings.

| Time interval | With early decoding, median | With early decoding, p95 | Wait until release, median | Wait until release, p95 |
|---|---:|---:|---:|---:|
| Last signal above threshold → parsed command | **194.93 ms** | 209.98 ms | 235.04 ms | 252.26 ms |
| Last buffer → parsed command | 0.094 ms | 41.86 ms | 39.87 ms | 52.12 ms |

The difference between the first row’s medians was about **40 ms**. On the 206 mutually correct clips, the early version had less work after the last buffer on 192. A draft was used on 184 of 218 clips, including jobs still finishing at release. The remaining 34 took a median 41.10 ms after release. A speech engine that is already working can finish before you lift your finger.

**Why 0.094 ms is not the total response time.** These voices have a median 194.75 ms of quiet audio at the end. The first row adds each clip’s own quiet duration back to the measured time after the last buffer. The signal boundary is the last converted sample above 0.001 absolute magnitude at 16 kHz. That is an acoustic proxy. The second row measures only what remains from the simulated release. Neither includes the physical microphone, a hardware key event, stopping the audio device, drawing the panel, review time or an editor’s response.

The app starts a draft after at least 96 ms of quiet, at most four times per command. The draft is never sent to an app before release. A later sample over the threshold invalidates it. Background noise may prevent drafts and very quiet speech may be missed. For example, all 30 Aman clips took the normal decode path, while both sets of Samantha clips used early decoding. The rate of reuse in a real room is unknown.

The data include one warm, prepared process per set. The first process in this series needed 13.41 s to prepare its model, including setup outside the measured interval. Subsequent launches here took roughly 104–128 ms. The app prepares the selected local model on launch. These figures exclude any model download.

[Early voice](results/draft-voice.json) · [Early extra](results/draft-extra.json) · [Baseline voice](results/paced-voice.json) · [Baseline extra](results/paced-extra.json)

## What the commands got right

An exact match means the app or shortcut identifier, the normalized label and operation, a stop, or the intended refusal matched the fixture. This is a command-level metric. It cannot establish word error rate, the quality of free-form dictation, whether an editor accepted a shortcut, or how well the model understands a particular person.

| Category | Correct | Total |
|---|---:|---:|
| Open application | 52 | 56 |
| Open folder | 14 | 14 |
| Keyboard shortcut | 67 | 74 |
| Named press | 29 | 29 |
| Highlight | 13 | 14 |
| **Requested actions only** | **175** | **187** |
| Stop | 4 | 4 |
| Reject | 27 | 27 |
| **All decisions** | **206** | **218** |

That is 93.6% on positive commands and 94.5% overall. Eleven requested actions produced no match. One guide interpreted “Where is save?” as “Where is saved?” No mistaken button press was observed in this sample. The test is small and the commands are narrow.

| Synthetic voice | List | Correct |
|---|---|---:|
| Rishi | First | 25 / 32 |
| Daniel | First | 31 / 32 |
| Karen | First | 32 / 32 |
| Samantha | Both | 62 / 62 |
| Aman | Extra | 28 / 30 |
| Moira | Extra | 28 / 30 |

The [first list](../Benchmarks/voice.tsv) was used during parser development, including joining words split by transcription. The [additional list](../Benchmarks/extra.tsv) tests a different mix of phrases. Both lists exercise features the app was built for. The 62 written requests include alternate phrasings, a stop and eight refusals. The typed tests match 62/62. Six synthetic voices are not a representative sample of human speech. In particular, missed “tab” commands in the Rishi voice are a reason to leave voice review on when first trying the app.

### Model selection on the first 128 clips

These replays feed recorded audio as fast as the converter can supply it. Parakeet processes the clip at the end. Apple speech can process some audio earlier. The remaining latencies are therefore specific to the replay setup. The app offers Parakeet v3 and Apple speech. Parakeet v2 was an additional benchmark.

| Engine | Correct | No match on requested action | Other mismatch | Median after final buffer | p95 |
|---|---:|---:|---:|---:|---:|
| [Parakeet v3](results/v3.json) | 120 | 7 | 1 | 31.60 ms | 41.28 ms |
| [Parakeet v2](results/v2.json) | 115 | 12 | 1 | 35.91 ms | 38.00 ms |
| [Apple en_IN](results/en_IN.json) | 84 | 37 | 7 | 34.83 ms | 46.44 ms |
| [Apple en_US](results/en_US.json) | 83 | 38 | 7 | 33.45 ms | 44.95 ms |

Parakeet v3 also got [86 of 90 additional clips](results/extra.json) right. Its pooled full-clip decode and routing took **31.79 ms median, 41.69 ms p95** across the two unpaced sets. This is a useful measure of full inference work when a draft is unavailable. The paced and unpaced experiments were run separately. Results vary with background work, cold caches, OS versions and voice packs.

## A real button in a controlled window

| Path | Samples | Median | p95 | Maximum |
|---|---:|---:|---:|---:|
| [Typed phrase to native handler](results/buttons.txt) | 200 | 4.84 ms | 8.24 ms | 30.46 ms |
| Recorded speech, full decode to native handler | 29 | 42.51 ms | 69.11 ms | 70.89 ms |

The first typed press took 52.35 ms before the 200 warm samples, excluding process launch. [The harness](../Sources/CueBench/Fixture.swift) launches a separate offscreen AppKit child with six real buttons. It parses a phrase, scans accessibility elements, requires a unique enabled match, reads the button independently and invokes its accessibility press. The child reports the label and timestamp from the receiving handler on the shared monotonic clock.

This is an isolated dispatch test. Only correctly routed click cases were eligible for the voice fixture. All 29 qualified. These numbers predate the final duplicate-element and target-permission checks, and use the harness’s controlled child instead of the interactive commit path. They exclude panel rendering, foreground checks, confirmation time, display refresh and unrelated app workloads. A later run while the Mac was locked could not expose the window. The scanner now detects that condition and stops. Reproduce the button tests in an unlocked session.

## Reproduce

Build once, run the typed tests, package the app and verify the stored measurements.

```sh
Scripts/check.sh
BIN="$(swift build -c release --show-bin-path)/cuebench"
"$BIN" report
```

For speech tests, run `"$BIN" install` if Parakeet v3 is missing. The model is downloaded separately. Generate fixtures using the Mac voices shown below at 180 words per minute. If a voice is missing, install it or select an available voice and report the change. Generated audio stays under `.build`.

```sh
Scripts/clips.sh .build/voices Rishi Samantha Daniel Karen
CORPUS=Benchmarks/extra.tsv Scripts/clips.sh .build/extra Aman Moira Samantha
mkdir -p .build/results

"$BIN" voice .build/extra v3 --tsv Benchmarks/extra.tsv --paced --draft --json .build/results/draft-extra.json
"$BIN" voice .build/voices v3 --paced --json .build/results/paced-voice.json
"$BIN" voice .build/voices v3 --paced --draft --json .build/results/draft-voice.json
"$BIN" voice .build/extra v3 --tsv Benchmarks/extra.tsv --paced --json .build/results/paced-extra.json
```

The following tests require app control for the benchmark host and a usable window session. Omit `--buttons` and the `buttons` call for voice-only tests. No fixture uses a microphone.

```sh
"$BIN" buttons 200
"$BIN" voice .build/voices v3 --buttons --json .build/results/v3.json
"$BIN" voice .build/extra v3 --tsv Benchmarks/extra.tsv --buttons --json .build/results/extra.json
"$BIN" report .build/results
"$BIN" voice .build/voices apple --locale en_IN
"$BIN" voice .build/voices apple --locale en_US
```

Supply `--model /path/to/parakeet-tdt-0.6b-v2` with `v2` to measure a separate local model. `--wav` selects numbered WAV files in place of AIFF. `--warm path/to/example.wav` runs an excluded warm-up clip for Parakeet. `cuebench local` checks optional on-device language capabilities. Reported percentiles use nearest rank, pooling raw observations before sorting. The first two speech commands above alternate which configuration runs first across the two lists. This was a single pass per condition.

## A fair Skydive comparison

[OpenAI describes a response test that begins with new on-screen information and ends at a click](https://openai.com/index/meet-skydive/). The tests above use other boundaries. [Skydive may use shared plan usage and credits](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac). No trial data for Skydive is included. The following manual protocol measures a separate question about the same visible task on the same Mac.

1. Use a clean test desktop without unrelated material. Get approval for any app control, sharing, usage and recording. Warm both products and note their versions, modes and connection conditions. Leave normal review settings in place.
2. Run `open "dist/CueJet Test.app"` after `Scripts/check.sh`. With just that window visible, issue “Click Preview”, “Click Library”, “Click Details”, “Click Blue”, “Click Cancel” and “Click Export”. Rotate the order and alternate which product starts each pair. Avoid repeating the last successful target. Run five matched pairs per label.
3. For typed trials, time from submitting the request to the first visible correct change in the window. Count approval time. Measure from a local recording or independent time source with the same resolution. A wrong first action is a failure even if corrected. Use 10,000 ms and success 0 for a 10-second timeout. Record elapsed time to failure for a wrong action. Keep every trial.
4. Use a separate file for voice. Replay the same audio to both tools and use a common origin such as the start of speech. This captures any work done before speech ends. Never substitute the internal timings from the tables above.
5. Copy the [empty paired TSV](../Benchmarks/paired.tsv) and enter a unique trial ID, label, elapsed milliseconds and 0 or 1 for each product. A correct result wins over a failure. Equal successful times and two failures are neutral. Latency percentiles use pairs where both succeeded. Report success counts alongside timing.

```sh
cp Benchmarks/paired.tsv .build/measured.tsv
# Fill the copy with real paired observations before scoring.
"$BIN" compare .build/measured.tsv
```

A win on this test would apply to the six named buttons and these settings only. It would leave general visual reasoning, cross-app workflows and editing accuracy untested.
