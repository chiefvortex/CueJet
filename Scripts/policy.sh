#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$PATH"
src=Policy/Decision.clvr
clever check "$src"
clever prove "$src"
clever test "$src" --all
clever c "$src" -o Sources/Decision/Decision.c
clever header "$src" -o Sources/Decision/include/Decision.h
