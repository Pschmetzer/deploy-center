#!/bin/bash
# deploys oncall (lib/x-oncall.sh): who is on call from which day; the digest names it.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="wed 10:00 2026-12-09"
has "nobody yet" "$(cli oncall)" "Nobody is on call"
has "set from today" "$(cli oncall set team-web)" "On call from 2026-12-09: team-web"
has "now" "$(cli oncall now)" "On call: team-web (since 2026-12-09)"
cli oncall set "team api" --from 2026-12-14 >/dev/null
expect "until: the day the next entry takes over" "$(cli oncall --json | jq -c '[.name, .until]')" '["team-web","2026-12-14"]'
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
# swap: one day with someone else (IDEEN-21-cli-b #3)
export DEPLOYS_NOW="mon 09:00 2026-12-14"
cli oncall set team-web --from 2026-12-01 >/dev/null
has "swap a day to come" "$(cli oncall swap 2026-12-16 sam)" "On call on 2026-12-16: sam (that day only"
expect "a swap lasts one day" "$(cli oncall at 2026-12-16 --json | jq -c '[.name, .until]')" '["sam","2026-12-17"]'
expect "the rota is kept" "$(jq -c '[(.oncall | length), .swaps]' "$DEPLOYS_CONFIG/oncall.json")" '[1,{"2026-12-16":"sam"}]'
expect "list: the swap as a day of its own" "$(cli oncall list --json | jq -c 'map([.from, .name, (.swap // false)])')" '[["2026-12-01","team-web",false],["2026-12-16","sam",true]]'
has "list text" "$(cli oncall list)" "2026-12-16  sam   (that day only)"
expect "before the day: the rota" "$(cli oncall --json | jq -r .name)" "team-web"
export DEPLOYS_NOW="wed 09:00 2026-12-16"
expect "on the day: the swap, and who it stands in for" "$(cli oncall --json | jq -c '[.name, .swap, .instead]')" '["sam",true,"team-web"]'
has "now text" "$(cli oncall)" "On call: sam (today only, instead of team-web)"
expect "the digest names the swap" "$(cli digest --no-savings --json | jq -r .onCall)" "sam"
cli oncall set team-api --from 2026-12-20 >/dev/null
expect "set keeps the swaps" "$(jq -c .swaps "$DEPLOYS_CONFIG/oncall.json")" '{"2026-12-16":"sam"}'
export DEPLOYS_NOW="thu 09:00 2026-12-17"
expect "the day after: the rota again" "$(cli oncall --json | jq -r .name)" "team-web"
cli oncall swap 2026-12-16 x >/dev/null 2>&1; expect "a day that is over: exit 1" "$?" "1"
cli oncall swap 2026-12-18 bob >/dev/null
expect "a past swap is dropped when a new one is written" "$(jq -c .swaps "$DEPLOYS_CONFIG/oncall.json")" '{"2026-12-18":"bob"}'
has "undo" "$(cli oncall swap 2026-12-18 --undo)" "back to the rota"
expect "no swaps: no key" "$(jq -c 'has("swaps")' "$DEPLOYS_CONFIG/oncall.json")" "false"
cli oncall swap 2026-12-18 --undo >/dev/null 2>&1; expect "undo twice: exit 1" "$?" "1"
cli oncall swap 2026-02-30 a >/dev/null 2>&1; expect "no such date: exit 2" "$?" "2"
cli oncall swap 2026-12-20 >/dev/null 2>&1; expect "no name: exit 2" "$?" "2"
cli oncall clear >/dev/null
has "listed in more" "$(cli more)" "oncall"
exit "$fails"
