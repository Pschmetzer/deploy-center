#!/bin/bash
# Round 33 (docs/IDEEN-33-cli.md): small CLI commands and filters. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
root="$PWD"
cli() { bash "$root/deploys" "$@"; }

# --- window next ---
expect "window next: no window" "$(cli window next)" "No deploy window set: deploys are allowed at any time."
echo '{"deny":[{"days":["fri"],"from":"15:00","reason":"weekend"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "window next: open, closes Friday" "$(DEPLOYS_NOW="thu 12:00 2026-12-10" cli window next)" "Open now; closes fri 15:00 2026-12-11 (weekend)."
expect "window next: closed, opens at midnight" "$(DEPLOYS_NOW="fri 16:00 2026-12-11" cli window next)" "Closed now (weekend); opens sat 00:00 2026-12-12."
expect "window next --json" "$(DEPLOYS_NOW="thu 12:00 2026-12-10" cli window next --json | jq -r '"\(.closed) \(.next.closes)"')" "false true"
cli window next extra >/dev/null 2>&1; expect "window next: extra word is a wrong call" "$?" 2
rm "$DEPLOYS_CONFIG/window.json"

echo; [ "$fails" = 0 ] && echo "cli-r33: all passed" || echo "cli-r33: $fails failed"
[ "$fails" = 0 ]
