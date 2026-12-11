#!/bin/bash
# deploys buildtimes (lib/x-buildtimes.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","seconds":%s,"detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4" "$5"; }
j="$(
  i=1; for s in 10 20 30 40 50 60 70 80 90 100; do ln $((now - i*3600)) vercel web live "$s"; i=$((i+1)); done
  ln $((now - day)) vercel web failed 999          # a failure has no build time
  ln $((now - day)) vercel web live null           # nor a line without one
  ln $((now - day)) render api live 300; ln $((now - 2*day)) render api live 600.4
  ln $((now - 90*day)) render api live 9000        # out of the window
)"
o="$(buildtimes_from "$now" 30 <<<"$j")"
expect "api first: its p90 is the larger" "$(jq -c '[.projects[].project]' <<<"$o")" '["render/api","vercel/web"]'
expect "web: ten builds, p50 50, p90 90, longest 100" "$(jq -c '.projects[1] | [.builds, .p50, .p90, .max]' <<<"$o")" "[10,50,90,100]"
expect "api: two builds, the old one is out" "$(jq -c '.projects[0] | [.builds, .p50, .p90, .max]' <<<"$o")" "[2,300,600,600]"
expect "the project filter" "$(buildtimes_from "$now" 30 web <<<"$j" | jq -c '[.project, (.projects | length)]')" '["web",1]'
txt="$(buildtimes_print <<<"$o")"
has "text: minutes past two" "$txt" "10 min"
has "text: seconds" "$txt" "90 s"
has "text: empty" "$(buildtimes_from "$now" 30 </dev/null | buildtimes_print)" "No timed builds"
cli buildtimes --days 0 >/dev/null 2>&1; expect "cli: --days 0 refused" "$?" "1"
cli buildtimes --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --json on an empty journal" "$(cli buildtimes --json | jq -c .projects)" "[]"
has "more lists it" "$(cli more)" "buildtimes"
exit "$fails"
