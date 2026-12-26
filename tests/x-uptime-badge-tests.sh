#!/bin/bash
# deploys uptime-badge: made-up outages; no network.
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

o='{"project":"shop","outages":[{"seconds":60},{"seconds":60}]}'
expect "120 s in a week is 99.98 %" "$(lib badge_from "$o" 7 | jq -c '[.percent, .outages, .label]')" '[99.98,2,"99.98 %"]'
expect "no outage is 100 %" "$(lib badge_from '{"project":"shop","outages":[]}' 7 | jq -r .label)" '100 %'
expect "longer down than the window stays at 0 %" "$(lib badge_from '{"project":"shop","outages":[{"seconds":99999999}]}' 1 | jq -r .percent)" 0
j='{"at":"2026-01-01T00:00:00Z","platform":"vercel","name":"shop","result":"failed","detail":"x"}'
expect "a failure before the window with no deploy since counts for the whole window" "$(lib badge_outages 1767916800 7 shop <<<"$j" | jq -c '[.outages[].seconds]')" '[604800]'
expect "another project is not counted" "$(lib badge_outages 1767916800 7 other <<<"$j" | jq -c '.outages')" '[]'
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"; echo "$j" > "$DEPLOYS_JOURNAL"
# shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
run() { ( DEPLOYS_LIB=1 . ./deploys; json="$1"; shift; x_uptime_badge_main "$@" ); }
rc=0; r="$(run 1 shpo)" || rc=$?
expect "an unknown name is no data, not 100 %, and ends 1" "$rc $(jq -c '[.label, .percent]' <<<"$r")" '1 ["no data",null]'
rc=0; r="$(run 0 shpo)" || rc=$?
expect "text: says so" "$rc $(grep -c 'shpo: no data' <<<"$r")" "1 1"
rc=0; r="$(run 1 shop)" || rc=$?
expect "a known one still has its figure" "$rc $(jq -r .percent <<<"$r")" "0 0"
exit "$fails"
