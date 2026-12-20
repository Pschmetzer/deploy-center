#!/bin/bash
# Tests for `deploys compact` (lib/autocompact.sh): made-up account folders, no real account is touched.
# Run: bash tests/cli/autocompact.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_HOME="$tmp/home/.claude"
mkdir -p "$tmp/home/.claude" "$tmp/config/claude-profiles/a" "$tmp/config/claude-profiles/b"
echo '{"env":{"X":"1"},"modelSettings":{"claude-sonnet-5-5":{"autoCompactWindow":300000,"keep":true}}}' > "$tmp/home/.claude/settings.json"
echo '{broken' > "$tmp/config/claude-profiles/b/settings.json"
expect "not managed at first" "$(./deploys compact status 2>&1 | cut -c1-22)" "Auto-compact: not mana"
./deploys compact set 50 >/dev/null 2>&1; expect "too small is refused" "$?" "1"
./deploys compact set 400000 >/dev/null 2>&1
s="$tmp/home/.claude/settings.json"
expect "own folder: limit written" "$(jq -r '.modelSettings["claude-opus-5-5"].autoCompactWindow' "$s")" "400000"
expect "own folder: old value replaced" "$(jq -r '.modelSettings["claude-sonnet-5-5"].autoCompactWindow' "$s")" "400000"
expect "own folder: other keys kept" "$(jq -r '.env.X + (.modelSettings["claude-sonnet-5-5"].keep|tostring)' "$s")" "1true"
expect "account without file: created" "$(jq -r '.modelSettings["claude-haiku-5-5"].autoCompactWindow' "$tmp/config/claude-profiles/a/settings.json")" "400000"
expect "unreadable file: left alone" "$(cat "$tmp/config/claude-profiles/b/settings.json")" "{broken"
expect "status json sees the broken one" "$(./deploys compact status --json | jq -r '[.folders[]|select(.ok==false)|.name]|join(",")')" "b"
echo '{}' > "$tmp/config/claude-profiles/b/settings.json"; ./deploys compact apply >/dev/null 2>&1
expect "apply fixes it" "$(./deploys compact status --json | jq -r '[.folders[].ok]|all')" "true"
expect "apply is quiet when all match" "$(./deploys compact apply 2>&1)" ""
./deploys compact off >/dev/null 2>&1; expect "off stops managing" "$(./deploys compact status 2>&1 | cut -c1-22)" "Auto-compact: not mana"
[ "$fails" -eq 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
