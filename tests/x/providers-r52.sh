#!/bin/bash
# Round 52 (docs/IDEEN-52.md): host adapter fixes. No network: only the jq programs and
# argument checks are run, nothing is asked of a host.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# Amplify: a deploy started without --sha records commitId "HEAD"; a rollback must never pick it.
jobs='[{"jobId":"3","status":"SUCCEED","commitId":"abc1234def"},{"jobId":"2","status":"SUCCEED","commitId":"HEAD"},{"jobId":"1","status":"SUCCEED","commitId":"0001111aaa"}]'
expect "amplify rollback: a HEAD build is no rollback target" \
  "$(bash -c '. providers/amplify.sh; printf "%s" "$1" | jq -c "$AMP_RB_PICK | [.jobId, .commitId, .live.jobId]"' _ "$jobs")" '["1","0001111aaa","3"]'

# DigitalOcean: --component without a name says so instead of exiting without a word.
out="$(bash -c 'set -euo pipefail; . providers/digitalocean.sh; digitalocean_logs shop --component' 2>&1)"; rc=$?
expect "digitalocean logs --component: refused" "$rc" 1
has "digitalocean logs --component: says why" "$out" "--component needs a name"

# Hook: the status address is read with fail, so an error page is never a phase.
has "hook: the status request fails on an HTTP error" "$(grep -c 'silent\\nfail\\n' providers/hook.sh)" 1

# An empty account: the list adapters return [] under errexit instead of aborting.
for p in deno firebase fly ghpages heroku koyeb northflank; do
  expect "$p: an empty list survives set -e" "$(grep -c 'rows="$(cat "$tmpd"/\* 2>/dev/null)" || rows=""' "providers/$p.sh")" 1
done

[ "$fails" -eq 0 ] && echo "All round 52 provider tests passed." || { echo "$fails failed"; exit 1; }
