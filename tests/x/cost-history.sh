#!/bin/bash
# deploys cost-history (lib/x-cost-history.sh): charges per month over years from stand-in month answers. No account.
. "$(dirname "$0")/lib.sh"
set +e
export TZ=UTC
# hist <args>: the command with a stand-in for the billing read; $ASKED lists the months it was asked for.
hist() {
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    is_enabled() { return 0; }; vercel_team() { echo "${TEAM:-team_demo}"; }
    costc_month_costs() { echo "$1" >> "$ASKED"; case "$1" in $FAIL) return 1 ;; 2024-*) echo "{\"projects\":[],\"unassigned\":0}"; return 0 ;; esac
      printf "{\"currency\":\"USD\",\"projects\":[{\"name\":\"web\",\"build\":%s,\"total\":%s},{\"name\":\"?\",\"build\":1,\"total\":1}],\"unassigned\":5}" "$((10#${1:5}))" "$((10#${1:5} * 10 + (${1:0:4} - 2025) * 100))"; }
    x_cost_history_main "$@"' _ "$@"
}
export ASKED="$tmp/asked" FAIL=none
# 2 January 2027: December 2026 is over, but not yet three days.
export DEPLOYS_NOW=1798848000
r="$(hist --months 24 --json)"
expect "months: the newest first, back over the year" "$(jq -c '[.months[0].month, .months[-1].month, (.months | length)]' <<<"$r")" '["2026-12","2025-01",24]'
expect "a month: projects and what has no project, builds of all" "$(jq -c '.months[1] | [.month, .total, .build]' <<<"$r")" '["2026-11",215,12]'
expect "beside the year before" "$(jq -c '.months[1] | [.yearBefore, .changePercent]' <<<"$r")" '[115,87]'
expect "no year before in what was read" "$(jq -c '.months[-1] | [.yearBefore, .changePercent]' <<<"$r")" '[null,null]'
expect "a year: its months and the same ones before" "$(jq -c '.years[0] | [.year, .months, .total, .sameMonthsBefore]' <<<"$r")" '["2026",12,2040,840]'
expect "a year without all of the months before: no comparison" "$(jq -c '.years[1] | [.year, .months, .sameMonthsBefore]' <<<"$r")" '["2025",12,null]'
f="$DEPLOYS_CONFIG/cost-months.json"
expect "kept: every month but the one still moving" "$(jq -c '.teams.team_demo | [length, has("2026-12"), has("2026-11")]' "$f")" '[23,false,true]'
: > "$ASKED"; FAIL='*' hist --months 24 >/dev/null
expect "kept months are not read again" "$(cat "$ASKED")" "2026-12"
out="$(FAIL='*' hist --months 24)"
has "a month that cannot be read is named" "$out" "Not read, and in no sum: 2026-12"
has "printed: the year" "$out" "2026: 1815 USD in 11 months, the same months a year before 715 (+153.8 %)"
: > "$ASKED"; TEAM=team_other FAIL='2026-1[01]' hist --months 5 >/dev/null 2>&1
expect "another team reads for itself and stops at the first failure" "$(tr '\n' ' ' < "$ASKED")" "2026-12 2026-11 "
expect "and keeps nothing of the first team's" "$(jq -c '.teams | [has("team_other"), (.team_demo | length)]' "$f")" '[false,23]'
: > "$ASKED"; r="$(TEAM=team_new hist --months 26 --json)"
expect "nothing charged is missing, not 0, and not kept" "$(jq -c '[(.missing | length), .missing[0]]' <<<"$r")|$(jq -r '.teams.team_new | has("2024-12")' "$f")" '[2,"2024-12"]|false'
expect "csv" "$(hist --months 2 --csv | sed -n '1p;3p' | tr '\n' '|')" 'month,total,build,currency,year_before,change_percent|2026-11,215,12,USD,115,87|'
TEAM=team_none FAIL='*' hist --months 2 >/dev/null 2>&1; expect "nothing at all: exit 1" "$?" 1
echo '{broken' > "$f"; hist >/dev/null 2>&1; expect "a damaged file is not written over" "$?:$(cat "$f")" "1:{broken"
hist --months 61 >/dev/null 2>&1; expect "--months 61: exit 2" "$?" 2
cli cost-history >/dev/null 2>&1; expect "without Vercel: exit 1" "$?" 1
[ "$fails" = 0 ]
