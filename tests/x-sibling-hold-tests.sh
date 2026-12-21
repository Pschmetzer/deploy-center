#!/bin/bash
# deploys sibling-hold: made-up states; no network.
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

expect "ERROR holds" "$(lib sibling_verdict ERROR)" hold
expect "failed holds, any case" "$(lib sibling_verdict Failed)" hold
expect "READY goes" "$(lib sibling_verdict READY)" go
expect "BUILDING goes: not red yet" "$(lib sibling_verdict BUILDING)" go
expect "no state is unknown" "$(lib sibling_verdict '')" unknown
exit "$fails"
