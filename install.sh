#!/bin/bash
# Builds Grid, installs it in ~/Applications and opens it. Same as ⌘ R in Xcode.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then
  echo "Grid needs macOS 26 or later." >&2
  exit 1
fi
if [ "$(xcodebuild -version 2>/dev/null | sed -n 's/^Xcode \([0-9]*\).*/\1/p')0" -lt 260 ]; then
  echo "Grid needs Xcode 26 or later. If it is installed, open it once and run:" >&2
  echo "  sudo xcode-select -s /Applications/Xcode.app" >&2
  exit 1
fi

xcodebuild -project Grid.xcodeproj -scheme Grid -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -quiet build
echo "Grid is installed in ~/Applications and running."
