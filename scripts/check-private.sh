#!/bin/bash
# Fails if anything that will be published names this Mac, its user, or the app's pairing key.
# Usage: scripts/check-private.sh <file or folder>...   (a .dmg is opened and searched too)
set -uo pipefail
words="$(mktemp)"; mount=""
trap '[ -n "$mount" ] && hdiutil detach -quiet "$mount"; rm -rf "$words" ${mount:+"$mount"}' EXIT
{
  echo "/Users/$(id -un)"; id -un; id -F; scutil --get ComputerName; scutil --get LocalHostName
  git config --global user.email; git config --global user.name
  defaults read MobileMeAccounts Accounts 2>/dev/null | sed -n 's/.*AccountID = "\{0,1\}\([^";]*\).*/\1/p'
  for i in en0 en1; do ipconfig getifaddr $i; done
  config="$HOME/Library/Application Support/PhoneDeck/config.json"
  [ -f "$config" ] && plutil -extract token raw "$config"
  # Who is signed in to Claude Code here. Only names and account numbers are read, no sign-in keys.
  for k in emailAddress accountUuid organizationUuid organizationName displayName; do
    plutil -extract "oauthAccount.$k" raw "$HOME/.claude.json"
  done
  plutil -extract userID raw "$HOME/.claude.json"
} 2>/dev/null | awk 'length($0) >= 4' | sort -u > "$words"
[ -s "$words" ] || { echo "nothing to look for" >&2; exit 2; }
bad=0
look() { # prints file names only, never the words themselves
  local found
  # Settings, usage and connections of this computer's own PhoneDeck, Claude Code and Codex. Everyone connects their own.
  found="$(find "$1" \( -name .build -o -name .git -o -name bin -o -name obj -o -name dist \) -prune -o \( -name .claude -o -name '.claude.json' -o -name .codex -o -name .mcp.json -o -name CLAUDE.local.md -o -name .credentials.json -o -name 'claude-usage*' -o -name claude.sock -o -name config.json -o -name '*.jsonl' \) -print)"
  [ -z "$found" ] || { echo "personal settings:"; echo "$found"; bad=1; }
  found="$(LC_ALL=C grep -rlaiF --exclude-dir=.build --exclude-dir=.git --exclude-dir=bin --exclude-dir=obj --exclude-dir=dist -f "$words" "$1")"
  # The project's public address contains the account name, which may contain the name of the Mac's user.
  # The maker's Instagram is in the README on purpose.
  # Only these exact texts are taken out; everything else in the file is searched again.
  found="$(printf '%s' "$found" | while IFS= read -r f || [ -n "$f" ]; do
    LC_ALL=C sed 's|github.com/groovyjimin/PhoneDeck||g; s|\[@groovy_jimin\](https://www.instagram.com/groovy_jimin/)||g' "$f" | LC_ALL=C grep -qaiF -f "$words" && printf '%s\n' "$f"; done)"
  [ -z "$found" ] || { echo "personal information in:"; echo "$found"; bad=1; }
}
for target in "$@"; do
  [ -e "$target" ] || { echo "missing: $target" >&2; exit 2; }
  if [[ "$target" == *.dmg ]]; then
    mount="$(mktemp -d)"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$target" || exit 2
    look "$mount/PhoneDeck.app"; hdiutil detach -quiet "$mount"; rm -rf "$mount"; mount=""
  else look "$target"; fi
done
[ $bad = 0 ] && echo "no personal information found"
exit $bad
