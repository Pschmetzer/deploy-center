#!/bin/bash
# deploys timeline --cost (lib/insights.sh): an estimated cost per deploy from build minutes or the month's Vercel spend.
. "$(dirname "$0")/lib.sh"
# 2027-01-10 12:00 UTC
now=1799582400
journal="$(cat <<'J'
{"at":"2027-01-10T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":""}
{"at":"2027-01-09T10:00:00Z","platform":"Vercel","name":"blog","result":"live","seconds":null,"detail":""}
{"at":"2027-01-09T09:00:00Z","platform":"Render","name":"api","result":"live","seconds":120,"detail":""}
{"at":"2027-01-08T09:00:00Z","platform":"Render","name":"api","result":"failed","seconds":60,"detail":"build"}
{"at":"2027-01-08T08:00:00Z","platform":"Vercel","name":"shop","result":"rollback","seconds":null,"detail":""}
{"at":"2027-01-02T08:00:00Z","platform":"Vercel","name":"shop","result":"other","seconds":null,"detail":"Started from the terminal"}
{"at":"2026-12-30T08:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":""}
J
)"
run() { (. lib/insights.sh; timeline_cost_from "$now" "$@" <<<"$journal"); }
r="$(run 14 "" 50 "" "" 6 "" 0.01)"
expect "this month's Vercel spend shared by its 3 deploys" "$(jq -c '[.entries[] | select(.name == "shop" and .kind == "deploy") | .costUsd]' <<<"$r")" '[2,2,null]'
expect "last month's deploy has no price" "$(jq -c '.entries[-1] | [.at[0:7], .costUsd]' <<<"$r")" '["2026-12",null]'
expect "Render: its minutes at your price" "$(jq -c '[.entries[] | select(.name == "api") | [.kind, .costUsd, .costFrom]]' <<<"$r")" '[["deploy",0.02,"minutes"],["failed",0.01,"minutes"]]'
expect "a rollback costs nothing here" "$(jq -c '.entries[] | select(.kind == "rollback") | .costUsd' <<<"$r")" "null"
expect "the sum and the share" "$(jq -c '[.costUsd, .costPriced, .costShareUsd]' <<<"$r")" '[6.03,5,2]'
expect "no seconds in the output" "$(jq -c '[.entries[] | has("seconds")] | any' <<<"$r")" "false"
r="$(run 14 "" 50 "" "" null "" "")"
expect "no spend and no price: nothing priced" "$(jq -c '[.costUsd, .costPriced]' <<<"$r")" '[0,0]'
r="$(run 14 "" 50 "" "" 6 0.5 "")"
expect "a Vercel price per minute without minutes: the share" "$(jq -r '.entries[0].costFrom' <<<"$r")" "share"
# the plain timeline is unchanged
expect "without --cost: no cost fields" "$( (. lib/insights.sh; timeline_from "$now" 14 "" 50 <<<"$journal") | jq -c '[.entries[0] | has("costUsd"), has("seconds")]')" '[false,false]'
# the command: no Vercel here, a price for Render
# yesterday, not today: the journal lines are at 08:00 to 10:00, which lie ahead of now when this runs earlier in the day (UTC)
yday="$(date -u -d "@$(( $(date +%s) - 86400 ))" +%Y-%m-%d 2>/dev/null || date -u -r "$(( $(date +%s) - 86400 ))" +%Y-%m-%d)"
printf '%s\n' "$journal" | sed "s/2027-01-0[89]/$yday/" > "$DEPLOYS_JOURNAL"
out="$(DEPLOYS_RENDER_USD_PER_MIN=0.5 cli timeline --days 3 --cost)"
has "text: the price of a build" "$out" "api (Render) ~\$1"
has "text: the footer" "$out" "Cost: about \$1.5"
cli timeline --cost --json | jq -e 'has("costUsd")' >/dev/null; expect "--json has the sum" "$?" "0"
exit "$fails"
