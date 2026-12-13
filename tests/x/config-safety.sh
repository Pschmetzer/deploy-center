#!/bin/bash
# A damaged settings file is never overwritten: oncall, owners, team-budget, snooze.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="wed 10:00 2026-12-09"
for f in oncall.json owners.json team-budgets.json; do echo '{broken' > "$DEPLOYS_CONFIG/$f"; done
cli oncall set sam >/dev/null 2>&1; expect "oncall set refuses" "$? $(cat "$DEPLOYS_CONFIG/oncall.json")" "1 {broken"
cli oncall swap 2026-12-24 sam >/dev/null 2>&1; expect "oncall swap refuses" "$(cat "$DEPLOYS_CONFIG/oncall.json")" "{broken"
cli owners set shop team-web >/dev/null 2>&1; expect "owners set refuses" "$? $(cat "$DEPLOYS_CONFIG/owners.json")" "1 {broken"
cli team-budget set team_1 20 >/dev/null 2>&1; expect "team-budget set refuses" "$? $(cat "$DEPLOYS_CONFIG/team-budgets.json")" "1 {broken"
rm "$DEPLOYS_CONFIG/oncall.json"
cli oncall set sam >/dev/null
cli oncall clear extra >/dev/null 2>&1; expect "oncall clear takes no argument" "$? $(jq -r '.oncall[0].name' "$DEPLOYS_CONFIG/oncall.json")" "2 sam"
cli oncall clear >/dev/null; expect "oncall clear keeps a copy" "$(jq -r '.oncall[0].name' "$DEPLOYS_CONFIG/oncall.json.bak")" sam
exit "$fails"
