#!/bin/bash
# autofix: a merged fix stays open while its host cannot be read, and a process number another program has now
# does not count as a local run. Made-up state; GitHub is not asked.
. "$(dirname "$0")/lib.sh"
set +e
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  af_ask_prs() { AF_PRS="[{\"ref\":\"claude/autofix-web-abcdef0\",\"number\":7,\"merged_at\":\"2026-01-02T00:00:00Z\",\"merge_commit_sha\":\"1234567\",\"url\":\"u\"}]"; }
  af_sync_pr_states() { :; }; af_deploy() { echo DEPLOYED; }; af_notify() { :; }
  now=1767400000; dry=""; rc=0; all="[]"
  st="{\"fires\":[{\"deployId\":\"d1\",\"project\":\"web\",\"platform\":\"vercel\",\"repo\":\"acme/web\",\"sha\":\"abcdef0\",\"status\":\"fired\",\"at\":1767000000}]}"
  af_sync_fires >/dev/null
  echo "$rc $(jq -c "[.fires[0].mergedSha, .fires[0].prState]" <<<"$st")"')"
expect "host not read: the fire stays open for the next run" "$out" '1 [null,"merged"]'
alive() {  # <stepAt>: the deploy ids counted as running
  jq -nc --argjson p "$$" --argjson t "$1" '{fires:[{deployId:"d1",engine:"local",pid:$p,stepAt:$t,at:$t}]}' > "$DEPLOYS_CONFIG/autofix.json"
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; af_local_alive'
}
expect "a run that stepped just now is alive" "$(alive "$(date +%s)")" '["d1"]'
expect "a step two days old: the number is another program's" "$(alive "$(($(date +%s) - 172800))")" '[]'
exit "$fails"
