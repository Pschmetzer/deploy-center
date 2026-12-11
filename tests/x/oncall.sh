#!/bin/bash
# deploys oncall (lib/x-oncall.sh): who is on call from which day; the digest names it.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="wed 10:00 2026-12-09"
has "nobody yet" "$(cli oncall)" "Nobody is on call"
has "set from today" "$(cli oncall set team-web)" "On call from 2026-12-09: team-web"
has "now" "$(cli oncall now)" "On call: team-web (since 2026-12-09)"
cli oncall set "team api" --from 2026-12-14 >/dev/null
expect "list: now and to come" "$(cli oncall list --json | jq -c 'map([.from, .name, .now])')" '[["2026-12-09","team-web",true],["2026-12-14","team api",false]]'
export DEPLOYS_NOW="mon 09:00 2026-12-14"
expect "the next entry takes over on its day" "$(cli oncall --json | jq -r .name)" "team api"
has "rota: one week each from this Monday" "$(cli oncall rota a,b,c --weeks 4)" "Rota of 4 week(s) from 2026-12-14"
expect "rota entries" "$(jq -c '[.oncall[] | select(.from >= "2026-12-14") | [.from, .name]]' "$DEPLOYS_CONFIG/oncall.json")" '[["2026-12-14","a"],["2026-12-21","b"],["2026-12-28","c"],["2027-01-04","a"]]'
expect "the rota replaces what came after its start, keeps what was before" "$(jq -c '[.oncall[] | select(.from < "2026-12-14") | .name]' "$DEPLOYS_CONFIG/oncall.json")" '["team-web"]'
export DEPLOYS_NOW="tue 09:00 2026-12-22"
expect "the second week" "$(cli oncall --json | jq -r .name)" "b"
# the digest names who is on call
has "digest" "$(cli digest --no-savings)" "On call: b"
expect "digest --json" "$(cli digest --no-savings --json | jq -r .onCall)" "b"
has "digest markdown" "$(cli digest --no-savings --format markdown)" "On call: **b**"
cli oncall set "" >/dev/null 2>&1; expect "no name: exit 2" "$?" "2"
cli oncall set x --from 2026-02-30 >/dev/null 2>&1; expect "no date: exit 2" "$?" "2"
cli oncall rota "a,,b" >/dev/null 2>&1; expect "an empty name in the rota: exit 2" "$?" "2"
has "clear" "$(cli oncall clear)" "Nobody is on call any more."
expect "digest without anyone on call" "$(cli digest --no-savings --json | jq -c .onCall)" "null"
has "listed in more" "$(cli more)" "oncall"
exit "$fails"
