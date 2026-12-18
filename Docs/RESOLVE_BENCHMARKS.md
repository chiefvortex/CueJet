# CueJet in Resolve

**M5 Pro · 64 GB · macOS 27.3 · Resolve 21.2.1 · Parakeet Ultra · 18 December 2026**

The editor and speech tests below measure different parts of a command. Adding their medians would give a misleading estimate of a person's experience. Use the [live voice test](RESOLVE_TEST.md) to measure the whole interaction, including any review.

## How long does Resolve take?

In ten warm trials, the local marker helper took **4.50 ms median, 6.93 ms p95** from a test confirmation signal to an independent read of the exact marker in Resolve. This includes rechecking the target and verifying the marker in the helper. The first isolated trial before the batch took 12.15 ms. Starting the helper process took another 34.75 ms for the batch. Marker Lab starts it ahead of time.

The test used an empty local 24 fps Edit timeline. A separate test driver checked the project and timeline identifiers, required zero existing markers, sent the preview and confirmation messages to the packaged helper, read back the new marker and removed only the matching test UUID. It checked the original state after each trial. There was no microphone, speech model, physical click or keyboard simulation in that time. The live app leaves confirmed markers in place.

[Raw editor timings](results/resolve/editor-only.json) · [Marker helper](../Resources/ResolveMarker.py) · [Independent observer](../Scripts/observe-resolve.py)

## Full paired replay

I replayed the same 434 generated recordings from the three original phrase lists with both pause settings. Every pair had matching clip duration, trailing quiet, voice and intended command. The two passes used separate processes. The Mac was also doing development work. The numbers describe those runs and can vary with system load.

| Metric | Original 96 ms | Earlier 32 ms |
|---|---:|---:|
| All decisions | 409/434 | 410/434 |
| Requested actions | 342/367 | 343/367 |
| Incorrect action labels | 1 | 1 |
| Reused or running drafts | 355 | 367 |
| Last above-threshold sample to match, p50 / p95 | 168.62 / 205.94 ms | 163.68 / 205.96 ms |
| Release to match, p50 / p95 | 0.09 / 37.94 ms | 0.08 / 40.99 ms |
| Release to match, mean | 9.21 ms | 5.91 ms |

The 32 ms gate recovered one “Mark in point” and introduced no new wrong labels. In both runs “Press Preview” became “Press Review” once. This is why button presses and timeline edits still require approval. Of the 409 pairs correct under both settings, the earlier gate finished first on 238. The median paired saving across those 409 was only 0.009 ms. The clearest advantage was on short quiet endings. The release p95 got 3.05 ms slower on this mixed set. There is no blanket speedup.

[Paired summary](results/resolve/paired.json) · Original gate [voice](results/resolve/baseline-voice.json), [extra](results/resolve/baseline-extra.json), [rapid](results/resolve/baseline-rapid.json) · Earlier gate [voice](results/resolve/fast32-voice.json), [extra](results/resolve/fast32-extra.json), [rapid](results/resolve/fast32-rapid.json)

## What changes when you release the key quickly?

Six synthesized voices each said [15 phrases](../Benchmarks/resolve.tsv) at 215 words per minute. There were ten positive requests and five negations per voice. Each recording was converted to mono 48 kHz PCM. The harness shortened or extended the ending to place release roughly 40, 80 or 140 ms after the last sample above threshold. The 16 kHz converter may place that sample slightly differently. Each configuration used the same generated input files.

The old policy could start a provisional decode after 96 ms of quiet. The new policy permits it after 32 ms. Both limit this work to four attempts, invalidate a provisional result on subsequent audible samples and wait for release before routing. The times below measure only the work left after the final replay buffer.

| Quiet ending | 96 ms gate p50 / p95 | 32 ms gate p50 / p95 | Correct decisions, old → new | Median paired saving on mutually correct decisions |
|---|---:|---:|---:|---:|
| 40 ms | [32.56 / 40.46 ms](results/resolve/baseline-40.json) | [31.24 / 34.49 ms](results/resolve/fast32-40.json) | 81 → 81 of 90 | 2.83 ms |
| 80 ms | [33.96 / 43.46 ms](results/resolve/baseline-80.json) | [0.07 / 9.66 ms](results/resolve/fast32-80.json) | 80 → 81 of 90 | 32.17 ms |
| 140 ms | [0.11 / 14.23 ms](results/resolve/baseline-140.json) | [0.06 / 0.09 ms](results/resolve/fast32-140.json) | 81 → 81 of 90 | 0.41 ms |

