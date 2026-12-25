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
# the 29th to 31st stay where they are: counted from the typed date, cut to the month's end (today is pinned by a stand-in date)
mkdir -p "$tmp/clock"; real="$(command -v date)"
printf '#!/bin/bash\n[ "$1" = "+%%Y-%%m-%%d" ] && { echo "$TODAY"; exit 0; }\nexec %s "$@"\n' "$real" > "$tmp/clock/date"; chmod +x "$tmp/clock/date"
lib x_subs_main remove domain >/dev/null
lib x_subs_main add end31 1 month --renews 2026-01-31 >/dev/null
on() { TODAY="$1" PATH="$tmp/clock:$PATH" lib x_subs_main --json | jq -r '.subscriptions[] | select(.name == "'"$2"'") | .renews'; }
expect "May has a 31st" "$(on 2026-05-01 end31)" "2026-05-31"
expect "February is cut to its end" "$(on 2026-02-01 end31)" "2026-02-28"
expect "and March is back on the 31st" "$(on 2026-03-01 end31)" "2026-03-31"
expect "due today stays today" "$(on 2026-04-30 end31)" "2026-04-30"
lib x_subs_main add leap 1 year --renews 2024-02-29 >/dev/null
expect "29 February in a common year" "$(on 2026-01-01 leap)" "2026-02-28"
expect "29 February in the next leap year" "$(on 2027-03-01 leap)" "2028-02-29"
rc=0; lib x_subs_main add x ten month >/dev/null 2>&1 || rc=$?
expect "an amount is a number" "$rc" 2
exit "$fails"
