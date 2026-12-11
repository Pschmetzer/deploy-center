#!/bin/bash
# deploys overdue (lib/x-overdue.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "${5:-x}"; }
j="$(
  for i in 10 11 12 13 14; do ln $((now - i*day)) vercel web live; done        # daily, then 10 days quiet: overdue
  for i in 1 2 3 4 5; do ln $((now - i*day)) render api live; done             # daily up to yesterday: ok
  ln $((now - 2*day)) render api failed                                         # a failure is no deploy
  ln $((now - 3*day)) vercel blog live; ln $((now - 40*day)) vercel blog live   # two deploys: too few
  ln $((now - 20*day)) cli shop other "Started deploy"; ln $((now - 21*day)) cli shop other "Started deploy"
  ln $((now - 22*day)) cli shop other "Started deploy"; ln $((now - 23*day)) cli shop other "Started deploy"
)"
o="$(overdue_from "$now" 180 3 4 <<<"$j")"
expect "web and shop are overdue, the most first" "$(jq -c '[.projects[] | select(.overdue) | .project]' <<<"$o")" '["cli/shop","vercel/web"]'
expect "web: usually a day, ten days since" "$(jq -c '.projects[] | select(.project == "vercel/web") | [.usualHours, .sinceHours, .ratio]' <<<"$o")" "[24,240,10]"
expect "api is on pace and the failure does not count" "$(jq -c '.projects[] | select(.project == "render/api") | [.overdue, .deploys]' <<<"$o")" "[false,5]"
expect "blog has too few deploys" "$(jq -c '.projects[] | select(.project == "vercel/blog") | .overdue' <<<"$o")" "false"
expect "the count" "$(jq .overdue <<<"$o")" "2"
expect "a bigger factor lets web pass" "$(overdue_from "$now" 180 11 4 web <<<"$j" | jq -c '[.overdue, (.projects | length)]')" "[0,1]"
txt="$(overdue_print <<<"$o")"
has "text: overdue" "$txt" "OVERDUE vercel/web: 10 days since the last deploy, usually every 24 h"
has "text: too few" "$txt" "vercel/blog: too few deploys to know its pace (2)"
has "text: the footer" "$txt" "2 project(s) overdue"
has "text: empty" "$(overdue_from "$now" 180 3 4 </dev/null | overdue_print)" "No deploys in the journal"
cli overdue >/dev/null 2>&1; expect "cli: an empty journal exits 0" "$?" "0"
cli overdue --factor 1 >/dev/null 2>&1; expect "cli: --factor 1 refused" "$?" "1"
cli overdue --min 2 >/dev/null 2>&1; expect "cli: --min 2 refused" "$?" "1"
cli overdue --days 99999999999 >/dev/null 2>&1; expect "cli: a huge --days refused" "$?" "1"
cli overdue --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --json" "$(cli overdue --json | jq -c '[.factor, .min, .overdue]')" "[3,4,0]"
echo "$j" > "$DEPLOYS_JOURNAL"
cli overdue --days 3650 >/dev/null 2>&1; expect "cli: an overdue project exits 1" "$?" "1"
has "more lists it" "$(cli more)" "overdue"
exit "$fails"
