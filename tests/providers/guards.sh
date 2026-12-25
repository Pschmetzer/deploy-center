#!/bin/bash
# Small guards of the providers, the API calls replaced by shell functions.
cd "$(dirname "$0")/../.." || exit 1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" CONFIG_DIR="$tmp/config" XDG_CONFIG_HOME="$tmp/config"
mkdir -p "$CONFIG_DIR"
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails + 1)); fi; }
die() { echo "Error: $*" >&2; exit 1; }
. lib/standalone.sh
. providers/coolify.sh; . providers/netlify.sh; . providers/cloudflare.sh

# A provider file sourced on its own has the helpers of deploys its commands call.
for f in providers/*.sh; do
  miss="$(env -i PATH="$PATH" HOME="$tmp" bash -c '. "$1" >/dev/null 2>&1 || { echo "not loaded"; exit; }
    body="$(declare -f)"
    for n in die table has_call; do
      printf "%s\n" "$body" | grep -qE "(^|[|(;&]|then|do)[[:space:]]*$n([[:space:];)]|$)" || continue
      declare -F "$n" >/dev/null || printf "%s " "$n"
    done' _ "$f")"
  expect "$(basename "$f" .sh) on its own: no helper of deploys is missing" "$miss" ""
done

# 60 previews fill the first page: the production deploy on the second page is found.
out="$( coolify_call() { case "$2" in
    (*skip=50*) echo '{"deployments":[{"status":"finished","pull_request_id":0,"deployment_uuid":"prod"}]}' ;;
    (*) jq -nc '{deployments:[range(50) | {status:"finished",pull_request_id:1}]}' ;; esac; }
  coolify_deployments app | jq -r '[.deployments[] | select(.pull_request_id == 0) | .deployment_uuid] | join(",")' )"
expect "coolify: previews do not hide production" "$out" "prod"

netlify_id_of() { echo site1; }
echo '{"site1":{"hookId":"abc"}}' > "$(netlify_hooks_file)"
( netlify_call() { echo "Netlify DELETE /x -> HTTP 404 (not found)" >&2; return 1; }; netlify_on shop ) >/dev/null 2>&1
expect "netlify on: a hook that is already gone does not stop it" "$?:$(jq -c 'length' "$(netlify_hooks_file)")" "0:0"
( netlify_call() { echo '{"state":"ready"}'; }; netlify_cancel d1 ) >/dev/null 2>&1
expect "netlify cancel: a finished deploy is not reported as canceled" "$?" 1

( cloudflare_logs site abc d1 ) >"$tmp/out" 2>&1
expect "cloudflare logs: the line count must be a number" "$?:$(grep -c 'must be a number' "$tmp/out")" "1:1"

. providers/deno.sh; . providers/ghpages.sh
# After a rollback to B (a copy of it is live), the next one goes to A, not back to the faulty C.
out="$( deno_deployments_prod() { jq -nc '[["b2","B"],["c","C"],["b","B"],["a","A"]] | map({id:.[0], status:"success", createdAt:"2026-01-01T00:00:00Z", relatedCommit:{hash:.[1]}})'; }
  deno_branches() { echo '{}'; }
  deno_rollback_target app | jq -r .id )"
expect "deno: a second rollback goes further back" "$out" "a"
out="$( ghpages_site() { echo '{"repo":"me/site"}'; }
  ghpages_runs() { jq -nc '[[3,"C"],[2,"B"],[1,"A"]] | map({id:.[0], conclusion:"success", head_sha:.[1], created_at:"2026-01-01T00:00:00Z"})'; }
  ghpages_live() { echo '{"sha":"B","state":"success"}'; }
  ghpages_call() { case "$2" in (*statuses*) echo '[{"state":"success"}]';; (*) echo '[{"id":1,"sha":"A"},{"id":2,"sha":"B"},{"id":3,"sha":"C"}]';; esac; }
  ghpages_rollback_target site | jq -r '"\(.id) \(.liveId)"' )"
expect "pages: the target is behind the live deployment" "$out" "1 2"

[ "$fails" = 0 ] && echo "All guard tests passed." || { echo "$fails failed."; exit 1; }
