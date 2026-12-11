#!/bin/bash
# deploys bursts (lib/x-bursts.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; day=86400; noon=$(( (now / day) * day + 12*3600 ))
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"vercel","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3"; }
j="$(
  for d in 1 2 3 4 5 6; do ln $((noon - d*day)) web live; ln $((noon - d*day + 60)) api live; done   # two a day
  for i in 1 2 3 4 5 6 7 8; do ln $((noon - 10*day + i*60)) "p$i" live; done                         # eight on one day
  ln $((noon - 10*day + 900)) p1 failed
  for i in 1 2 3 4 5 6; do ln $((noon - 20*day + i*60)) web live; done                               # six: 3x two
)"
o="$(bursts_from "$now" 90 3 5 <<<"$j")"
expect "usually two a day" "$(jq -c '[.usualPerDay, .activeDays]' <<<"$o")" "[2,8]"
expect "two storms, newest first" "$(jq -c '[.bursts[] | [.day, .deploys, .failures, .projectCount]]' <<<"$o")" '[["2026-09-11",8,1,8],["2026-09-01",6,0,1]]'
expect "--factor 4 keeps only the eight" "$(bursts_from "$now" 90 4 5 <<<"$j" | jq -c '[.bursts[].deploys]')" "[8]"
expect "--min 7 keeps only the eight" "$(bursts_from "$now" 90 3 7 <<<"$j" | jq -c '[.bursts[].deploys]')" "[8]"
txt="$(bursts_print <<<"$o")"
has "text: a storm" "$txt" "2026-09-11  8 deploys, 1 failures, 8 project(s): p1, p2"
has "text: usual" "$txt" "Usually 2 deploy(s)"
has "text: empty" "$(bursts_from "$now" 90 3 5 </dev/null | bursts_print)" "No deploys in the journal"
has "text: no storm" "$(bursts_from "$now" 7 3 5 <<<"$j" | bursts_print)" "No storm."
cli bursts --factor 1 >/dev/null 2>&1; expect "cli: --factor 1 refused" "$?" "1"
cli bursts --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --json" "$(cli bursts --json | jq -c .bursts)" "[]"
has "more lists it" "$(cli more)" "bursts"
exit "$fails"
