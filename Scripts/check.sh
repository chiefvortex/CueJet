#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test -c release --disable-automatic-resolution
swift build -c release --product cuebench --disable-automatic-resolution
bin="$(swift build -c release --show-bin-path)/cuebench"
"$bin" routes Benchmarks/voice.tsv
"$bin" routes Benchmarks/extra.tsv
"$bin" routes Benchmarks/rapid.tsv
"$bin" report
Scripts/build.sh
dist/CueJet.app/Contents/MacOS/CueJet --practice-preview .build/checked-practice.png
Scripts/fixture.sh
