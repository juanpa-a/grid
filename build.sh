#!/bin/bash
# Builds build/Grid.app. It installs nothing.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ] || [ "$(uname -m)" != arm64 ]; then
  echo "Grid needs macOS 26 or later and Apple silicon." >&2
  exit 1
fi
blood="$(command -v blood || echo "$HOME/.blood/bin/blood")"
if [ ! -x "$blood" ]; then
  echo "Grid is written in Blood. Install it first: https://github.com/anomalyco/blood" >&2
  exit 1
fi

app="$PWD/build/Grid.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
(cd Blood && "$blood" build grid.main -o "$app/Contents/MacOS/Grid")
cp App/Info.plist "$app/Contents/Info.plist"
iconutil -c icns App/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

# With a certificate, macOS remembers the permissions from one build to the next. Without one the app is signed
# ad hoc: it works on any Mac, but macOS asks for the permissions again after each change to the code.
identity="${GRID_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)}"
codesign --force --options runtime --timestamp=none --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
