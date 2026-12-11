#!/bin/bash
# deploys trend (lib/x-trend.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000
day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
j="$(
  printf '{"at":"%s","platform":"vercel","name":"web","result":"live","detail":"x"}\n' "$(at $((now - 100)))" "$(at $((now - 200)))" "$(at $((now - 3*day)))"
  printf '{"at":"%s","platform":"vercel","name":"web","result":"failed","detail":"x"}\n' "$(at $((now - 3*day - 50)))"
  printf '{"at":"%s","platform":"render","name":"api","result":"failed","detail":"only failed"}\n' "$(at $((now - day)))"
  printf '{"at":"%s","platform":"render","name":"api","result":"live","detail":"old"}\n' "$(at $((now - 400*day)))"
)"
t="$(trend_from "$now" 5 "" <<<"$j")"
expect "busiest project first" "$(jq -r '[.rows[].name] | join(",")' <<<"$t")" "web,api"
expect "five days, today last" "$(jq -c '.rows[0].perDay' <<<"$t")" "[0,1,0,0,2]"
expect "the failure day is marked" "$(jq -c '.rows[0].failDays' <<<"$t")" "[0,1,0,0,0]"
expect "a project with only failures has no deploys" "$(jq -c '.rows[1] | [.deploys, .failures, .failDays]' <<<"$t")" "[0,1,[0,0,0,1,0]]"
expect "the project filter" "$(trend_from "$now" 5 api <<<"$j" | jq '.rows | length')" "1"
out="$(trend_print <<<"$t")"
has "text: sparkline" "$out" "web  ·▄··█  3 deploys, 1 failed"
expect "text: the failure line sits under its day" "$(sed -n 3p <<<"$out")" "               !   "
has "text: only failures, all dots" "$out" "api  ·····  0 deploys, 1 failed"
has "text: an empty window says so" "$(trend_from "$now" 5 "" </dev/null | trend_print)" "nothing in the journal"
expect "cli: --json" "$(cli trend --json | jq -c '.rows')" "[]"
cli trend --days x >/dev/null 2>&1; expect "cli: --days x refused" "$?" "1"
cli trend --days 367 >/dev/null 2>&1; expect "cli: --days 367 refused" "$?" "1"
cli trend a b >/dev/null 2>&1; expect "cli: two projects, usage" "$?" "2"
cli trend --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
has "more lists it" "$(cli more)" "trend"
exit "$fails"
