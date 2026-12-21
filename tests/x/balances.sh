#!/bin/bash
# deploys balances (lib/x-balances.sh): accounts, scan by variable names, refusals from the logs, states and the warning.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_BALANCES_FIXTURE="$tmp/fx" DEPLOYS_NOW=1800000000 DEPLOYS_NOTIFY=0   # 2027-01-15
mkdir -p "$DEPLOYS_BALANCES_FIXTURE"
echo '[{"name":"shop","platform":"vercel"},{"name":"blog","platform":"vercel"},{"name":"api","platform":"render"}]' > "$DEPLOYS_CONFIG/names.json"
echo '[{"key":"ANTHROPIC_API_KEY","targets":["production"]},{"key":"OPENAI_API_KEY","targets":["preview"]}]' > "$DEPLOYS_BALANCES_FIXTURE/shop.env"
echo '[{"key":"ANTHROPIC_API_KEY","targets":["production"]}]' > "$DEPLOYS_BALANCES_FIXTURE/blog.env"
: > "$DEPLOYS_BALANCES_FIXTURE/shop.log"; : > "$DEPLOYS_BALANCES_FIXTURE/blog.log"
st() { cli balances list --json | jq -r --arg i "$1" '.[]|select(.id==$i)|.state'; }
has "nothing yet" "$(cli balances)" "deploys balances scan"
cli balances scan >/dev/null
expect "scan: production variables only" "$(cli balances --json | jq -c 'map([.id,.projects])')" '[["anthropic-unassigned",["shop","blog"]]]'
expect "no amount: unknown" "$(st anthropic-unassigned)" "unknown"
cli balances set anthropic-main --account "Example Org" --amount 177.5 --expires 2027-02-20 --projects shop >/dev/null
expect "a project leaves the unassigned row" "$(cli balances --json | jq -c 'map([.id,.projects])|sort')" '[["anthropic-main",["shop"]],["anthropic-unassigned",["blog"]]]'
expect "billing page filled in" "$(cli balances --json | jq -r '.[]|select(.id=="anthropic-main")|.url')" "https://platform.claude.com/spending/billing"
expect "enough credit" "$(st anthropic-main)" "ok"
cli balances scan >/dev/null
expect "scan again adds nothing twice" "$(cli balances --json | jq -c 'map(.projects)|add|sort')" '["blog","shop"]'
expect "quiet watch" "$(cli balances watch; echo $?)" "0"
cli balances set anthropic-main --expires 2027-01-20 >/dev/null; expect "expiring" "$(st anthropic-main)" "expiring"
cli balances set anthropic-main --expires 2027-01-01 >/dev/null; expect "expired" "$(st anthropic-main)" "expired"
cli balances set anthropic-main --expires none --amount 4 >/dev/null; expect "low" "$(st anthropic-main)" "low"
cli balances set anthropic-main --amount 50 >/dev/null
expect "old number" "$(DEPLOYS_NOW=1802000000 st anthropic-main)" "old"
echo '{"type":"log","data":{"timestamp":"2027-01-15T08:30:00.610Z","message":"400 Your credit balance is too low to access"}}' > "$DEPLOYS_BALANCES_FIXTURE/shop.log"
export DEPLOYS_NOW=1800003600
has "a refusal in the logs warns" "$(cli balances watch 2>&1)" "refused in shop"
expect "refused is empty, whatever was entered" "$(st anthropic-main)" "empty"
expect "still empty days later, until an amount is entered" "$(DEPLOYS_NOW=1800300000 st anthropic-main)" "empty"
cli balances set anthropic-main --amount 100 >/dev/null
expect "topped up after the refusal" "$(st anthropic-main)" "ok"
before="$(jq .checked "$DEPLOYS_CONFIG/balances-state.json")"; rm "$DEPLOYS_BALANCES_FIXTURE/blog.log"
has "unreadable logs are named" "$(DEPLOYS_NOW=1800007200 cli balances watch 2>&1)" "logs of blog could not be read"
expect "and do not count as checked" "$(jq .checked "$DEPLOYS_CONFIG/balances-state.json")" "$before"
has "bad amount refused" "$(cli balances set anthropic-main --amount abc 2>&1)" "needs a number"
has "http page refused" "$(cli balances set anthropic-main --url http://x.test 2>&1)" "https"
has "unknown id refused" "$(cli balances remove nope 2>&1)" "No account 'nope'"
cli balances remove anthropic-main >/dev/null; expect "removed" "$(cli balances --json | jq -r 'map(.id)|join(",")')" "anthropic-unassigned"
echo '{broken' > "$DEPLOYS_CONFIG/balances.json"
has "a damaged file is not replaced" "$(cli balances set x --amount 1 2>&1)" "could not be read"
expect "and stays as it is" "$(cat "$DEPLOYS_CONFIG/balances.json")" "{broken"
[ "$fails" = 0 ]
