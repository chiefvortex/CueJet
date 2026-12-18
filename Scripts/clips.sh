#!/bin/bash
# Make local AIFF fixtures. No microphone access, audio output or recording.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-.build/fixtures}"
shift || true
if [[ $# -eq 0 ]]; then set -- Rishi Samantha Daniel Karen; fi
for voice in "$@"; do
    mkdir -p "$dest/$voice"
    i=0
    while IFS=$'\t' read -r label text; do
        i=$((i+1))
        file=$(printf '%s/%s/%03d.aiff' "$dest" "$voice" "$i")
        say -v "$voice" -r "${WORDS_PER_MINUTE:-180}" -o "$file" "$text"
    done < "${CORPUS:-Benchmarks/voice.tsv}"
done
