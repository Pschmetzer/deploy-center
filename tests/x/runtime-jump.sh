#!/bin/bash
# deploys runtime-jump (lib/x-runtime-jump.sh). Made-up projects; deployments and billing rows are stand-ins.
. "$(dirname "$0")/lib.sh"
# Billing days run from 08:00 to 08:00 UTC. prj_shop deploys on the 11th at 12:00: the 10th against the 12th.
row() { printf '{"ChargePeriodStart":"2026-03-%sT08:00:00.000Z","ChargePeriodEnd":"2026-03-%sT08:00:00.000Z","ServiceName":"%s","ServiceCategory":"%s","ConsumedQuantity":%s,"BilledCost":%s,"Tags":{"ProjectId":"%s"}}\n' "$@"; }
{ row 10 11 "Function Invocations" Compute 1000 0.1 prj_shop
  row 11 12 "Function Invocations" Compute 90000 9 prj_shop
  row 12 13 "Function Invocations" Compute 5000 0.2 prj_shop
  row 12 13 "Build CPU Minutes" "Developer Tools" 100 50 prj_shop
  row 12 13 "Blob Data Transfer" Networking 9 9 prj_shop
  row 10 11 "Fast Data Transfer" Networking 10 1 prj_blog
  row 12 13 "Fast Data Transfer" Networking 11 1.1 prj_blog; } > "$tmp/charges"
ms() { jq -n --arg s "2026-03-${1}Z" '($s | fromdateiso8601) * 1000'; }
dep() { printf '{"projectId":"prj_%s","name":"%s","state":"READY","target":"%s","ready":%s,"meta":{"githubCommitSha":"abcdef1234"}}' "$1" "$1" "$2" "$(ms "$3")"; }
printf '{"deployments":[%s,%s,%s,%s],"pagination":{}}' "$(dep shop production 11T12:00:00)" "$(dep blog production 11T12:00:00)" \
  "$(dep shop preview 11T13:00:00)" "$(dep shop production 13T12:00:00)" > "$tmp/deployments.json"

run() {
  ( export DEPLOYS_LIB=1 DEPLOYS_TESTING=1 DEPLOYS_TEST_TODAY=2026-03-14; a=("$@")
    . ./deploys; set +e; json=0
    vercel_team() { echo team_x; }
    vercel_call() { cat "$tmp/deployments.json"; }
    cost_charges() { [ -z "${NOBILL:-}" ] || return 1; cat "$tmp/charges"; }
    x_runtime_jump_main ${a[@]+"${a[@]}"} )
}

out="$(run --json)"
expect "one jump" "$(jq -c '[.jumps[] | [.project, .sha, .jumps, .dayBefore, .dayAfter]]' <<<"$out")" '[["shop","abcdef1",["invocations"],"2026-03-10","2026-03-12"]]'
expect "build and blob rows are not runtime dollars" "$(jq -c '.jumps[0].after.usd' <<<"$out")" 0.2
expect "compared and too new" "$(jq -c '[.checked, .waiting]' <<<"$out")" '[2,1]'
expect "a higher factor" "$(run --factor 6 --json | jq '.jumps | length')" 0
t="$(run)"
has "text: the jump" "$t" "invocations 1000 → 5000"
has "text: the count" "$t" "1 of 2 compared deploy days jumped; 1 too new"
t="$(NOBILL=1 run 2>&1)"; expect "no billing data: exit 1" "$?" 1
has "and says so" "$t" "Could not read the Vercel billing data"
run --factor 1 >/dev/null 2>&1; expect "--factor 1: exit 2" "$?" 2
run --days 2 >/dev/null 2>&1; expect "--days 2: exit 2" "$?" 2
exit "$fails"
