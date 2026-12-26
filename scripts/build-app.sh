#!/bin/bash
# Builds dist/PhoneDeck.app
set -euo pipefail
cd "$(dirname "$0")/.."
# Apple silicon and Intel in one app.
arch=(--arch arm64 --arch x86_64)
swift build -c release "${arch[@]}" --product PhoneDeck
bin="$(swift build -c release "${arch[@]}" --show-bin-path)"
app=dist/PhoneDeck.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/PhoneDeck" "$app/Contents/MacOS/"
# The debug map and local symbols name the folders of the Mac that built it.
strip -S -x "$app/Contents/MacOS/PhoneDeck"
cp Resources/Info.plist "$app/Contents/"
cp Resources/index.html Resources/icons.json Resources/LICENSE-ICONS.md "$app/Contents/Resources/"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"
swiftc -o "$work/make-icon" scripts/make-icon.swift
for n in 16 32 128 256 512; do
  "$work/make-icon" "$work/AppIcon.iconset/icon_${n}x${n}.png" $n 1
  "$work/make-icon" "$work/AppIcon.iconset/icon_${n}x${n}@2x.png" $((n * 2)) 1
done
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
"$work/make-icon" "$app/Contents/Resources/touch-icon.png" 180 0
# The same certificate every time keeps the macOS permissions across updates (make-signing-cert.sh).
id="$(security find-identity -p codesigning | awk '/"PhoneDeck Local Signing"/{print $2; exit}')"
[ -n "$id" ] || { echo "run scripts/make-signing-cert.sh first" >&2; exit 1; }
codesign --force --sign "$id" "$app"
codesign --verify --strict "$app"
echo "built $app"
