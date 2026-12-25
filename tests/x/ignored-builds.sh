#!/bin/bash
# deploys ignored-builds (lib/x-ignored-builds.sh). Made-up projects; the deployment list is a stand-in, no network.
. "$(dirname "$0")/lib.sh"
msg='The Deployment has been canceled as a result of running the command defined in the \"Ignored Build Step\" setting.'
cat > "$tmp/page1.json" <<J
{"deployments":[
 {"name":"shop","state":"CANCELED","errorMessage":"$msg"},
 {"name":"shop","state":"CANCELED","errorMessage":"$msg"},
 {"name":"shop","state":"CANCELED","errorMessage":null},
 {"name":"shop","state":"READY","buildingAt":1000,"ready":91000},
 {"name":"blog","state":"CANCELED","errorMessage":"$msg"}],
 "pagination":{"next":500}}
J
cat > "$tmp/page2.json" <<J
{"deployments":[{"name":"shop","state":"ERROR"},{"name":"docs","state":"READY","buildingAt":1000,"ready":2000}],"pagination":{"next":null}}
J

run() {  # run <args...>: `deploys ignored-builds` with the stand-ins
  ( export DEPLOYS_LIB=1; a=("$@")
    . ./deploys; set +e; json=0
    vercel_call() { echo "$1" >> "$tmp/calls"; case "$1" in *until=500*) cat "$tmp/page2.json" ;; *) cat "$tmp/${PAGE:-page1}.json" ;; esac; }
    x_ignored_builds_main ${a[@]+"${a[@]}"} )
}

out="$(run --json)"
expect "both pages are read" "$(wc -l < "$tmp/calls" | tr -d ' ')" 2
expect "only the Ignored Build Step counts, projects without it are left out" "$(jq -c '[.projects[] | [.project, .ignored, .built, .savedMinutes]]' <<<"$out")" '[["shop",2,2,4],["blog",1,0,null]]'
expect "the total" "$(jq -c '[.total.ignored, .total.savedMinutes, .total.minutesComplete, .complete]' <<<"$out")" '[3,4,false,true]'
t="$(run)"
has "text: the sum" "$t" "3 skipped, about 4 build minutes saved"
echo '{"error":{"code":"forbidden"}}' > "$tmp/bad.json"
t="$(PAGE=bad run 2>&1)"; expect "an answer without a list: exit 1" "$?" 1
has "and says so" "$t" "Could not list the Vercel deployments"
run --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" 2
exit "$fails"
