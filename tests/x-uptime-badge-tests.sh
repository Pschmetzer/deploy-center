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
rc=0; o="$(lib x_uptime_badge_main nosuchproject 2>&1)" || rc=$?
expect "an unknown project is no data, not 100 %" "$rc $(grep -c 'no data' <<<"$o") $(grep -c '100' <<<"$o")" '1 1 0'
exit "$fails"
