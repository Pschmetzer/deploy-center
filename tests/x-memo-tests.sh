#!/bin/bash
# deploys memo: notes in a temporary config folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

lib x_memo_main demo-shop "wait for the client" >/dev/null
lib x_memo_main demo-api "rotate the key" >/dev/null
expect "one project" "$(lib x_memo_main demo-shop --json | jq -c '[.memos[].text]')" '["wait for the client"]'
lib x_memo_main demo-shop --clear >/dev/null
expect "cleared, the other stays" "$(lib x_memo_main --json | jq -c '[.memos[].project]')" '["demo-api"]'
echo broken > "$DEPLOYS_CONFIG/memos.json"; rc=0; lib x_memo_main demo-api "x" >/dev/null 2>&1 || rc=$?
expect "a damaged file is never overwritten" "$(cat "$DEPLOYS_CONFIG/memos.json") $rc" 'broken 1'
exit "$fails"
