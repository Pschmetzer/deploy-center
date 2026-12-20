#!/bin/bash
# deploys slo (lib/x-slo.sh): made-up journal, fixed clock through the functions; the goal file in a temp config.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000
day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4"; }
j="$( for i in $(seq 1 16); do ln $((now - i*day)) vercel web live; done
      ln $((now - 2*day)) vercel web failed; ln $((now - 3*day)) vercel web failed
      for i in 1 2 3 4; do ln $((now - i*day)) render api live; done
      ln $((now - 2*day)) render api rollback )"
s="$(slo_from "$now" 90 95 <<<"$j")"
expect "16 starts, 2 failures is 88.9 percent, below 95; api met it" "$(jq -c '[.rows[0].project, .rows[0].successPercent, .rows[0].met, .rows[1].met, .below]' <<<"$s")" '["vercel/web",88.9,false,true,1]'
expect "no goal means no verdict" "$(slo_from "$now" 90 null <<<"$j" | jq -c '[.rows[0].met,.below]')" "[null,0]"
expect "the goal is compared unrounded (88.89 is below 88.9)" "$(slo_from "$now" 90 88.9 <<<"$j" | jq -c '.rows[0].met')" "false"
expect "the project filter" "$(slo_from "$now" 90 95 api <<<"$j" | jq -c '[(.rows | length), .below]')" "[1,0]"
has "text" "$(slo_print <<<"$s")" "BELOW vercel/web  88.9%"
has "text: nothing" "$(slo_from "$now" 90 95 </dev/null | slo_print)" "nothing in the journal"
expect "a percent: 99.5" "$(slo_percent 99.5)" "99.5"
slo_percent 0 >/dev/null; expect "a percent: 0 is none" "$?" "1"
slo_percent 100.5 >/dev/null; expect "a percent: over 100 is none" "$?" "1"
slo_percent 9x >/dev/null; expect "a percent: text is none" "$?" "1"
cli slo set 0 >/dev/null 2>&1; expect "cli: slo set 0, usage" "$?" "2"
cli slo set 101 >/dev/null 2>&1; expect "cli: slo set 101, usage" "$?" "2"
cli slo set >/dev/null 2>&1; expect "cli: slo set without a number, usage" "$?" "2"
has "cli: slo set" "$(cli slo set 90)" "Goal set: 90%"
expect "cli: the goal is written" "$(jq -c . "$DEPLOYS_CONFIG/slo.json")" '{"percent":90}'
echo "$j" > "$DEPLOYS_JOURNAL"
cli slo --days 3650 >/dev/null 2>&1; expect "cli: below the goal exits 1" "$?" "1"
cli slo --days 3650 --project api >/dev/null 2>&1; expect "cli: one project that met it exits 0" "$?" "0"
cli slo --days 3650 --goal 80 >/dev/null 2>&1; expect "cli: --goal overrides the file" "$?" "0"
expect "cli: --goal is not written" "$(jq -r .percent "$DEPLOYS_CONFIG/slo.json")" "90"
cli slo --goal 0 >/dev/null 2>&1; expect "cli: --goal 0 refused" "$?" "2"
cli slo set 80 >/dev/null; cli slo --days 3650 >/dev/null 2>&1; expect "cli: met goal exits 0" "$?" "0"
DEPLOYS_READONLY=1 cli slo set 50 >/dev/null 2>&1; expect "cli: observer mode refuses set" "$?" "1"
expect "cli: and the goal stays" "$(jq -r .percent "$DEPLOYS_CONFIG/slo.json")" "80"
printf '{"percent":"x"}' > "$DEPLOYS_CONFIG/slo.json"
has "cli: a broken goal is named" "$(cli slo --days 3650 2>&1)" "holds no goal"
cli slo off >/dev/null; [ ! -f "$DEPLOYS_CONFIG/slo.json" ] && ok "cli: slo off removes it" || fail "cli: slo off" "file remains"
has "cli: no goal" "$(cli slo --days 3650)" "no goal set"
cli slo --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
has "more lists it" "$(cli more)" "slo"
cli slo --days 3650 --goal 100 --exit-zero >/dev/null; expect "cli: --exit-zero" "$?" "0"
exit "$fails"
