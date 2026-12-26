#!/bin/bash
# deploys failing keeps what GitHub said about a failing pull request: a shell prompt does not wait for gh every time.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/gbin"; printf '#!/bin/bash\necho "$*" >> "$GH_LOG"\ncat "$GH_STATE" 2>/dev/null || exit 1\n' > "$tmp/gbin/gh"; chmod +x "$tmp/gbin/gh"
export PATH="$tmp/gbin:$PATH" GH_LOG="$tmp/gh.log" GH_STATE="$tmp/state"
: > "$GH_LOG"
printf '{"at":"%s","platform":"github","name":"acme/web#3","result":"failed","detail":"conflict"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$DEPLOYS_JOURNAL"
n() { cli failing --json | jq -r .failing; }
calls() { grep -c "pr view" "$GH_LOG"; }
echo OPEN > "$GH_STATE"
expect "an open pull request fails" "$(n)" "1"
expect "the second run asks GitHub nothing" "$(n):$(calls)" "1:1"
echo MERGED > "$GH_STATE"
expect "after the time GitHub is asked again" "$(DEPLOYS_FAILING_PR_TTL=0 n):$(calls)" "0:2"
rm "$GH_STATE"
expect "merged is kept for good" "$(DEPLOYS_FAILING_PR_TTL=0 n):$(calls)" "0:2"
rm "$DEPLOYS_CONFIG/failing-prs.json"; : > "$GH_LOG"
expect "no answer keeps the row and is not asked again at once" "$(n):$(n):$(calls)" "1:1:1"
exit "$fails"
