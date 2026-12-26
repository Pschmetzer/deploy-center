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
# read by the app every hour: the same number is no top-up, a higher one is
echo '{"type":"log","data":{"timestamp":"2027-01-15T10:00:00Z","message":"400 Your credit balance is too low to access"}}' > "$DEPLOYS_BALANCES_FIXTURE/shop.log"; : > "$DEPLOYS_BALANCES_FIXTURE/blog.log"
export DEPLOYS_NOW=1800010000; cli balances watch >/dev/null 2>&1
cli balances set anthropic-main --amount 99.5 >/dev/null; cli balances set anthropic-main --amount 100 >/dev/null; cli balances watch >/dev/null 2>&1
echo '{"type":"log","data":{"timestamp":"2027-01-15T11:00:00Z","message":"400 Your credit balance is too low to access"}}' > "$DEPLOYS_BALANCES_FIXTURE/shop.log"
export DEPLOYS_NOW=1800011000; cli balances watch >/dev/null 2>&1
expect "a typed amount can be used up: stays empty" "$(st anthropic-main)" "empty"
cli balances set anthropic-main --read 99.5 >/dev/null; expect "an amount read after the refusal: check the key" "$(st anthropic-main)" "key"
expect "and it counts as credit in the total" "$(cli balances --json | jq -r '[.[]|select(.state!="empty" and .state!="expired")|.amount]|add')" "99.5"
export DEPLOYS_NOW=1800020000; echo '{"type":"log","data":{"timestamp":"2027-01-15T13:00:00Z","message":"400 Your credit balance is too low to access"}}' > "$DEPLOYS_BALANCES_FIXTURE/shop.log"; cli balances watch >/dev/null 2>&1
expect "a refusal after the reading is empty again" "$(st anthropic-main)" "empty"
cli balances set anthropic-main --read 150 >/dev/null; expect "a higher one ends it" "$(st anthropic-main)" "ok"
# the key of a project
key() { printf '%s\r\n' "$1" | cli balances key "$2" "$3" 2>&1; }
printf '400\t{"error":{"message":"Your credit balance is too low"}}' > "$DEPLOYS_BALANCES_FIXTURE/key.answer"
has "a key without credit is refused" "$(key sk-ant-x1 anthropic-main blog)" "no credit"
printf '401\t{}' > "$DEPLOYS_BALANCES_FIXTURE/key.answer"; has "a wrong key is refused" "$(key sk-ant-x1 anthropic-main blog)" "does not accept"
expect "and nothing was stored" "$(ls "$DEPLOYS_BALANCES_FIXTURE" | grep -c 'blog.key')" "0"
printf '200\t{}' > "$DEPLOYS_BALANCES_FIXTURE/key.answer"; out="$(key sk-ant-x1 anthropic-main blog)"
expect "the key goes into the variable" "$(cat "$DEPLOYS_BALANCES_FIXTURE/blog.key")" "ANTHROPIC_API_KEY 1 sk-ant-x1"
expect "never shown or kept" "$(printf '%s' "$out" | cat - "$DEPLOYS_CONFIG"/balances*.json | grep -c 'sk-ant-x1')" "0"
expect "the project spends from that account" "$(cli balances --json | jq -c '.[]|select(.id=="anthropic-main")|.projects')" '["blog","shop"]'
has "no deploy, only the command" "$out" "deploys deploy blog"
# a project that names a workspace: the key is asked with it
fx="$DEPLOYS_BALANCES_FIXTURE"; cp "$fx/blog.env" "$fx/blog.env.was"; rm -f "$fx/blog.key"
echo '[{"key":"ANTHROPIC_API_KEY","targets":["production"]},{"key":"ANTHROPIC_WORKSPACE_ID","targets":["production"]}]' > "$fx/blog.env"
has "a workspace that cannot be read stops it" "$(key sk-ant-x2 anthropic-main blog)" "could not be read"
echo wrkspc_a > "$fx/blog.workspace"
sed -i.bak 's/"ANTHROPIC_WORKSPACE_ID","targets":\["production"/&,"preview"/' "$fx/blog.env"
printf '404\t{"error":{"message":"Workspace `x` not found."}}' > "$fx/key.answer.wrkspc_a"
has "a key from another workspace is refused" "$(key sk-ant-x2 anthropic-main blog)" "does not work in the workspace"
expect "and nothing was stored for it" "$([ -e "$fx/blog.key" ] && echo yes || echo no)" "no"
printf '200\t{}' > "$fx/key.answer.wrkspc_a"; key sk-ant-x2 anthropic-main blog >/dev/null
expect "a key of that workspace is stored" "$(cat "$fx/blog.key")" "ANTHROPIC_API_KEY 1 sk-ant-x2"
expect "and the ID stays" "$(cat "$fx/blog.workspace")" "wrkspc_a"
mv "$fx/blog.env.bak" "$fx/blog.env"
printf '404\t{"error":{"message":"Workspace `x` not found."}}' > "$fx/key.answer.wrkspc_a"
printf '400\t{"error":{"message":"credit balance is too low"}}' > "$fx/key.answer"
has "another account without credit is refused" "$(key sk-ant-x4 anthropic-main blog)" "no credit"
expect "and the ID stays then too" "$(cat "$fx/blog.workspace")" "wrkspc_a"
printf '200\t{}' > "$fx/key.answer"
has "a key of another account takes the old ID out" "$(key sk-ant-x4 anthropic-main blog)" "(wrkspc_a) belonged to another workspace"
expect "the key is stored" "$(cat "$fx/blog.key")" "ANTHROPIC_API_KEY 1 sk-ant-x4"
expect "the ID is gone" "$([ -e "$fx/blog.workspace" ] && echo yes || echo no)" "no"
mv "$fx/blog.env.was" "$fx/blog.env"
printf '400\t{"error":{"message":"anthropic-workspace-id header is required"}}' > "$fx/key.answer"
has "a key without a workspace of its own says what is missing" "$(key sk-ant-x3 anthropic-main blog)" "scoped to one workspace"
printf '200\t{}' > "$fx/key.answer"
has "unknown project" "$(key sk-ant-x1 anthropic-main nope)" "No Vercel project"
has "bad characters" "$(key 'a;b' anthropic-main blog)" "does not look like a key"
cli balances set anthropic-main --projects shop >/dev/null; cli balances scan >/dev/null 2>&1
cli balances remove anthropic-main >/dev/null; expect "removed" "$(cli balances --json | jq -r 'map(.id)|join(",")')" "anthropic-unassigned"
# remove waits for the lock another writer holds (here: this test's own process), and changes nothing without it.
mkdir -p "$DEPLOYS_CONFIG/locks/balances"; echo "$$" > "$DEPLOYS_CONFIG/locks/balances/pid"
cli balances remove anthropic-unassigned >/dev/null 2>&1 & rmpid=$!; sleep 1
expect "remove waits for the lock" "$(cli balances --json | jq -r 'map(.id)|join(",")')" "anthropic-unassigned"
rm -rf "$DEPLOYS_CONFIG/locks/balances"; wait "$rmpid"
expect "and removes once it is free" "$(cli balances --json | jq -r 'map(.id)|join(",")')" ""
echo '{broken' > "$DEPLOYS_CONFIG/balances.json"
has "a damaged file is not replaced" "$(cli balances set x --amount 1 2>&1)" "could not be read"
expect "and stays as it is" "$(cat "$DEPLOYS_CONFIG/balances.json")" "{broken"
[ "$fails" = 0 ]

