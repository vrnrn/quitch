#!/bin/sh
# Builds build/Quitch.app with nothing but the Swift compiler.
#   ./build.sh           build only
#   ./build.sh install   build, copy to /Applications and open
set -eu
cd "$(dirname "$0")"
app=build/Quitch.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp Icon/Quitch.icns "$app/Contents/Resources/Quitch.icns"
swiftc -O -wmo -swift-version 6 -target arm64-apple-macosx27.0 Sources/*.swift -o "$app/Contents/MacOS/Quitch"
swiftc -Osize -swift-version 6 -target arm64-apple-macosx27.0 Guard/main.swift -o "$app/Contents/MacOS/QuitchGuard"
strip -x "$app/Contents/MacOS/Quitch" "$app/Contents/MacOS/QuitchGuard"
# A real identity keeps an optional Accessibility grant valid across rebuilds.
# Set QUITCH_SIGN=- to sign without one, as the release downloads are.
identity=${QUITCH_SIGN:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')}
# Hardened runtime: no other program can inject code into Quitch.
codesign --force --options runtime --sign "${identity:--}" "$app/Contents/MacOS/QuitchGuard"
codesign --force --options runtime --sign "${identity:--}" "$app"
echo "Built $app"

if [ "${1:-}" = install ]; then
  pkill -TERM -x Quitch 2>/dev/null && sleep 1 || true
  rm -rf /Applications/Quitch.app
  ditto "$app" /Applications/Quitch.app
  open /Applications/Quitch.app
  echo "Installed. Press Command-Space, then type quitch for its settings."
fi
