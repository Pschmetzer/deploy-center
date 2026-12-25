#!/bin/bash
# deploys build-machines (lib/x-build-machines.sh): the build machine of each Vercel project. Made-up projects; the
# project list is a stand-in, no network.
. "$(dirname "$0")/lib.sh"
jq -n '[
  {name:"blog", resourceConfig:{buildMachineType:"standard", buildMachineSelection:"fixed", elasticConcurrencyEnabled:false}},
  {name:"old"},
  {name:"shop", resourceConfig:{buildMachineType:"turbo", buildMachineSelection:"fixed", elasticConcurrencyEnabled:true}},
  {name:"web", resourceConfig:{buildMachineType:"enhanced", buildMachineSelection:"elastic"}}]' > "$tmp/projects.json"

run() {  # run <args...>: `deploys build-machines` with the stand-ins
  ( export DEPLOYS_LIB=1; a=("$@")   # sourcing takes --json out of "$@"
    . ./deploys; set +e; json=0
    vercel_projects() { cat "$tmp/projects.json"; }
    vercel_slug() { echo acme; }
    x_build_machines_main ${a[@]+"${a[@]}"} )
}

out="$(run --json)"
expect "the marked ones first" "$(jq -r 'map(.project) | join(" ")' <<<"$out")" "shop web blog old"
expect "what costs" "$(jq -c '[.[] | .costly]' <<<"$out")" '[["turbo machine","on-demand concurrent builds"],["elastic machine"],[],[]]'
expect "a field Vercel does not send is null" "$(jq -c '.[3] | [.machine, .selection, .onDemand]' <<<"$out")" '[null,null,false]'
expect "the settings page" "$(jq -r '.[0].url' <<<"$out")" "https://vercel.com/acme/shop/settings/build-and-deployment"
t="$(run)"
has "text: a marked project with its page" "$t" "shop  turbo  COSTLY: turbo machine, on-demand concurrent builds  https://vercel.com/acme/shop/settings"
has "text: an unmarked one" "$t" "old  default"
has "text: the count" "$t" "2 of 4 with a costly setting."
run --nope >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" 2

# --compare: made-up builds; the list and the details are stand-ins.
printf '{"deployments":[%s,%s,%s,%s],"pagination":{}}' \
  '{"name":"shop","uid":"dpl_a","state":"READY","buildingAt":1000,"ready":601000}' \
  '{"name":"blog","uid":"dpl_b","state":"READY","buildingAt":1000,"ready":31000}' \
  '{"name":"old","uid":"dpl_c","state":"READY","buildingAt":1000,"ready":31000}' \
  '{"name":"shop","uid":"dpl_d","state":"CANCELED"}' > "$tmp/deployments.json"
cmp() {
  ( export DEPLOYS_LIB=1; a=("$@")
    . ./deploys; set +e; json=0
    vercel_call() { case "$1" in /v6/*) cat "$tmp/deployments.json" ;; */dpl_a) echo '{"resourceConfig":{"buildMachine":{"cores":4}}}' ;;
      */dpl_b) echo '{"resourceConfig":{"buildMachine":{"cores":30}}}' ;; *) echo '{}' ;; esac; }
    x_build_machines_main ${a[@]+"${a[@]}"} )
}
out="$(cmp --compare --json)"
expect "the dearest first, with its machine" "$(jq -c '[.projects[] | [.project, .machine, .billedMinutes, .usd]]' <<<"$out")" '[["shop","standard",10,0.14],["blog","turbo",1,0.105]]'
expect "how short a build must be elsewhere" "$(jq -c '.projects[0].others | map([.machine, .usdSameDuration, .cheaperUpToPercent])' <<<"$out")" '[["basic",0.07,190],["enhanced",0.28,40],["turbo",1.05,10]]'
expect "a machine that could not be read" "$(jq -c '.unknown' <<<"$out")" '["old"]'
t="$(cmp --compare)"
has "text: the comparison" "$t" "enhanced: \$0.28 at the same duration; cheaper if builds take at most 40 % of the time"
cmp --days 5 >/dev/null 2>&1; expect "--days without --compare: exit 2" "$?" 2
cmp --compare --days x >/dev/null 2>&1; expect "a bad --days: exit 2" "$?" 2
exit "$fails"
