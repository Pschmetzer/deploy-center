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
exit "$fails"
