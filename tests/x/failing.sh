#!/bin/bash
# deploys failing (lib/x-failing.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "${5:-x}"; }
j="$(
  ln $((now - 30*h)) vercel web live; ln $((now - 6*h)) vercel web failed "build error"
  ln $((now - 5*h)) render api failed; ln $((now - 4*h)) render api live
  ln $((now - 72*h)) vercel docs failed "old"; ln $((now - 2*h)) vercel docs rollback   # a rollback is no start
  ln $((now - 1*h)) cli web note "looking at it"
  ln $((now + 9*h)) render api failed "from the future"                                 # later than now: left out
)"
o="$(failing_from "$now" <<<"$j")"
expect "web and docs fail, newest first; api recovered" "$(jq -c '[.projects[].project]' <<<"$o")" '["vercel/web","vercel/docs"]'
expect "since and reason" "$(jq -c '.projects[0] | [.sinceHours, .detail, .name]' <<<"$o")" '[6,"build error","web"]'
txt="$(failing_print <<<"$o")"
has "text: count" "$txt" "2 project(s) fail now:"
has "text: days" "$txt" "vercel/docs  for 3 days  (old)"
has "text: nothing" "$(failing_from "$now" </dev/null | failing_print)" "Nothing fails"
cli failing >/dev/null 2>&1; expect "cli: an empty journal exits 0" "$?" "0"
cli failing --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
echo "$j" > "$DEPLOYS_JOURNAL"
cli failing >/dev/null 2>&1; expect "cli: a failing project exits 1" "$?" "1"
expect "cli: --json" "$(cli failing --json | jq -c '.failing')" "3"
has "more lists it" "$(cli more)" "failing"
exit "$fails"
