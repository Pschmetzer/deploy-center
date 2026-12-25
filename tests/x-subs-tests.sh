#!/bin/bash
# deploys subs: made-up services in a temporary config folder.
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

lib x_subs_main add mail 10 month >/dev/null
lib x_subs_main add domain 24 year --renews 2020-03-15 >/dev/null
r="$(lib x_subs_main --json)"
expect "sum per month, the dated one first" "$(jq -c '[.perMonth, [.subscriptions[].name]]' <<<"$r")" '[12,["domain","mail"]]'
expect "an old date rolls forward" "$(jq '.subscriptions[0] | .inDays >= 0 and .inDays <= 366 and (.renews | endswith("-03-15"))' <<<"$r")" 'true'
lib x_subs_main remove mail >/dev/null
expect "removed" "$(lib x_subs_main --json | jq '.subscriptions | length')" 1
rc=0; lib x_subs_main add x ten month >/dev/null 2>&1 || rc=$?
expect "an amount is a number" "$rc" 2
# the 31st stays the 31st: every month is counted from the saved date, and short months take their last day
lib x_subs_main add end 1 month --renews 2020-01-31 >/dev/null
last="$(date -u +%Y-%m-%d)"; r="$(lib x_subs_main --json | jq -r '.subscriptions[] | select(.name == "end") | .renews')"
expect "a month-end date stays at the month end" "$(jq -rn --arg d "$r" '($d | split("-") | map(tonumber)) as [$y,$m,$day] | ([$y,$m,0,0,0,0,0,0] | mktime | gmtime | .[2]) == $day')" 'true'
exit "$fails"
