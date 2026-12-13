#!/bin/bash
# deploys morning names who is on call today and the open claims (lib/morning.sh morning_people, IDEEN-23-cli-b #1).
. "$(dirname "$0")/lib.sh"
unset DEPLOYS_NOW
away_from_midnight 60
m() { cli morning --offline --no-notify --no-file "$@" 2>/dev/null; }
out="$(m)"
expect "nobody on call: no line" "$(printf '%s\n' "$out" | grep -c 'On call today')" "0"
expect "no claims: no line" "$(printf '%s\n' "$out" | grep -c 'Claimed')" "0"
expect "--json: null and []" "$(m --json | jq -c '[.onCall, .claims]')" '[null,[]]'
cli oncall set Alex --from 2020-01-01 >/dev/null 2>&1
has "on call today" "$(m)" "On call today: Alex"
today="$(date +%Y-%m-%d)"
cli oncall swap "$today" Sam >/dev/null 2>&1
has "a swap for today counts" "$(m)" "On call today: Sam"
cli claim shop "checking the migration" >/dev/null 2>&1
out="$(m)"
has "the claims" "$out" "Claimed: 1"
has "the claim and its note" "$out" "shop: checking the migration (until "
expect "--json: the claim" "$(m --json | jq -r '.onCall + " " + .claims[0].name + " " + (.claims[0].until | type)')" "Sam shop number"
exit "$fails"
