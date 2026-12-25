#!/bin/bash
# `deploys capabilities`: read from the help lines, reads only, no platform is asked.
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
mkdir -p "$HOME" "$DEPLOYS_CONFIG"

j="$(./deploys capabilities --json)"
q() { jq -r "$1" <<<"$j"; }
expect "version is --version's" "$(q .version)" "$(./deploys --version)"
expect "a flag from a continuation line" "$(q '.commands[] | select(.name=="deploy-changed") | .flags | index("--only") != null')" true
expect "an extra command (lib/x-*.sh)" "$(q '.commands[] | select(.name=="capabilities") | .flags | join(" ")')" "--json"
expect "each command once" "$(q '[.commands[].name] | length == (unique | length)')" true
expect "platforms with their caps" "$(q '.providers[] | select(.id=="vercel") | .caps.sha')" true
./deploys capabilities --nope >/dev/null 2>&1 && fail "an unknown flag is refused" "exit 0" || ok "an unknown flag is refused"

echo; [ "$fails" = 0 ] && echo "capabilities tests: all ok" || { echo "capabilities tests: $fails failed"; exit 1; }
