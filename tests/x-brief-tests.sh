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
# GitHub not read: said, never shown as "no commits, no pull requests".
mkdir -p "$tmp/bin"; printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
stub='all_json() { echo "[{\"name\":\"shop\",\"repo\":\"acme/shop\"}]"; }; x_brief_main shop'
r="$(PATH="$tmp/bin:$PATH" lib eval "$stub --json")"
expect "a failed read is in --json" "$(jq -c .notRead <<<"$r")" '["last commits","open pull requests"]'
expect "a failed read is said in the text" "$(PATH="$tmp/bin:$PATH" lib eval "$stub" | grep -c 'Not read from GitHub: last commits, open pull requests')" 1
exit "$fails"
