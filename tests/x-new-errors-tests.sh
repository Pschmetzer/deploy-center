#!/bin/bash
# deploys new-errors: the comparison on made-up log lines; no network.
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

a="$(printf '%s\n' '2026-12-01T10:00:00Z Error: user 17 not found' '2026-12-01T11:00:00Z Error: user 99 not found' | lib newerr_shapes)"
expect "one shape for two lines" "$(jq -c '[length, .[0].n]' <<<"$a")" '[1,2]'
r="$(lib newerr_judge "$a" '{}' 100 50)"
expect "first run only records" "$(jq -c '[.first, .new]' <<<"$r")" '[true,[]]'
b="$(printf '%s\n' 'Error: user 5 not found' 'TypeError: cart is undefined' | lib newerr_shapes)"
r="$(lib newerr_judge "$b" "$(jq -c .store <<<"$r")" 300 200)"
expect "only the new one" "$(jq -c '[.new[].sample]' <<<"$r")" '["TypeError: cart is undefined"]'
r2="$(lib newerr_judge "$b" "$(jq -c .store <<<"$r")" 400 200)"
expect "still new while that release is live" "$(jq '.new | length' <<<"$r2")" "1"
r3="$(lib newerr_judge "$b" "$(jq -c .store <<<"$r")" 600 500)"
expect "known after the next release" "$(jq '.new | length' <<<"$r3")" "0"
exit "$fails"
