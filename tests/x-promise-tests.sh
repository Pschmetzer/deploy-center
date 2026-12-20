#!/bin/bash
# deploys promise: made-up data in a temporary folder.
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
lib x_promise_main add shop 2999-01-02 "export" >/dev/null
lib x_promise_main add docs 2000-01-02 "fix typo" >/dev/null
r="$(lib x_promise_main --json)"
expect "soonest first" "$(jq -c '[.promises[].id]' <<<"$r")" '[2,1]'
expect "over and left" "$(jq -c '[.promises[].inDays > 0]' <<<"$r")" '[false,true]'
lib x_promise_main kept 2 >/dev/null
expect "done" "$(lib x_promise_main --json | jq '.promises | length')" 1
rc=0; lib x_promise_main add shop soon x >/dev/null 2>&1 || rc=$?
expect "a date is a date" "$rc" 2
exit "$fails"