At an 80 ms ending the new policy used a partial or completed draft in 90/90 recordings, up from 12/90. **0.07 ms** is the median residual work when recognition has often already finished. The median from the last above-threshold sample to a parsed command was **81.99 ms**. It excludes device startup, microphone stop, planning, review, editor execution and display refresh.

The new policy got **51/60 positive actions** and **30/30 refusals** right in each condition. “Mark this frame” worked for all six voices in each run. “Mark in” was sometimes heard as “Margin” or “Marken”. The conditions reused the same speech, so the results represent 90 distinct recordings. None of these runs dispatched a command.

### When the room is noisy

Adding deterministic stationary noise at about −52 dBFS RMS to the 80 ms fixtures kept the input above the quiet threshold. Both policies got **80/90** decisions right. The [original gate](results/resolve/baseline-noise.json) took 35.60 ms median and 41.86 ms p95 after release. The [shorter gate](results/resolve/fast32-noise.json) took 36.52 ms median and 41.53 ms p95. There was no consistent speed advantage. Real rooms and microphones can behave differently.

### First command

Across six fresh processes per condition, the first unpaced decode and lookup took **41.3 ms median** with model preparation alone and **31.5 ms** with a half-second silent clip processed beforehand. Every run used the same first recording. The [measurements](results/resolve/silence-results.json) exclude preparation itself. CueJet moves this one-time decoder invocation to idle startup. It uses zeroes in memory, never starts the microphone and discards any output before the parser. An actual cold model load can still take seconds.

A [second check of the built-in warm-up](results/resolve/app-prime.json) used the same six paired launches on a busier Mac. First-command medians were 59.5 ms without warm-up and 44.7 ms with it. All 36 commands matched in each arm. The difference between these runs is a reason to measure on the same machine at the same time of day before drawing conclusions about another app.

## Reproduce the short-ending test

Build with the same local voices and the Ultra model installed. The commands below create synthetic files and analyze them silently. They do not control Resolve.

```sh
swift build -c release --product cuebench --disable-automatic-resolution
work="$(mktemp -d)"
CORPUS=Benchmarks/resolve.tsv WORDS_PER_MINUTE=215 \
  Scripts/clips.sh "$work/original" Aman Daniel Karen Moira Rishi Samantha
python3 Scripts/resolve-fixtures.py "$work/original" "$work/clips"
for ms in 80 40 140
do
  dir="$work/clips/tail$ms"
  .build/release/cuebench voice "$dir" ultra --paced --draft --original-pause \
    --wav --tsv Benchmarks/resolve.tsv --warm "$dir/Aman/001.wav" \
    --json "$work/baseline-$ms.json"
done
for ms in 140 40 80
do
  dir="$work/clips/tail$ms"
  .build/release/cuebench voice "$dir" ultra --paced --draft \
    --wav --tsv Benchmarks/resolve.tsv --warm "$dir/Aman/001.wav" \
    --json "$work/fast32-$ms.json"
done
```

For the full paired replay, generate the [original three sets](BENCHMARKS.md) once. Use the same directories for both passes with `--paced --draft` and add `--original-pause` for the 96 ms gate. Use the first AIFF of Rishi, Aman and Aman for warm-up on the voice, extra and rapid sets respectively. The recorded passes ran in opposite corpus orders.

The noise stress test adds a uniform integer in [−150, 150] to each signed 16-bit sample before clipping. Each file uses a fresh Python `random.Random(40033 + index)` in sorted path order, starting at zero. The first-use test uses six recordings of phrase 3, one per voice, in unpaced mode. Use `--prime` in place of `--warm` to exercise the app’s in-memory warm-up.

The speech tables use nearest-rank percentiles. Paired savings are the percentile of the per-clip differences. Editor measurements use the conventional median and nearest-rank p95, which is the largest sample at n=10. These were local engineering checks on one busy Mac. No paired Skydive session was measured.

[Original benchmark](BENCHMARKS.md) · [Resolve voice test](RESOLVE_TEST.md) · [CueJet](../README.md)
