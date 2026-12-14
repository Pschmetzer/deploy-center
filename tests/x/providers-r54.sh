#!/bin/bash
# Round 54 (docs/IDEEN-54.md): Netlify and Vercel past the argument limit, Vercel --sha, Railway's
# live message. Stand-in functions only, no network.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set +e

# Netlify: a site with many deploys (all-skipped pages) stays in the list.
out="$(bash -c 'set -euo pipefail; export DEPLOYS_NO_GITHUB=1; . providers/netlify.sh
  netlify_key() { echo k; }
  netlify_sites() { echo "[{\"id\":\"site-b\",\"name\":\"beta\"},{\"id\":\"site-a\",\"name\":\"alpha\"}]"; }
  netlify_deploys_paged() {
    if [ "$1" = site-b ]; then jq -nc "[range(120) | {id:\"d\(.)\", state:\"ready\", commit_ref:\"abc\", summary:{messages:[range(30) | \"padding text for a realistic deploy object field \(.)\"]}}]"
    else echo "[{\"id\":\"d1\",\"state\":\"ready\",\"commit_ref\":\"abc\"}]"; fi; }
  netlify_json | jq -c "map(.name) | sort"' 2>&1)"
expect "netlify: a site with 120 deploys is still listed" "$out" '["alpha","beta"]'

# Vercel: --sha takes a commit hash only, before anything is asked.
out="$(bash -c 'set -euo pipefail; die() { echo "Error: $*" >&2; exit 1; }; . providers/vercel.sh
  vercel_start() { echo "started $*"; }; vercel_cli_deploy shop --sha "main/../../../user"' 2>&1)"; rc=$?
expect "vercel deploy --sha: a path is refused" "$rc:$out" "1:Error: --sha needs a commit hash (4 to 40 hex characters)"

# Railway: a failed newest deploy does not lend its commit message to what is live.
out="$(bash -c 'set -euo pipefail; . providers/railway.sh; railway_key() { echo k; }
  railway_items() { echo "[{\"project\":\"p\",\"projectId\":\"P1\",\"sname\":\"web\",\"sid\":\"S1\",\"eid\":\"E1\",\"env\":\"production\",
    \"dep\":{\"id\":\"dep-9\",\"status\":\"FAILED\",\"createdAt\":\"2026-03-03T00:00:00Z\",\"meta\":{\"repo\":\"acme/web\",\"branch\":\"main\",\"commitHash\":\"badbad\",\"commitMessage\":\"broken change\"}}}]"; }
  railway_json | jq -c ".[0] | [.phase, .lastSha, .lastMsg]"' 2>&1)"
expect "railway: no live message from a failed deploy" "$out" '["failed",null,null]'

[ "$fails" -eq 0 ] && echo "All round 54 provider tests passed." || { echo "$fails failed"; exit 1; }
