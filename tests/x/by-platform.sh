#!/bin/bash
# deploys by-platform (lib/x-by-platform.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","seconds":%s,"detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4" "$5"; }
j="$(
  ln $((now - 1*h)) Vercel web live 60; ln $((now - 2*h)) Vercel web live 100; ln $((now - 3*h)) Vercel blog live 200
  ln $((now - 4*h)) Vercel web failed null
  ln $((now - 5*h)) Render api live 400; ln $((now - 6*h)) Render api failed null; ln $((now - 7*h)) Render api failed null
  ln $((now - 8*h)) cli web note null                         # lines of the CLI itself are no platform
  ln $((now - 9*h)) Netlify docs rollback null                # a rollback is neither a deploy nor a failure
)"
o="$(by_platform_from "$now" 30 <<<"$j")"
expect "Vercel first, the most deploys; cli and the rollback are out" "$(jq -c '[.platforms[].platform]' <<<"$o")" '["Vercel","Render"]'
expect "Vercel: 2 projects, 3 deploys, 1 failure, 25%, median 100 s" "$(jq -c '.platforms[0] | [.projects, .deploys, .failures, .failureRate, .medianSeconds]' <<<"$o")" "[2,3,1,25,100]"
expect "Render: 66.7% failed" "$(jq -c '.platforms[1] | [.failureRate, .medianSeconds]' <<<"$o")" "[66.7,400]"
txt="$(by_platform_print <<<"$o")"
has "text: minutes" "$txt" "6.7 min"
has "text: a row" "$txt" "66.7%"
has "text: empty" "$(by_platform_from "$now" 30 </dev/null | by_platform_print)" "Nothing in the journal"
cli by-platform --days x >/dev/null 2>&1; expect "cli: --days x refused" "$?" "1"
cli by-platform --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --json" "$(cli by-platform --json | jq -c .platforms)" "[]"
has "more lists it" "$(cli more)" "by-platform"
exit "$fails"
