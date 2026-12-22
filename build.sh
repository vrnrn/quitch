#!/bin/sh
# Builds build/Quitch.app with nothing but the Swift compiler.
#   ./build.sh           build only
#   ./build.sh install   build, copy to /Applications and open
#   ./build.sh dmg       build the download, build/Quitch.dmg
set -eu
cd "$(dirname "$0")"
app=build/Quitch.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
# Compiled from Icon/Quitch.icon, so building needs no Xcode. After editing it in Icon Composer:
#   xcrun actool Icon/Quitch.icon --compile Icon --platform macosx --minimum-deployment-target 27.0 \
#     --app-icon Quitch --output-partial-info-plist /dev/null
cp Icon/Quitch.icns Icon/Assets.car "$app/Contents/Resources/"
swiftc -O -wmo -swift-version 6 -target arm64-apple-macosx27.0 Sources/*.swift -o "$app/Contents/MacOS/Quitch"
swiftc -Osize -swift-version 6 -target arm64-apple-macosx27.0 Guard/main.swift -o "$app/Contents/MacOS/QuitchGuard"
strip -x "$app/Contents/MacOS/Quitch" "$app/Contents/MacOS/QuitchGuard"
# A real identity keeps an optional Accessibility grant valid across rebuilds.
# The download is signed without one, because a personal certificate has personal details in it.
[ "${1:-}" = dmg ] && QUITCH_SIGN=-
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

if [ "${1:-}" = dmg ]; then
  disk=$(mktemp -d)
  ditto "$app" "$disk/Quitch.app"
  ln -s /Applications "$disk/Applications"
  hdiutil create -quiet -ov -fs APFS -format ULFO -volname Quitch -srcfolder "$disk" build/Quitch.dmg
  rm -rf "$disk"
  echo "Built build/Quitch.dmg"
fi
