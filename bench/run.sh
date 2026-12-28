#!/bin/bash
# Measures a build made with BENCH while it presses its own shortcuts, and opens the installed copy again.
# Do not touch the keyboard or the mouse until it finishes, which takes about a minute.
# usage: bench/run.sh <Grid.app> <folder for the results>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$2"
tool="$(mktemp -d)"
trap 'rm -rf "$tool"; open -n "$HOME/Applications/Grid.app"' EXIT
swiftc -O "$here/observer.swift" -o "$tool/observer"
"$tool/observer" "$1" "$2"
tail -1 "$2/events.txt"
python3 "$here/report.py" "$2"
