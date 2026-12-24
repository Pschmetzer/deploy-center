#!/bin/bash
# Round 45 (docs/IDEEN-45.md): Vercel, Render and Netlify readers and rollback targets. Fakes only: the providers'
# call functions answer from here. Run: tests/providers/r45.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
# run <provider> <definitions> <command...>: what it prints, errors included
run() {
  local p="$1" defs="$2"; shift 2
  # shellcheck source=/dev/null
  ( die() { echo "Error: $*" >&2; exit 1; }
    export DEPLOYS_VERCEL_TEAM=""; [ "$p" != vercel ] || . lib/vercellive.sh; . "providers/$p.sh"; eval "$defs"; "$@" ) 2>&1
}

# Netlify: two deploys of the live commit in a row (the build hook rebuilds the newest): go to the commit before.
expect "netlify rollback: not another deploy of the live commit" "$(run netlify 'netlify_id_of() { echo site-a; }
  netlify_call() { case "$2" in /sites/site-a) echo "{\"published_deploy\":{\"id\":\"d1b\"}}";;
    *) echo "[{\"id\":\"d1b\",\"state\":\"ready\",\"commit_ref\":\"c1\",\"created_at\":\"2026-11-03T10:00:00.000Z\"},{\"id\":\"d1a\",\"state\":\"ready\",\"commit_ref\":\"c1\",\"created_at\":\"2026-11-02T10:00:00.000Z\"},{\"id\":\"d0\",\"state\":\"ready\",\"commit_ref\":\"c0\",\"created_at\":\"2026-11-01T10:00:00.000Z\"}]";; esac; }' netlify_rollback_target web | jq -r .id)" d0

# Netlify: a deploy built while publishing was locked was never live: not a rollback target.
expect "netlify rollback: not a never-published deploy" "$(run netlify 'netlify_id_of() { echo site-a; }
  netlify_call() { case "$2" in /sites/site-a) echo "{\"published_deploy\":{\"id\":\"d2\"}}";;
    *) echo "[{\"id\":\"d2\",\"state\":\"ready\",\"commit_ref\":\"c2\",\"published_at\":\"2026-11-03T10:00:00Z\"},{\"id\":\"d1\",\"state\":\"ready\",\"commit_ref\":\"c1\",\"published_at\":null},{\"id\":\"d0\",\"state\":\"ready\",\"commit_ref\":\"c0\",\"published_at\":\"2026-11-01T10:00:00Z\"}]";; esac; }' netlify_rollback_target web | jq -r .id)" d0

# Netlify: the deploy a start reports is the production one, not a preview that appeared at the same moment.
nd="$(mktemp -d)"; trap 'rm -rf "$nd"' EXIT
printf '{"site-a":{"url":"https://api.netlify.com/build_hooks/h1","rule":true}}' > "$nd/hooks.json"
defs='netlify_id_of() { echo site-a; }
  netlify_hooks_file() { echo "$ND/hooks.json"; }
  start_post() { "$@"; touch "$ND/started"; }
  netlify_call() { case "$1 $2" in
    "GET /sites/site-a") echo "{}" ;;
    "GET "*) if [ -f "$ND/started" ]; then echo "[{\"id\":\"pv\",\"context\":\"deploy-preview\",\"branch\":\"feat\",\"state\":\"building\"},{\"id\":\"prod\",\"context\":\"production\",\"branch\":\"main\",\"state\":\"building\"}]"; else echo "[]"; fi ;;
    esac; }'
expect "netlify deploy: a preview started meanwhile is not reported" "$(ND="$nd" run netlify "$defs" netlify_deploy_json shop | jq -r .id)" prod

# Netlify: a page of "no content change" cancels is skipped, so the next page is read.
# (in a variable: bash 3.2 brace-expands {a,b} written inside "$( )")
defs='netlify_id_fast() { echo site-a; }
  netlify_call() { case "$2" in *"&page=2"*) echo "[{\"id\":\"d-live\",\"state\":\"ready\",\"commit_ref\":\"c1\",\"created_at\":\"2026-11-01T10:00:00Z\"}]";;
     *) jq -nc "[range(20) | {id:\"d-s\\(.)\",state:\"canceled\",error_message:\"Canceled build due to no content change\",created_at:\"2026-11-02T10:00:00Z\"}]";; esac; }'
expect "netlify latest: past a page of no-content-change cancels" "$(run netlify "$defs" netlify_latest shop | cut -f1)" d-live

# Netlify: a skipped newer preview does not hide the working one of the same PR.
expect "netlify previews: the ready one, not the skipped one" "$(run netlify 'netlify_id_of() { echo site-a; }
  netlify_call() { echo "[{\"id\":\"p2\",\"context\":\"deploy-preview\",\"review_id\":7,\"state\":\"skipped\",\"created_at\":\"2026-11-02T10:00:00Z\"},{\"id\":\"p1\",\"context\":\"deploy-preview\",\"review_id\":7,\"state\":\"ready\",\"deploy_ssl_url\":\"https://p1.example.test\",\"created_at\":\"2026-11-01T10:00:00Z\"}]"; }' netlify_cli_previews shop | jq -r '.[0].id')" p1

