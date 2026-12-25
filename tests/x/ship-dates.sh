#!/bin/bash
# deploys ship-dates and the label ship:YYYY-MM-DD in `deploys prs`.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
away_from_midnight 30
T="$(date +%F)"; L="$(jq -rn 'now + 9 * 86400 | localtime | strftime("%Y-%m-%d")')"
out="$( export DEPLOYS_LIB=1; . ./deploys; set +e
  n() { jq -nc --argjson n "$1" --arg l "$2" '{number:$n, title:"PR \($n)", url:"u", isDraft:false, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", baseRefName:"main", headRefName:"b\($n)", headRefOid:"x", createdAt:"2026-01-01T00:00:00Z",
    labels:{nodes:($l | split(",") | map({name:.}))}, repository:{nameWithOwner:"acme/web", defaultBranchRef:{name:"main"}, mergeCommitAllowed:true}, commits:{nodes:[{commit:{statusCheckRollup:{state:"SUCCESS"}}}]}}'; }
  data="$( { n 1 ""; n 2 "ship:$L"; n 3 "bug,Ship:$T"; n 4 "ship:$T,ship:$L"; n 5 "ship:soon"; } | jq -sc '{search:{nodes:.}}')"
  rows="$(jq -nc --argjson d "$data" --argjson c "$(prs_conf)" '{data:$d, conf:$c}' | jq -c "$RISK_DEF$(prs_rows_jq)")"
  jq -c 'map([.pr, .state, .shipOn != null]) | sort' <<<"$rows"
  jq -r '.[] | select(.pr == 2) | .why' <<<"$rows"
  . lib/x-ship-dates.sh; prs_report() { jq -nc --argjson r "$rows" '{prs:$r}'; }
  json=0; x_ship_dates_main; echo "rc=$?"; prs_report() { echo '{"prs":[]}'; }; x_ship_dates_main; echo "none rc=$?" )"
expect "a day to come holds the merge, today or no real date does not" "$(head -n 1 <<<"$out")" '[[1,"ready",false],[2,"blocked",true],[3,"ready",true],[4,"blocked",true],[5,"ready",false]]'
has "the reason names the day" "$out" "goes out on $L (label ship:$L)"
has "due ones first" "$(sed -n 3p <<<"$out")" "$T  today  acme/web#3"
has "the others with their days" "$out" "$L  in 9 days  acme/web#2"
has "exit 1 when one is due" "$out" "
rc=1"
has "none: said, exit 0" "$out" "none rc=0"
[ "$fails" = 0 ]
