#!/bin/bash
# Builds dist/PhoneDeck-<version>-windows.exe on a Mac (or Linux) with dotnet and makensis.
set -euo pipefail
cd "$(dirname "$0")/.."
# makensis stops with an error of its own when no language is set.
export LC_ALL=en_US.UTF-8
version="$(sed -n 's|.*<Version>\(.*\)</Version>.*|\1|p' windows/App/App.csproj)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
dotnet publish windows/App -c Release -o "$work/app" --nologo -v quiet
scripts/check-private.sh "$work/app"
# The uninstaller removes exactly the files that were installed, never the whole folder.
(cd "$work/app"
  find . -type f | sed 's|^\./||; s|/|\\|g; s|.*|Delete "$INSTDIR\\&"|'
  find . -mindepth 1 -type d | sort -r | sed 's|^\./||; s|/|\\|g; s|.*|RMDir "$INSTDIR\\&"|'
  echo 'Delete "$INSTDIR\uninstall.exe"') > "$work/files.nsh"
mkdir -p dist
out="$PWD/dist/PhoneDeck-$version-windows.exe"
makensis -V2 -INPUTCHARSET UTF8 -DVERSION="$version" -DAPP="$work/app" -DFILES="$work/files.nsh" -DOUT="$out" windows/installer.nsi
# The app installs an update only with this signature (windows/Core/Updates.cs).
id="$(security find-identity -p codesigning 2>/dev/null | awk '/"PhoneDeck Local Signing"/{print $2; exit}')" || true
if [ -n "$id" ]; then
  codesign --force --sign "$id" --timestamp=none --digest-algorithm=sha256 --identifier "local.phonedeck.windows.$version" --detached "$out.sig" "$out"
else echo "not signed: the app will not accept this file as an update" >&2; fi
echo "built $out"