# Vercel: a staged build that was never live is no target; wasLive keeps true.
out="$(run vercel 'vercel_call() { case "$1" in /v9/*) echo "{\"id\":\"prj_1\",\"targets\":{\"production\":{\"id\":\"dpl_live\"}}}";;
  *) echo "{\"deployments\":[{\"uid\":\"dpl_live\",\"meta\":{\"githubCommitSha\":\"c3\"},\"created\":3000,\"isRollbackCandidate\":true},{\"uid\":\"dpl_staged\",\"meta\":{\"githubCommitSha\":\"c2\"},\"created\":2000,\"isRollbackCandidate\":false},{\"uid\":\"dpl_old\",\"meta\":{\"githubCommitSha\":\"c1\"},\"created\":1000,\"isRollbackCandidate\":true}]}";; esac; }' vercel_rollback_target alpha)"
expect "vercel rollback: not a staged build" "$(jq -r '"\(.id) \(.wasLive)"' <<<"$out" 2>/dev/null || echo "$out")" "dpl_old true"

# Vercel: an error body with exit 0 is no "none" and no "null".
eb='vercel_call() { echo "{\"error\":{\"code\":\"rate_limited\",\"message\":\"Too many requests\"}}"; }'
expect "vercel latest: an error body fails" "$(run vercel "$eb" vercel_latest alpha >/dev/null; echo $?)" 5
expect "vercel latest: an error body fails (no none)" "$(run vercel "$eb" vercel_latest alpha | grep -c none)" 0
expect "vercel status: an error body fails" "$(run vercel "$eb" vercel_status alpha dpl_x >/dev/null; echo $?)" 5
expect "vercel previews: an error body fails" "$(run vercel "$eb" vercel_cli_previews alpha >/dev/null; echo $?)" 5

# Vercel: a project name with ? # / never reaches a URL.
expect "vercel has: a name with a query is no project" "$(run vercel 'vercel_call() { echo "{\"id\":\"prj_1\"}"; }' vercel_has 'alpha?teamId=team_other#'; echo "rc=$?")" "rc=1"
expect "vercel rollback: a name with a slash is refused" "$(run vercel 'vercel_call() { echo "{}"; }' vercel_rollback 'a/../b' 2>&1 | grep -c 'not a project name')" 1

# Render: an id-looking name with a path is refused; an image-built service can roll back; times with an offset.
expect "render id_of: a srv- id with a path is refused" "$(run render '' render_id_of 'srv-a/../../owners?x=' | grep -c 'not a service id')" 1
expect "render rollback: an image-built service has a way back" "$(run render 'render_id_of() { echo srv-1; }
  render_call() { echo "[{\"deploy\":{\"id\":\"n\",\"status\":\"live\",\"image\":{\"ref\":\"img:2\"}}},{\"deploy\":{\"id\":\"a\",\"status\":\"deactivated\",\"image\":{\"ref\":\"img:1\"}}}]"; }' render_rollback_target web | jq -r .id)" a
expect "render rollback: a time with an offset" "$(run render 'render_id_of() { echo srv-1; }
  render_call() { echo "[{\"deploy\":{\"id\":\"n\",\"status\":\"live\",\"commit\":{\"id\":\"c1\"}}},{\"deploy\":{\"id\":\"a\",\"status\":\"deactivated\",\"commit\":{\"id\":\"c0\"},\"finishedAt\":\"2026-11-01T10:00:00+01:00\"}}]"; }' render_rollback_target web | jq -r .createdAt)" 1793523600
expect "render logs: a count that is no number is refused" "$(run render 'render_id_of() { echo srv-1; }; render_owner_of() { echo own; }' render_logs web 'abc' | grep -c 'lines must be a number')" 1

# Netlify publish lock: only with --yes, the published deploy, nothing when already in that state. A fake netlify_call.
pl='netlify_id_of() { echo site-a; }
  require_write() { [ -z "${OBSERVER:-}" ] || die "Observer mode"; }
  netlify_call() { if [ "$1" = POST ]; then echo "POST $2" >&2; else echo "{\"published_deploy\":{\"id\":\"d1\",\"locked\":${LOCKED:-false}}}"; fi; }'
# netlify_call POST output is thrown away, so the fake reports on stderr.
out="$(run netlify "$pl" netlify_cli_lock shop)"
expect "netlify lock: without --yes no POST" "$(grep -c POST <<<"$out") $(grep -c 'Would lock shop' <<<"$out")" "0 1"
expect "netlify lock --yes" "$(run netlify "$pl" netlify_cli_lock shop --yes | grep POST)" "POST /deploys/d1/lock"
expect "netlify unlock --yes" "$(LOCKED=true run netlify "$pl" netlify_cli_unlock shop --yes | grep POST)" "POST /deploys/d1/unlock"
expect "netlify lock: already locked, no POST" "$(LOCKED=true run netlify "$pl" netlify_cli_lock shop --yes)" "Netlify: publishing of shop is already locked."
expect "netlify lock: observers are refused" "$(OBSERVER=1 run netlify "$pl" netlify_cli_lock shop --yes)" "Error: Observer mode"
expect "netlify lock: no published deploy" "$(run netlify "$pl"'; netlify_call() { echo "{}"; }' netlify_cli_lock shop --yes)" "Error: Netlify: shop has no published deploy to lock"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
