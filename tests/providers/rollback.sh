#!/bin/bash
# A second rollback must not lead back to the deploy the first one left: the target every provider picks
# after a rollback. Fakes only: the providers' read functions answer from here. Run: tests/providers/rollback.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
# run <provider> <definitions> <function> <args...>: the field .id of what it prints
run() {
  local p="$1" defs="$2"; shift 2
  # shellcheck source=/dev/null
  ( die() { echo "Error: $*" >&2; exit 1; }
    . "providers/$p.sh"; eval "$defs"; "$@" | jq -r .id ) 2>&1
}

# newest first everywhere: c1 rolled back to (live), c2 broken, c1 as first built, c0
expect "cloudflare: older than the live deployment" "$(run cloudflare 'cf_proj() { echo /p; }
  cf_call() { case "$2" in /p) echo "{\"canonical_deployment\":{\"id\":\"d1\",\"created_on\":\"2026-01-01\"}}" ;;
    *) echo "[{\"id\":\"d2\",\"latest_stage\":{\"name\":\"deploy\",\"status\":\"success\"}},{\"id\":\"d1\",\"latest_stage\":{\"name\":\"deploy\",\"status\":\"success\"}},{\"id\":\"d0\",\"latest_stage\":{\"name\":\"deploy\",\"status\":\"success\"}}]" ;; esac; }' cloudflare_rollback_target web)" d0

expect "coolify: behind the first deployment of the live commit" "$(run coolify 'coolify_id_of() { echo app; }
  coolify_call() { echo "{\"deployments\":[{\"deployment_uuid\":\"r\",\"commit\":\"c1\",\"status\":\"finished\",\"rollback\":true},{\"deployment_uuid\":\"b\",\"commit\":\"c2\",\"status\":\"finished\"},{\"deployment_uuid\":\"a\",\"commit\":\"c1\",\"status\":\"finished\"},{\"deployment_uuid\":\"z\",\"commit\":\"c0\",\"status\":\"finished\"}]}"; }' coolify_rollback_target web)" z

expect "amplify: behind the first build of the live commit" "$(run amplify 'amp_resolve() { AMP_APP=a AMP_BRANCH=main; }
  amp_jobs() { echo "[{\"jobId\":\"4\",\"commitId\":\"c1\",\"status\":\"SUCCEED\"},{\"jobId\":\"3\",\"commitId\":\"c2\",\"status\":\"SUCCEED\"},{\"jobId\":\"2\",\"commitId\":\"c1\",\"status\":\"SUCCEED\"},{\"jobId\":\"1\",\"commitId\":\"c0\",\"status\":\"SUCCEED\"}]"; }' amplify_rollback_target web)" 1

expect "heroku: behind the release the rollback went to" "$(run heroku 'heroku_valid() { true; }
  heroku_releases() { echo "[{\"id\":\"r4\",\"version\":4,\"current\":true,\"status\":\"succeeded\",\"slug\":{},\"description\":\"Rollback to v2\"},{\"id\":\"r3\",\"version\":3,\"status\":\"succeeded\",\"slug\":{},\"description\":\"Deploy c2\"},{\"id\":\"r2\",\"version\":2,\"status\":\"succeeded\",\"slug\":{},\"description\":\"Deploy c1\"},{\"id\":\"r1\",\"version\":1,\"status\":\"succeeded\",\"slug\":{},\"description\":\"Deploy c0\"}]"; }' heroku_rollback_target web)" r1

expect "firebase: behind the release the rollback went to" "$(run firebase 'firebase_releases() { echo "[{\"type\":\"ROLLBACK\",\"version\":{\"name\":\"v/c1\",\"status\":\"FINALIZED\"}},{\"type\":\"DEPLOY\",\"version\":{\"name\":\"v/c2\",\"status\":\"FINALIZED\"}},{\"type\":\"DEPLOY\",\"version\":{\"name\":\"v/c1\",\"status\":\"FINALIZED\"}},{\"type\":\"DEPLOY\",\"version\":{\"name\":\"v/c0\",\"status\":\"FINALIZED\"}}]"; }' firebase_rollback_target web)" c0

expect "railway: behind the oldest deployment of the live commit" "$(run railway 'railway_deploys() { echo "[{\"id\":\"n\",\"status\":\"SUCCESS\",\"canRollback\":true,\"meta\":{\"commitHash\":\"c1\"}},{\"id\":\"b\",\"status\":\"REMOVED\",\"canRollback\":true,\"meta\":{\"commitHash\":\"c2\"}},{\"id\":\"a\",\"status\":\"REMOVED\",\"canRollback\":true,\"meta\":{\"commitHash\":\"c1\"}},{\"id\":\"z\",\"status\":\"REMOVED\",\"canRollback\":true,\"meta\":{\"commitHash\":\"c0\"}}]"; }' railway_rollback_target web)" z

expect "render: behind the oldest deploy of the live commit" "$(run render 'render_id_of() { echo srv-1; }
  render_call() { echo "[{\"deploy\":{\"id\":\"n\",\"status\":\"live\",\"commit\":{\"id\":\"c1\"}}},{\"deploy\":{\"id\":\"b\",\"status\":\"deactivated\",\"commit\":{\"id\":\"c2\"}}},{\"deploy\":{\"id\":\"a\",\"status\":\"deactivated\",\"commit\":{\"id\":\"c1\"}}},{\"deploy\":{\"id\":\"z\",\"status\":\"deactivated\",\"commit\":{\"id\":\"c0\"}}}]"; }' render_rollback_target web)" z

[ "$fails" = 0 ] && echo "rollback targets: all passed" || { echo "rollback targets: $fails failed"; exit 1; }
