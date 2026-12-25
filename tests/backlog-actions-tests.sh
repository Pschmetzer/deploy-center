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
  *"/v6/deployments?app="*) echo '{"deployments":[{"uid":"dpl_2","state":"READY","created":1765000000000}]}' ;;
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
  *graphql*) exit 1 ;;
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

# ---- changed --watch ----
out="$(DEPLOYS_WATCH_ROUNDS=2 DEPLOYS_NOTIFY_CMD="cat >> $tmp/notes" run changed --watch --interval 1)"; rc=$?
expect "changed --watch ends after its test rounds" "$rc" 0
expect "changed --watch: what was said once is not repeated" "$(grep -c 'waiting\|Nothing waits' <<<"$out")" 1
expect "changed --watch: the first round notifies nobody" "$(cat "$tmp/notes" 2>/dev/null)" ""
expect "changed --watch: a bad interval exits 2" "$(run changed --watch --interval soon >/dev/null; echo $?)" 2
expect "changed --watch: a wrong option exits 2, once" "$(run changed --watch --bogus >/dev/null; echo $?)" 2
expect "changed --watch --json is refused" "$(run changed --watch --json >/dev/null; echo $?)" 2
# A changed_watch with a stand-in for `changed`: a new commit in round 2 is told and notified.
cat > "$tmp/self" <<'SELF'
#!/bin/bash
n=$(( $(cat "$0.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$0.n"
a='{"platform":"vercel","name":"web","headSha":"aaa","pendingCommits":1,"headMsg":"first"}'
b='{"platform":"vercel","name":"web","headSha":"bbb","pendingCommits":2,"headMsg":"second"}'
if [ "$n" = 1 ]; then echo "[$a]"; else echo "[$b]"; fi
SELF
chmod +x "$tmp/self"
out="$(DEPLOYS_LIB=1 DEPLOYS_WATCH_ROUNDS=3 T="$tmp" DEPLOYS_NOTIFY_CMD="cat >> $tmp/notes" bash -c '. ./deploys; SELF="$T/self"; changed_watch --watch --interval 1' 2>&1)"
expect "changed --watch: one line for the first, one for the newer commit" "$(grep -c ' waiting' <<<"$out")" 2
has "changed --watch: the newer commit is named" "$out" "newest: second"
expect "changed --watch: one notification" "$(grep -c 'New changes waiting: web' "$tmp/notes")" 1

# ---- diff --files / --stat ----
export COMPARE="$tmp/compare.json"
echo '{"files":[{"filename":"db/migrations/001.sql","status":"added","additions":5,"deletions":0},{"filename":"README.md","status":"modified","additions":2,"deletions":1}]}' > "$COMPARE"
out="$(run diff web --files)"; rc=$?
expect "diff --files lists every file" "$rc:$(grep -c 'README.md\|001.sql' <<<"$out")" "0:2"
has "diff --files marks a migration as risky" "$out" "db/migrations/001.sql  (risky)"
out="$(run diff web --stat)"
has "diff --stat sums the lines" "$out" "2 files, +7 -1"
out="$(run diff web --only risky)"
expect "diff --only risky keeps only those" "$(grep -c README <<<"$out"):$(grep -c 001.sql <<<"$out")" "0:1"
expect "diff --files --json" "$(run diff web --files --json | jq -r '[.files[].risky] | tostring')" "[true,false]"
expect "diff --only something else exits 2" "$(run diff web --only docs >/dev/null; echo $?)" 2
rm -f "$COMPARE"
expect "diff --files says when GitHub cannot compare" "$(run diff web --files >/dev/null; echo $?)" 1

# ---- who ----
printf '%s\n' '{"at":"2026-01-02T10:00:00Z","platform":"Vercel","name":"web","result":"other","detail":"Started from the terminal (dpl_2)","by":"grace"}' \
  '{"at":"2026-01-03T10:00:00Z","platform":"Vercel","name":"web","result":"preview","detail":"Started from the terminal","by":"linus"}' \
  '{"at":"2026-01-04T10:00:00Z","platform":"Vercel","name":"other","result":"live","detail":"x","by":"linus"}' > "$DEPLOYS_JOURNAL"
out="$(run who web)"; rc=$?
expect "who exits 0" "$rc" 0
has "who: the newest start here, previews and other projects aside" "$out" "In the history here: grace from the terminal, 2026-01-02T10:00:00Z"
has "who: the host's user of the live deploy" "$out" "At Vercel, the live deploy: ada via git"
expect "who --json" "$(run who web --json | jq -r '"\(.history.by) \(.host.by)"')" "grace ada"
: > "$DEPLOYS_JOURNAL"
has "who: an empty history is said so" "$(run who web)" "no start of web"
expect "who without a project exits 2" "$(run who >/dev/null; echo $?)" 2

# ---- deploy --verify ----
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
echo "$*" >> "$CALLS"
code="${SITE_CODE:-200}"; out=""; w=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift ;; -w) w="$2"; shift ;; esac; shift; done
[ -z "$out" ] || [ "$out" = /dev/null ] || echo ok > "$out"
printf '%s' "$code"
CURL
chmod +x "$tmp/bin/curl"
rm -rf "$DEPLOYS_CONFIG"/locks
out="$(run deploy web --verify)"; rc=$?
expect "deploy --verify on a healthy site exits 0" "$rc" 0
has "deploy --verify waits and checks the site" "$out" "vercel.app"
rm -rf "$DEPLOYS_CONFIG"/locks
out="$(SITE_CODE=500 run deploy web --verify)"; rc=$?
expect "deploy --verify on a failing site exits 2" "$rc" 2
has "deploy --verify names the failure" "$out" "is live, but its check failed"
before="$(posts)"
expect "deploy --verify --preview is refused before anything starts" "$(run deploy web --verify --preview >/dev/null; echo $?):$(posts)" "2:$before"
rm -f "$tmp/bin/curl"

# ---- group list --graph ----
has "groups: none yet" "$(run groups --graph)" "No groups yet"
run group add stack api web >/dev/null
run group add night web docs >/dev/null
out="$(run group list --graph)"
expect "group graph: members top to bottom" "$(grep -o '\[[a-z]*\]' <<<"$out" | tr -d '\n')" "[api][web][web][docs]"
has "group graph: an arrow between them" "$out" "▼"
has "group graph: a project in two groups is named" "$out" "[web]   also in: night"
expect "deploys groups --graph is the same" "$(run groups --graph)" "$out"
expect "group list --bogus exits 2" "$(run group list --bogus >/dev/null; echo $?)" 2

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
