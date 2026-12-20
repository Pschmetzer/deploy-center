#!/bin/bash
# deploys quota-pace (lib/x-quota-pace.sh): arithmetic only, the date from DEPLOYS_NOW. No network.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_TESTING=1 DEPLOYS_NOW="mon 03:59 2026-12-10" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; json="$1"; shift; x_quota_pace_main "$@"' _ "$@"; }
j="$(run 1 bw=30/100 calls=50/100 img=100/100 fine=10/1000)"; rc=$?
expect "day and days in month" "$(jq -c '[.day, .daysInMonth]' <<<"$j")" "[10,31]"
expect "projection ok" "$(jq -c '.quotas[] | select(.name == "fine") | [.percent, .projected, .status]' <<<"$j")" '[1,31,"ok"]'
expect "projected over the limit warns" "$(jq -c '.quotas[] | select(.name == "bw") | [.percent, .projected, .projectedPercent, .status]' <<<"$j")" '[30,93,93,"ok"]'
expect "half used on day 10 warns" "$(jq -r '.quotas[] | select(.name == "calls") | .status' <<<"$j")" "warn"
expect "used up is over" "$(jq -r '.quotas[] | select(.name == "img") | .status' <<<"$j")" "over"
expect "exit 1" "$rc" "1"
expect "--exit-zero" "$(run 1 img=100/100 --exit-zero >/dev/null; echo $?)" "0"
expect "--warn 20 flags 30 %" "$(run 1 bw=30/100 --warn 20 | jq -r '.quotas[0].status')" "warn"
run 0 bw=30/100 >/dev/null; expect "ok: exit 0" "$?" "0"
has "text" "$(run 0 calls=50/100 --exit-zero)" "WARN  calls  50/100 (50 %), month end about 155 (155 %)"
run 1 bw=1/0 >/dev/null 2>&1; expect "limit 0" "$?" "1"
run 1 bw=x/5 >/dev/null 2>&1; expect "not a number" "$?" "1"
run 1 >/dev/null 2>&1; expect "nothing given" "$?" "2"
exit "$fails"
