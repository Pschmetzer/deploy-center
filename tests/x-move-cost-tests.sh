#!/bin/bash
# deploys move-cost: made-up rates; no network.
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

r="$(lib move_from 400 100 0.01 0.1 20 0.005 0.2 0)"
expect "400 min and 100 GB: 34 now, 22 at the target" "$(jq -c '[.current, .target, .difference, .cheaper, .percent]' <<<"$r")" '[34,22,-12,true,-35]'
rc=0; r="$(lib x_move_cost_main --minutes 400 --gb 100 --current-min 0.01 --current-gb 0.1 --target-min 0.02 --target-gb 0.2 --json)" || rc=$?
expect "a dearer target exits 1" "$(jq -c '[.current, .target]' <<<"$r") $rc" '[14,28] 1'
rc=0; lib x_move_cost_main --minutes abc >/dev/null 2>&1 || rc=$?
expect "a bad number is a usage error" "$((rc != 0))" 1
exit "$fails"
