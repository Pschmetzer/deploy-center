#!/bin/bash
# deploys team-budget (lib/x-team-budget.sh): a monthly limit per Vercel team, projected like forecast.
. "$(dirname "$0")/lib.sh"
has "nothing set" "$(cli team-budget)" "No team budget"
has "set" "$(cli team-budget set team_ab1 20 --name "Shop team")" "\$20 a month for Shop team"
cli team-budget set team_cd2 5.5 >/dev/null
expect "stored" "$(jq -c '.teams' "$DEPLOYS_CONFIG/team-budgets.json")" '{"team_ab1":{"monthlyUsd":20,"name":"Shop team"},"team_cd2":{"monthlyUsd":5.5}}'
cli team-budget set "team ab" 20 >/dev/null 2>&1; expect "a team id with a space: exit 2" "$?" "2"
cli team-budget set team_ab1 0 >/dev/null 2>&1; expect "a limit of 0: exit 2" "$?" "2"
cli team-budget set team_ab1 lots >/dev/null 2>&1; expect "no number: exit 2" "$?" "2"
# the projection, without Vercel: 2027-01-10 (day 10 of 31, so 9 complete days of spend)
r="$(. lib/x-team-budget.sh; printf '%s' '[{"team":"a","monthlyUsd":20,"spentUsd":4.5},{"team":"b","monthlyUsd":20,"spentUsd":5.4},{"team":"c","monthlyUsd":20,"spentUsd":6.3},{"team":"d","monthlyUsd":20,"spentUsd":null,"why":"x"}]' | tbudget_rows 1799582400 80)"
expect "under: no warning" "$(jq -c '.[0] | [.projectedUsd, .percent, .warning]' <<<"$r")" '[15.5,78,null]'
expect "near" "$(jq -c '.[1] | [.projectedUsd, .warning]' <<<"$r")" '[18.6,"near"]'
expect "over" "$(jq -c '.[2] | [.projectedUsd, .warning]' <<<"$r")" '[21.7,"over"]'
expect "unknown spend: no warning" "$(jq -c '.[3] | [.projectedUsd, .warning]' <<<"$r")" '[null,null]'
# the status with a stand-in for the spend of each team
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
cat >> "$inst/lib/x-team-budget.sh" <<'S'
tbudget_spent() { case "$1" in team_ab1) echo '{"spentUsd":1000}' ;; *) echo '{"spentUsd":null,"why":"Vercel billing could not be read"}' ;; esac; }
S
out="$(bash "$inst/deploys" team-budget 2>&1)"; rc=$?
has "a team over its limit is named" "$out" "Shop team (team_ab1)"
has "and marked" "$out" "OVER"
has "an unknown spend is said so" "$out" "spend unknown"
expect "over: exit 1" "$rc" "1"
expect "json" "$(bash "$inst/deploys" team-budget --json | jq -c '[.teams[] | .warning]')" '["over",null]'
has "off" "$(cli team-budget off team_ab1)" "No team budget for team_ab1"
cli team-budget off team_ab1 >/dev/null 2>&1; expect "off twice: exit 1" "$?" "1"
has "listed in more" "$(cli more)" "team-budget"
exit "$fails"
