#!/bin/bash
# deploys slo --by-month (lib/x-slo.sh): made-up journal over three months, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000   # 2026-09-21
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
iso() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$1" +%s; }
ln() { printf '{"at":"%s","platform":"vercel","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3"; }
jul=$(iso 2026-07-15T10:00:00Z); aug=$(iso 2026-08-15T10:00:00Z); sep=$(iso 2026-09-10T10:00:00Z)
j="$(
  for i in 1 2 3 4; do ln $((jul + i*60)) web live; done
  for i in 1 2 3; do ln $((aug + i*60)) web live; done; ln $((aug + 900)) web failed
  ln $((sep + 60)) web live; ln $((sep + 120)) web failed
  for i in 1 2; do ln $((sep + i*60)) api live; done
  ln $(iso 2025-09-10T10:00:00Z) web failed                    # a year ago: not in the months
)"
o="$(slo_months_from "$now" 3 90 <<<"$j")"
expect "three months, the running one last" "$(jq -c .months <<<"$o")" '["2026-07","2026-08","2026-09"]'
expect "web per month" "$(jq -c '.rows[] | select(.project == "vercel/web") | [.cells[] | .successPercent]' <<<"$o")" "[100,75,50]"
expect "api only in September" "$(jq -c '.rows[] | select(.project == "vercel/api") | [.cells[] | .met]' <<<"$o")" "[null,null,true]"
expect "web is below in the running month" "$(jq .belowNow <<<"$o")" "1"
expect "the project filter" "$(slo_months_from "$now" 3 90 api <<<"$j" | jq -c '[(.rows | length), .belowNow]')" "[1,0]"
expect "over a new year" "$(slo_months_from "$(iso 2027-01-05T00:00:00Z)" 3 null </dev/null | jq -c .months)" '["2026-11","2026-12","2027-01"]'
txt="$(slo_months_print <<<"$o")"
has "text: a cell below" "$txt" "75% *"
has "text: no data" "$txt" "-"
has "text: the footer" "$txt" "1 below the goal this month."
has "text: nothing" "$(slo_months_from "$now" 3 90 </dev/null | slo_months_print)" "nothing in the journal"
cli slo --months 0 >/dev/null 2>&1; expect "cli: --months 0 refused" "$?" "1"
cli slo --months 25 >/dev/null 2>&1; expect "cli: --months 25 refused" "$?" "1"
expect "cli: --by-month is six months" "$(cli slo --by-month --json | jq '.months | length')" "6"
expect "cli: --months 2" "$(cli slo --months 2 --json | jq '.months | length')" "2"
exit "$fails"
