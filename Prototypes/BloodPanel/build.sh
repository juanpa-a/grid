#!/bin/bash
# Builds "Blood Panel.app" in the build folder of the repository. It installs nothing and leaves Grid alone.
set -euo pipefail
cd "$(dirname "$0")"

blood="$(command -v blood || echo "$HOME/.blood/bin/blood")"
out="../../build"
app="$out/Blood Panel.app"

mkdir -p "$app/Contents/MacOS"
"$blood" build panel.main -o "$app/Contents/MacOS/BloodPanel"
cp Info.plist "$app/Contents/Info.plist"

# With an identity of its own macOS remembers the Screen Recording permission. Ad hoc, only until the next build.
identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)"
codesign --force --sign "${identity:--}" "$app"
echo "Built $(cd "$out" && pwd)/Blood Panel.app"
