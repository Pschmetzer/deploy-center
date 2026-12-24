#!/bin/bash
# A damaged or half-written line hides nothing after it: `team journal`, `team ack`, the next team-journal entry and the
# journal side of `recurring`. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
tj="$DEPLOYS_CONFIG/team-journal.jsonl"
{ echo '{"at":1767225600,"kind":"forced","project":"old-web","sha":"aaaaaaa","by":"dev-one"}'
  echo '{"at":17672'
  echo '{"at":1767229200,"kind":"forced","project":"new-web","sha":"bbbbbbb","by":"dev-two"}'
  printf '{"at":1767230000,"kind":"appro'; } > "$tj"

expect "team journal --json lists the lines after a damaged one" "$(./deploys team journal --json 2>/dev/null | jq -c '[.[].project]')" '["old-web","new-web"]'
expect "team journal lists them too" "$(./deploys team journal 2>/dev/null | grep -c -- '-web')" 2
./deploys team ack last "looked at it" >/dev/null 2>&1
expect "ack last takes the newest forced line" "$(tail -n 1 "$tj" | jq -r '"\(.kind) \(.project)"' 2>/dev/null)" "ack new-web"
expect "the new entry is a line of its own" "$(./deploys team journal --json 2>/dev/null | jq -c '[.[].kind]')" '["forced","forced","ack"]'

line() { printf '{"at":"2026-01-0%sT10:00:00Z","platform":"Vercel","name":"shop","result":"%s","detail":"%s"}\n' "$1" "$2" "$3"; }
{ line 1 failed "Module not found: left-pad"; line 1 live ""; echo '{"at":"2026'; line 2 failed "Type error in cart.ts line"; line 3 live ""; } > "$DEPLOYS_JOURNAL"
got="$( (export DEPLOYS_LIB=1; . ./deploys >/dev/null 2>&1; . lib/x-recurring.sh; recur_journal shop) 2>/dev/null | jq -sc '[.[].error]')"
expect "recurring: fixes after a damaged line count" "$got" '["Module not found: left-pad","Type error in cart.ts line"]'
got="$( (export DEPLOYS_LIB=1; . ./deploys >/dev/null 2>&1; . lib/x-recurring.sh; recur_line shop 1) 2>/dev/null)"
expect "recurring: the newest error line is the one after it" "$got" "Type error in cart.ts line"

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
