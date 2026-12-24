#!/bin/bash
# `deploys audit` across two Macs: one hands over its journal and team journal (export --logs), the other imports them and
# gaps, approvals and compliance count them. And gaps with the host's own list of deploys (a stand-in).
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1

# mac <name> <code>: run code inside deploys, with that Mac's config and journal
mac() {
  ( export DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/$1" DEPLOYS_JOURNAL="$tmp/$1/journal.jsonl"; mkdir -p "$tmp/$1"
    . ./deploys; set +e; export json=1
    team_effective() { echo '{"projects":{"shop":{"approvals":{"value":1}}}}'; }
    audit_host_history() { cat "$tmp/host.json" 2>/dev/null || echo '[]'; }
    eval "$2" )
}

mac kim 'team_journal "{\"kind\":\"approved\",\"project\":\"shop\",\"sha\":\"abc1234\",\"by\":\"dana\",\"need\":1,\"approvals\":[{\"user\":\"kim\"}]}"
  journal_add vercel shop live "Deployed" "{\"sha\":\"abc1234\"}"'
mac kim "x_audit_main export --logs --out '$tmp/kim.jsonl'" >/dev/null
expect "export --logs: both logs, each under a header" "$(jq -r 'select(.kind == "deploy-center-audit-bundle") | "\(.log) \(.lines)"' "$tmp/kim.jsonl" | tr '\n' ' ')" "journal 1 team-journal 1 "

# cut off: nothing is imported
sed '$d' "$tmp/kim.jsonl" > "$tmp/cut.jsonl"
mac admin "x_audit_main import '$tmp/cut.jsonl'" >/dev/null 2>&1; expect "a cut-off bundle is refused" "$?" 1
expect "and nothing of it is kept" "$(ls "$tmp/admin/audit" 2>/dev/null | wc -l | tr -d ' ')" 0

mac admin "x_audit_main import '$tmp/kim.jsonl'" >/dev/null; expect "import of the bundle" "$?" 0
out="$(mac admin 'x_audit_main list --days 2')"
expect "imported lines keep their kind: team and mac" "$(jq -r '[.[] | "\(.source):\(.action)"] | sort | join(" ")' <<<"$out")" "mac:deploy team:approval"
expect "with their origin" "$(jq -r 'all(.[]; .origin | startswith("audit/"))' <<<"$out")" true
out="$(mac admin 'x_audit_main gaps --days 2')"
expect "gaps: the colleague's approval counts" "$(jq -r '"\(.checked) \(.gaps)"' <<<"$out")" "1 0"
expect "approvals: counts the imported team journal" "$(mac admin 'x_audit_main approvals' | jq .approvals)" 1
out="$(mac admin 'compliance_report 2')"
expect "compliance: the imported deploy has its approval" "$(jq -r '.controls[] | select(.id == "change.unapproved") | .status' <<<"$out")" ok

mac kim "x_audit_main import '$tmp/kim.jsonl'" >/dev/null
expect "your own export imported back counts once" "$(mac kim 'x_audit_main list --days 2' | jq length)" 2
expect "and once in the approvals" "$(mac kim 'x_audit_main approvals' | jq .approvals)" 1

# gaps asks the host too: a deploy in its dashboard or from another Mac is in no journal here
now="$(date +%s)"
hrow() {  # hrow <seconds ago> <sha> <target> <state> [trigger]
  jq -nc --argjson at "$((now - $1))" --arg c "$2" --arg t "$3" --arg s "$4" --arg tr "${5:-}" \
    '{when:"x", at:$at, target:$t, commit:$c, state:$s, by:"lee", platform:"vercel"} + (if $tr == "" then {} else {trigger:$tr} end)'
}
{ hrow 20 abc1234 production READY     # kim's approved deploy, in the journal too
  hrow 7200 bbbbbbb production READY   # only the host knows it
  hrow 7300 ccccccc preview READY
  hrow 7400 ddddddd production ERROR
  hrow 7500 eeeeeee production READY rollback; } | jq -s . > "$tmp/host.json"
out="$(mac admin 'x_audit_main gaps --days 2')"; rc=$?
expect "gaps: a deploy only the host knows is one, the journal's counts once" \
  "$(jq -c '[.checked, .gaps, [.rows[] | .source, .by]]' <<<"$out")" '[2,1,["host","lee"]]'
expect "and exit 1" "$rc" 1
mac admin 'journal_add vercel shop rollback "Rolled back"'
expect "a rollback without a commit hides no host deploy" "$(mac admin 'x_audit_main gaps --days 2' | jq .gaps)" 1

jq -n --argjson at "$((now - 7200))" '[range(100) | {at:$at, target:"preview", commit:"f", state:"READY"}]' > "$tmp/host.json"
out="$(mac admin 'x_audit_main gaps --days 2')"; rc=$?
expect "a full page that starts inside the period is said" "$(jq -r '.partial[0].project' <<<"$out")" shop
expect "and is exit 3, not all clear" "$rc" 3
has "in text too" "$(mac admin 'json=0; x_audit_main gaps --days 2')" "the host lists its last 100 deploys"

out="$(mac admin 'audit_host_history() { return 1; }; x_audit_main gaps --days 2')"; rc=$?
expect "a host that cannot be read is named" "$(jq -c .unread <<<"$out")" '["shop"]'
expect "with exit 3" "$rc" 3
expect "an empty answer is not an empty history" "$(mac admin 'audit_host_history() { :; }; x_audit_main gaps --days 2' | jq -c .unread)" '["shop"]'
expect "compliance says it checked the journals only" \
  "$(mac admin 'compliance_report 2' | jq -r '.controls[] | select(.id == "change.unapproved") | .detail | contains("audit gaps")')" true

# one deploy, two lines (Started, then live): it takes one host deploy, the redeploy in the dashboard stays
mac two 'team_journal "{\"kind\":\"approved\",\"project\":\"shop\",\"sha\":\"abc1234\",\"by\":\"dana\",\"need\":1}"
  journal_add cli shop other "Started from the terminal" "{\"sha\":\"abc1234\"}"
  journal_add vercel shop live "Deployed" "{\"sha\":\"abc1234\"}"'
{ hrow 20 abc1234 production READY; hrow 1800 abc1234 production READY; } | jq -s . > "$tmp/host.json"
expect "Started and live take one host deploy, not the redeploy too" \
  "$(mac two 'x_audit_main gaps --days 2' | jq -c '[.gaps, [.rows[].source]]')" '[1,["host"]]'

exit "$fails"
