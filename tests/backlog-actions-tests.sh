#!/bin/bash
# `deploys redeploy`, `who`, `diff --files`, `creds` for GitHub, `changed --watch`, `deploy --verify`, `group list --graph`.
# No network: `gh`, `vercel` and `curl` are stand-ins. Run: tests/backlog-actions-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_VERCEL_TEAM=tm1 NO_COLOR=1 TZ=UTC
export DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"
export CALLS="$tmp/calls"; : > "$CALLS"
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
echo "$*" >> "$CALLS"
live='{"id":"dpl_live","readyState":"READY","createdAt":1765000000000,"readyAt":1765000060000,"source":"git","creator":{"username":"ada"},"meta":{"githubCommitSha":"1111111111111111111111111111111111111111"}}'
case "$*" in
  *"/v10/projects?"*) echo "{\"projects\":[{\"name\":\"web\",\"id\":\"p1\",\"targets\":{\"production\":$live}}],\"pagination\":{}}" ;;
  *"/v6/deployments?app="*) echo '{"deployments":[]}' ;;
  *"/v6/deployments?"*) echo '{"deployments":[],"pagination":{}}' ;;
  *"--method POST"*) echo '{"id":"dpl_2","url":"x.vercel.app","readyState":"QUEUED"}' ;;
  *"/v13/deployments/"*) echo '{"id":"dpl_2","url":"x.vercel.app","readyState":"READY"}' ;;
  *"/v9/projects/"*) echo '{"name":"web","id":"p1","targets":{"production":{"alias":["web.vercel.app"]}}}' ;;
  *) echo '{"error":{"message":"not found"}}'; exit 1 ;;
esac
VC
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1
if [ "$*" = "api -i user" ]; then [ -n "${GH_HEAD:-}" ] || exit 1; printf '%b\r\n\r\n{}\n' "$GH_HEAD"; case "$GH_HEAD" in *" 200"*) exit 0 ;; *) exit 1 ;; esac; fi
case "$*" in
  *contents/deploy-center.json*) a='{"sha":"f1x","content":"eyJ2ZXJzaW9uIjoxLCJhcHByb3ZhbHMiOjB9"}' ;;
  *" user"*) a='{"login":"dev-one"}' ;;
  *"compare/"*) a="$(cat "$COMPARE" 2>/dev/null)" || exit 1 ;;
  *"commits/main"*) a='{"sha":"1111111111111111111111111111111111111111"}' ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
jqx=""; while [ $# -gt 0 ]; do [ "$1" != --jq ] || jqx="$2"; shift; done
if [ -n "$jqx" ]; then jq -r "$jqx" <<<"$a"; else echo "$a"; fi
GH
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
echo '{"web":{"org":"acme","repo":"shop","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
posts() { grep -c -- '--method POST' "$CALLS"; }
run() { bash ./deploys "$@" 2>&1; }

# ---- redeploy ----
out="$(run redeploy web)"; rc=$?
expect "redeploy without --yes and without a terminal: refused" "$rc:$(posts)" "1:0"
has "redeploy says how to go ahead" "$out" "deploys redeploy web --yes"
out="$(run redeploy web --dry-run)"; rc=$?
expect "redeploy --dry-run starts nothing" "$rc:$(posts)" "0:0"
has "redeploy --dry-run names the live commit" "$out" "web again at 1111111"
out="$(run redeploy web --yes)"; rc=$?
expect "redeploy --yes starts one build" "$rc:$(posts)" "0:1"
has "redeploy --yes says it started" "$out" "web started"
expect "redeploy is in the journal with the commit" "$(jq -r 'select(.name == "web") | .detail' "$DEPLOYS_JOURNAL" | grep -c 'at 1111111')" 1

# ---- creds: the GitHub token and its end date ----
gh_head() { export GH_HEAD="HTTP/2.0 $1\r\nContent-Type: application/json\r\n$2"; }
gh_row() { VERCEL_TOKEN=made-up bash ./deploys creds --json 2>/dev/null | jq -c '.[] | select(.platform == "github")'; }
gh_head "200 OK" "Github-Authentication-Token-Expiration: 2030-03-01 10:00:00 +0100"
expect "creds: GitHub's end date from the header, in UTC" "$(gh_row | jq -r '"\(.state) \(.expiresAt)"')" "ok 2030-03-01T09:00:00Z"
has "creds: the table shows the date" "$(VERCEL_TOKEN=made-up run creds)" "2030-03-01"
gh_head "200 OK" "github-authentication-token-expiration: 2001-01-01 00:00:00 UTC"
has "creds: an end in the past is named" "$(VERCEL_TOKEN=made-up run creds)" "expired: make a new one"
gh_head "200 OK" "X-Other: 1"
expect "creds: no header, no date" "$(gh_row | jq -r '.expiresAt')" "null"
gh_head "401 Unauthorized" "X-Other: 1"
expect "creds: a refused GitHub token" "$(gh_row | jq -r '.state')" "rejected"
unset GH_HEAD
expect "creds: without a gh login no GitHub row" "$(gh_row)" ""

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
