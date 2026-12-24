#!/bin/bash
# `deploys audit` across two Macs: one hands over its journal and team journal (export --logs), the other imports them and
# gaps, approvals and compliance count them.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME"

# mac <name> <code>: run code inside deploys, with that Mac's config and journal
mac() {
  ( export DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/$1" DEPLOYS_JOURNAL="$tmp/$1/journal.jsonl"; mkdir -p "$tmp/$1"
    . ./deploys; set +e; json=1
    team_effective() { echo '{"projects":{"shop":{"approvals":{"value":1}}}}'; }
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

echo; [ "$fails" = 0 ] && echo "audit tests: all ok" || { echo "audit tests: $fails failed"; exit 1; }
