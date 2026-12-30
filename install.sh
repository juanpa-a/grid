#!/bin/bash
# Builds Grid, installs it in ~/Applications and opens it.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh

built="build/Grid.app"
folder="$HOME/Applications"
app="$folder/Grid.app"
id_of() { /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null || true; }
# Another app can have the same name. Only replace our own.
if [ -e "$app" ] && [ "$(id_of "$app")" != "$(id_of "$built")" ]; then
  echo "$app is a different app ($(id_of "$app")). Quit it and move it away, then try again." >&2
  exit 1
fi
mkdir -p "$folder"
staging="$(mktemp -d "$folder/.grid.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$built" "$staging/Grid.app"
rm -rf "$app"
mv "$staging/Grid.app" "$app"
# With -n it opens even if one is already running, and the new one quits the old one.
open -n "$app"
echo "Grid is installed in ~/Applications and running."
