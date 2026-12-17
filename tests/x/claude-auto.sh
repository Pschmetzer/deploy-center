#!/bin/bash
# deploys prs claude auto: which account is next.
. "$(dirname "$0")/lib.sh"
set +e
rank() { ( DEPLOYS_LIB=1; . ./deploys; CP_NOW=1000 cp_rank <<<"$1" | jq -r '[.[] | select(.ready) | .name] | join(",")' ); }
row() { jq -nc --arg n "$1" --arg e "$1@example.com" --argjson a "$2" --argjson u "$3" '{name:$n, email:$e, loggedIn:true, active:$a, usage:$u}'; }
l="$(jq -sc . <<<"$(row a true '{"week":1,"resetsAt":1500}') $(row b false '{"week":0.2,"resetsAt":9000}') $(row c false '{"week":0.9,"resetsAt":2000}') $(row d false '{"week":0.1,"resetsAt":1200,"blockedUntil":1100}')")"
expect "full and blocked are out, soonest reset first" "$(rank "$l")" c,b
( DEPLOYS_LIB=1; . ./deploys; cp_set auto true; cp_set active b )
expect "settings are kept side by side" "$(jq -c '[.active,.auto]' "$DEPLOYS_CONFIG/claude.json")" '["b",true]'
expect "plan: next is the soonest reset with room" "$( ( DEPLOYS_LIB=1; . ./deploys; CP_NOW=1000 cp_rank <<<"$l" | cp_plan | jq -r .next ) )" c
exit "$fails"
