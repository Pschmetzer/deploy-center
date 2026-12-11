#!/bin/bash
# deploys pairs (lib/x-pairs.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"vercel","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "${3:-live}"; }
j="$(
  for d in 1 2 3 4; do t=$((now - d*day)); ln $t api; ln $((t + 120)) web; ln $((t + 400)) docs; done   # a chain of gaps under 10 min
  ln $((now - 5*day)) api; ln $((now - 6*day)) web                                                         # alone
  t=$((now - 7*day)); ln $t blog; ln $((t + 3000)) api                                                     # 50 minutes apart
  t=$((now - 8*day)); ln $t blog; ln $((t + 60)) blog failed                                               # a failure is no deploy
)"
o="$(pairs_from "$now" 90 600 3 <<<"$j")"
expect "three pairs, four times each" "$(jq -c '[.pairs[] | [.a, .b, .rounds]]' <<<"$o")" '[["api","docs",4],["docs","web",4],["api","web",4]]'
expect "docs never came alone: 100%; api and web: 4 of the 5 rounds of web" "$(jq -c '[.pairs[] | .together]' <<<"$o")" "[100,100,80]"
expect "an hour takes blog and api together once" "$(pairs_from "$now" 90 3600 1 <<<"$j" | jq -c '[.pairs[] | select(.a == "api" and .b == "blog") | .rounds]')" "[1]"
expect "--min 5 leaves none" "$(pairs_from "$now" 90 600 5 <<<"$j" | jq -c .pairs)" "[]"
txt="$(pairs_print <<<"$o")"
has "text: a pair" "$txt" "api + docs  4 times together (100% of the rounds of the rarer one)"
has "text: the group hint" "$txt" "deploys group add <name> api docs"
has "text: none" "$(pairs_from "$now" 90 600 3 </dev/null | pairs_print)" "none"
cli pairs --within 0m >/dev/null 2>&1; expect "cli: --within 0m refused" "$?" "1"
cli pairs --within 25h >/dev/null 2>&1; expect "cli: --within 25h refused" "$?" "1"
cli pairs --min 1 >/dev/null 2>&1; expect "cli: --min 1 refused" "$?" "1"
cli pairs --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --json, 1h" "$(cli pairs --within 1h --json | jq -c '[.withinSeconds, .pairs]')" "[3600,[]]"
has "more lists it" "$(cli more)" "pairs"
exit "$fails"
