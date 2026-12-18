# Measuring CueJet

These are the **v0.1.0** measurements. For the shorter pause, the first-command warm-up and the marker test, see the [new Resolve measurements](RESOLVE_BENCHMARKS.md).

**December 18, 2026 · Apple M5 Pro · 64 GB · macOS 27.3 · arm64 release build**

How much time do you wait after you stop speaking? How often did the command mean what you intended? These are separate measurements. The tests below use synthesized English, local inference and purpose-built test windows. There is no direct Skydive measurement.

## Parakeet Ultra on 434 clips

**Ultra got 409/434 decisions right (94.2%).** Counting only commands that requested an action, that was **342/367 (93.2%)**. All 57 refusals and 10 stops matched. The other 25 results comprised 24 misses and one wrong label. “Press Preview” became “Press Review”. That is why every press still needs approval. There was no live button press in this comparison.

| English test | Number of clips | Ultra | Parakeet v3 |
|---|---:|---:|---:|
| [32 phrases](../Benchmarks/voice.tsv) × four voices at 180 wpm | 128 | [120](results/ultra-voice.json) | [120](results/v3.json) |
| [30 extra phrases](../Benchmarks/extra.tsv) × three voices at 180 wpm | 90 | [88](results/ultra-extra.json) | [86](results/extra.json) |
| [36 more phrases](../Benchmarks/rapid.tsv) × six voices at 225 wpm | 216 | [201](results/ultra-rapid.json) | [193](results/rapid-v3.json) |
| **All clips** | **434** | **409** | **399** |

The third list uses different phrases and a different mix of voices. It cannot isolate the effect of speaking faster. These are synthetic English commands, with no personal phrases, model suggestions or editor interaction. The parser was designed around this workflow. Treat the result as a regression test. A person’s microphone, room, accent and vocabulary can change it considerably. Try Practice before turning on quick voice navigation.

| Type of command | Ultra correct | Total |
|---|---:|---:|
| Launch | 103 | 110 |
| Folder | 32 | 32 |
| Shortcut | 135 | 152 |
| Press | 46 | 47 |
| Highlight | 20 | 20 |
| Number controls | 6 | 6 |

By voice, Ultra got 59/66 for Aman, 65/68 for Daniel, 67/68 for Karen, 64/66 for Moira, 57/68 for Rishi and 97/98 for Samantha. In particular, some short tab commands came back as “time”. The router declines those transcripts.

### What the speed numbers cover

Feeding all audio before starting inference, **Ultra took 31.49 ms median and 35.10 ms p95** to decode and route. The v3 equivalents were 31.75 and 38.47 ms. These are whole-clip processing times. The first Ultra preparation took 8.96 seconds on this copy of the model. Later preparations in that series took about 111–126 ms. The app begins warming the model when it starts.

I also delivered the buffers at their recorded pace. With early decoding, Ultra reused or was already processing a provisional result in **354/434** cases. All 434 routing decisions agreed with the unpaced run. The clocks measure recognition and command selection only. They exclude physical microphone and key handling, drawing, any review, app execution and display response.

| Ultra in real-time replay | Early decode median | Early decode p95 | Wait for release median | Wait for release p95 |
|---|---:|---:|---:|---:|
| Last above-threshold sample → parsed command | 171.83 ms | 205.93 ms | 202.35 ms | 245.41 ms |
| Final buffer → parsed command | 0.088 ms | 35.97 ms | 38.28 ms | 53.05 ms |

These clips have a median 163.63 ms of trailing quiet. The tiny median in the second row measures the work **left** after the last buffer arrived. A real speaker who releases immediately can leave the entire recognition step outstanding. The first row adds each clip’s own quiet tail back to the measured interval. Signal end is the last converted sample with absolute amplitude above 0.001 at 16 kHz. The two paced conditions agreed on **434/434** decisions. On the 409 clips correct in both, early decoding finished sooner on **374** and saved **33.58 ms** at the median of the paired differences. That is distinct from subtracting the two column medians. Some trials got slower. This was a single paired replay, with the draft runs first and other development work on the Mac.

Raw paced results with drafts are available for the [first](results/ultra-paced-voice.json), [extra](results/ultra-paced-extra.json) and [rapid](results/ultra-paced-rapid.json) lists. Compare the corresponding [first](results/ultra-wait-voice.json), [extra](results/ultra-wait-extra.json) and [rapid](results/ultra-wait-rapid.json) runs without drafts.

## Parakeet v3 at speaking speed

I replayed 218 generated clips through the same format converter and speech collector as the app. Each clip was replayed twice at its recorded pace. One pass waited for the last buffer to start Parakeet v3. The other allowed a speculative decode during a pause. Both passes ended at the same parsed command on all 218 recordings.