# A Mac that slept: the check reads back to the last complete check (plus a margin, at most 3 days), and a key saved
# meanwhile is not lost (backlog 2652553828).
printf '%s\n' '{"checked":1800000000,"keyed":{"shop:anthropic":1799999000}}' > "$DEPLOYS_CONFIG/balances-state.json"
since() { DEPLOYS_NOW="$1" DEPLOYS_LIB=1 bash -c '. ./deploys; . lib/x-balances.sh; balances_since'; }
expect "since: a short gap reads 2h at least" "$(since 1800003600)" "3h"
expect "since: a night's sleep is read back" "$(since $((1800000000 + 10 * 3600)))" "12h"
expect "since: at most 3 days" "$(since $((1800000000 + 30 * 86400)))" "72h"
rm -f "$DEPLOYS_CONFIG/balances-state.json"
expect "since: no earlier check, 2h" "$(since 1800003600)" "2h"
echo '[{"id":"anthropic-main","service":"anthropic","projects":["shop","blog"],"amount":50,"seen":1800000000}]' > "$DEPLOYS_CONFIG/balances.json"
# a refusal found while the state is rewritten keeps a key saved at the same time
printf '%s\n' '{"checked":1800000000,"keyed":{"shop:anthropic":1799999000},"hits":{"shop:anthropic":1}}' > "$DEPLOYS_CONFIG/balances-state.json"
echo '{"type":"log","data":{"timestamp":"2027-01-15T08:30:00Z","message":"400 Your credit balance is too low to access"}}' > "$DEPLOYS_BALANCES_FIXTURE/shop.log"; : > "$DEPLOYS_BALANCES_FIXTURE/blog.log"
DEPLOYS_NOW=1800030000 cli balances watch >/dev/null 2>&1
expect "watch keeps keyed" "$(jq -c '.keyed' "$DEPLOYS_CONFIG/balances-state.json")" '{"shop:anthropic":1799999000}'
expect "watch sets checked" "$(jq .checked "$DEPLOYS_CONFIG/balances-state.json")" "1800030000"
