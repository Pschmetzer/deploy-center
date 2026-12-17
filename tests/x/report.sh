#!/bin/bash
# deploys report (lib/x-report.sh): the week or the month from the journal, as text, JSON or CSV.
. "$(dirname "$0")/lib.sh"
h() { date -u -d "@$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ; }
J() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"%s","seconds":%s,"detail":"%s"}\n' "$(h "$1")" "$2" "$3" "$4" "${5:-}"; }
{ J 2 web live 120; J 5 web live 300; J 6 web failed 60; J 10 api live 90; J 12 api other 0 "Started from the terminal"
  J 30 api rollback 0; J 200 web live 600; J 200 web live 60; J 400 old live 6000; J 900 older live 10
  J 3 '=evil' live 30; echo 'not json'; } > "$DEPLOYS_JOURNAL"
j="$(cli report --no-savings --json)"
expect "week: deploys" "$(jq .deploys <<<"$j")" "5"
expect "week: failures and rate" "$(jq -c '[.failures, .failureRate]' <<<"$j")" "[1,16.7]"
expect "week: build minutes of live and failed builds" "$(jq .buildMinutes <<<"$j")" "10"
expect "week: the week before" "$(jq -c '[.previous.deploys, .previous.buildMinutes]' <<<"$j")" "[2,11]"
expect "slowest builds first" "$(jq -c '[.slowestBuilds[].seconds]' <<<"$j")" "[300,120,90,30]"
expect "projects by deploys" "$(jq -c '[.projects[].name]' <<<"$j")" '["web","api","=evil"]'
expect "period is week" "$(jq -r .period <<<"$j")" "week"
expect "no savings asked" "$(jq -c '[.savings, .savingsAsked]' <<<"$j")" "[null,false]"
m="$(cli report --month --no-savings --json)"
expect "month counts 30 days" "$(jq -c '[.period, .days, .deploys]' <<<"$m")" '["month",30,8]'
expect "month: the 30 days before" "$(jq .previous.deploys <<<"$m")" "1"
q="$(cli report --quarter --no-savings --json)"
expect "quarter counts 90 days" "$(jq -c '[.period, .days, .deploys]' <<<"$q")" '["quarter",90,9]'
has "quarter: text heading" "$(cli report --quarter --no-savings)" "Report of the last quarter"
t="$(cli report --no-savings)"
has "text: heading" "$t" "Report of the last week"
has "text: deploys against before" "$t" "Deploys: 5 (+3 against the 7 days before)"
has "text: slowest build" "$t" "5m 0s  web (Vercel)"
c="$(cli report --csv)"
expect "csv header" "$(head -n 1 <<<"$c")" "project,platform,deploys,failures,build_minutes"
has "csv row" "$c" '"web","Vercel",2,1,8'
has "csv defuses a formula" "$c" "\"'=evil\""
expect "empty journal" "$(DEPLOYS_JOURNAL="$tmp/none" cli report --no-savings | tail -n 1)" "  Nothing in the journal for this time."
cli report --year >/dev/null 2>&1; expect "bad option exits 2" "$?" "2"
has "listed in more" "$(cli more)" "report"
exit "$fails"