| Time interval | With early decoding, median | With early decoding, p95 | Wait until release, median | Wait until release, p95 |
|---|---:|---:|---:|---:|
| Last signal above threshold → parsed command | **194.93 ms** | 209.98 ms | 235.04 ms | 252.26 ms |
| Last buffer → parsed command | 0.094 ms | 41.86 ms | 39.87 ms | 52.12 ms |

The difference between the first row’s medians was about **40 ms**. On the 206 mutually correct clips, the early version had less work after the last buffer on 192. A draft was used on 184 of 218 clips, including jobs still finishing at release. The remaining 34 took a median 41.10 ms after release. A speech engine that is already working can finish before you lift your finger.

**Why 0.094 ms is not the total response time.** These voices have a median 194.75 ms of quiet audio at the end. The first row adds each clip’s own quiet duration back to the measured time after the last buffer. The signal boundary is the last converted sample above 0.001 absolute magnitude at 16 kHz. That is an acoustic proxy. The second row measures only what remains from the simulated release. Neither includes the physical microphone, a hardware key event, stopping the audio device, drawing the panel, review time or an editor’s response.

The measured release started a draft after at least 96 ms of quiet, at most four times per command. The draft is never sent to an app before release. A later sample over the threshold invalidates it. Background noise may prevent drafts and very quiet speech may be missed. For example, all 30 Aman clips took the normal decode path, while both sets of Samantha clips used early decoding. The rate of reuse in a real room is unknown.

Each set runs in a separate process that prepares the model before replay. The first process in this series needed 13.41 s to prepare its model, including setup outside the measured interval. Subsequent launches here took roughly 104–128 ms. The app prepares the selected local model on launch. These figures exclude any model download.

[Early voice](results/draft-voice.json) · [Early extra](results/draft-extra.json) · [Baseline voice](results/paced-voice.json) · [Baseline extra](results/paced-extra.json)

## What Parakeet v3 got right on the first two lists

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

The [first list](../Benchmarks/voice.tsv) was used during parser development, including joining words split by transcription. The [additional list](../Benchmarks/extra.tsv) tests a different mix of phrases. Both lists exercise features the app was built for. These 62 written requests include alternate phrasings, a stop and eight refusals. The typed tests for these lists match 62/62. Six synthetic voices are not a representative sample of human speech. In particular, missed “tab” commands in the Rishi voice are a reason to leave voice review on when first trying the app.

### Model selection on the first 128 clips

These replays feed recorded audio as fast as the converter can supply it. Parakeet processes the clip at the end. Apple speech can process some audio earlier. The remaining latencies are therefore specific to the replay setup. The app offers Ultra, Parakeet v3 and Apple speech. Parakeet v2 was an additional benchmark.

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
| Parakeet v3, full decode to native handler | 29 | 42.51 ms | 69.11 ms | 70.89 ms |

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

"$BIN" voice .build/extra v3 --tsv Benchmarks/extra.tsv --paced --draft --original-pause --json .build/results/draft-extra.json
"$BIN" voice .build/voices v3 --paced --json .build/results/paced-voice.json
"$BIN" voice .build/voices v3 --paced --draft --original-pause --json .build/results/draft-voice.json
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

To reproduce the larger comparison, keep those two lists and the v3 results in place. Run `"$BIN" install ultra` if the Ultra model is missing. These calls use no microphone or window control. Allow the full duration of the recordings for each paced pass.

```sh
WORDS_PER_MINUTE=225 CORPUS=Benchmarks/rapid.tsv Scripts/clips.sh .build/rapid Aman Daniel Karen Moira Rishi Samantha
"$BIN" voice .build/rapid v3 --tsv Benchmarks/rapid.tsv --json .build/results/rapid-v3.json
for part in voice extra rapid; do
  folder=".build/$part"
  if [ "$part" = voice ]; then folder=".build/voices"; fi
  "$BIN" voice "$folder" ultra --tsv "Benchmarks/$part.tsv" --json ".build/results/ultra-$part.json"
  "$BIN" voice "$folder" ultra --tsv "Benchmarks/$part.tsv" --paced --draft --original-pause --json ".build/results/ultra-paced-$part.json"
  "$BIN" voice "$folder" ultra --tsv "Benchmarks/$part.tsv" --paced --json ".build/results/ultra-wait-$part.json"
done
"$BIN" report .build/results
```

Supply `--model /path/to/parakeet-tdt-0.6b-v2` with `v2` to measure a separate local model. `--wav` selects numbered WAV files in place of AIFF. `--warm path/to/example.wav` runs an excluded warm-up clip for Parakeet. `cuebench local` checks optional on-device language capabilities. Reported percentiles use nearest rank, pooling raw observations before sorting. The v3 speech commands alternate which configuration runs first across the two lists. Each condition ran once per clip. System load and cached assets can affect results.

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
