#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B -m unittest discover -s Tests -p 'test_resolve*.py'
swift test -c release --disable-automatic-resolution
swift build -c release --product cuebench --disable-automatic-resolution
bin="$(swift build -c release --show-bin-path)/cuebench"
"$bin" routes Benchmarks/voice.tsv
"$bin" routes Benchmarks/extra.tsv
"$bin" routes Benchmarks/rapid.tsv
"$bin" routes Benchmarks/resolve.tsv
"$bin" report
Scripts/build.sh --with-marker-lab
dist/"CueJet Marker Lab.app"/Contents/MacOS/CueJet --preview .build/marker-home.png --choose-target
dist/"CueJet Marker Lab.app"/Contents/MacOS/CueJet --preview .build/marker-ready.png
dist/CueJet.app/Contents/MacOS/CueJet --practice-preview .build/checked-practice.png
Scripts/fixture.sh
