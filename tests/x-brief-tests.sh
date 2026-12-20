#!/bin/bash
# deploys brief: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
export DEPLOYS_JOURNAL="$DEPLOYS_CONFIG/journal.jsonl"
printf '{"shop":{"purpose":"Sells socks","todo":["imprint"]}}' > "$DEPLOYS_CONFIG/cards.json"
printf '[{"id":1,"project":"shop","due":"2999-01-01","text":"export"},{"id":2,"project":"docs","due":"2999-01-01","text":"other"}]' > "$DEPLOYS_CONFIG/promises.json"
printf '{"at":"2026-01-02T00:00:00Z","name":"shop","result":"failed","detail":"build"}\n' > "$DEPLOYS_CONFIG/journal.jsonl"
r="$(lib x_brief_main shop --offline --json)"
expect "what is noted" "$(jq -c '[.card.purpose, [.promises[].text], [.deploys[].result]]' <<<"$r")" '["Sells socks",["export"],["failed"]]'
expect "as text" "$(lib x_brief_main shop --offline | grep -c -e 'imprint' -e 'promised for 2999')" 2
exit "$fails"
