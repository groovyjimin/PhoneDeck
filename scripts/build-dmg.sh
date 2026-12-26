#!/bin/bash
# Packs dist/PhoneDeck.app into dist/PhoneDeck-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/check-private.sh dist/PhoneDeck.app
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ditto dist/PhoneDeck.app "$work/PhoneDeck.app"
ln -s /Applications "$work/Applications"
hdiutil create -quiet -ov -volname PhoneDeck -srcfolder "$work" -format UDZO "dist/PhoneDeck-$version.dmg"
hdiutil verify -quiet "dist/PhoneDeck-$version.dmg"
echo "built dist/PhoneDeck-$version.dmg"
