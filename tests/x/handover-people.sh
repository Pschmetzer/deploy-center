#!/bin/bash
# deploys handover names who is on call now and next, and the open claims (lib/x-handover.sh handover_people, IDEEN-23-cli-b #2).
. "$(dirname "$0")/lib.sh"
unset DEPLOYS_NOW
away_from_midnight 60
h() { cli handover --no-budget "$@" 2>/dev/null; }
expect "no rota: no line" "$(h | grep -c 'On call')" "0"
expect "--json: null and []" "$(h --json | jq -c '[.onCall, .claims]')" '[null,[]]'
today="$(date +%Y-%m-%d)"
day() { date -v+"$1"d +%Y-%m-%d 2>/dev/null || date -d "+$1 day" +%Y-%m-%d; }
cli oncall set Alex --from 2020-01-01 >/dev/null 2>&1
has "on call now, nobody next" "$(h)" "On call: Alex"
expect "no next" "$(h --json | jq -c '.onCall')" '{"now":"Alex","next":null}'
cli oncall set Kim --from "$(day 5)" >/dev/null 2>&1
has "the next one" "$(h)" "On call: Alex; next: Kim from $(day 5)"
cli oncall swap "$(day 2)" Sam >/dev/null 2>&1
expect "a swap that comes first is next" "$(h --json | jq -r '.onCall.next | "\(.name) \(.from)"')" "Sam $(day 2)"
cli oncall swap "$today" Kim >/dev/null 2>&1
expect "a swap today counts for now" "$(h --json | jq -r '.onCall.now')" "Kim"
cli claim api "rolling back the config" >/dev/null 2>&1
out="$(h)"
has "the claims" "$out" "Claimed:"
has "the claim and its note" "$out" "api: rolling back the config (until "
expect "--json: the claim" "$(h --json | jq -r '.claims[0].name')" "api"
# a project still failing names its owner, and the stand-in when the owner is away today (IDEEN-44-5-12 #3)
printf '{"at":"%s","platform":"Vercel","name":"shop","result":"failed","detail":"boom"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DEPLOYS_JOURNAL"
expect "no owners: no owner field" "$(h --json | jq -c '[.open[] | select(.project == "Vercel/shop") | has("owner")]')" '[false]'
cli owners set 'shop' team-web >/dev/null
has "the owner of a failing project" "$(h)" "owner: team-web"
cli deputies set team-web sam --until 2099-01-01 >/dev/null
has "and whom to ask while the owner is away" "$(h)" "owner: team-web (away: ask sam)"
expect "--json: owner and deputy" "$(h --json | jq -c '[.open[] | select(.project == "Vercel/shop") | [.owner, .deputy]]')" '[["team-web","sam"]]'
exit "$fails"
