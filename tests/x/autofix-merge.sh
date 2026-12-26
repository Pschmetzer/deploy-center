#!/bin/bash
# deploys autofix merge (lib/autofixmerge.sh): only a followed, green, small fix PR is merged, pinned to the commit that
# was looked at, and only after a yes. No network: gh is a function here.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_LIB=1
# shellcheck source=/dev/null
. ./deploys
set +e
CALLS="$tmp/calls"; : > "$CALLS"
mkdir -p "$DEPLOYS_CONFIG"
echo '{"fires":[{"deployId":"d1","project":"shop","platform":"vercel","repo":"acme/shop","branch":"main","status":"fired","prState":"open","prNumber":7,"at":1}]}' > "$AUTOFIX_STATE"
PR='{}'; FILES='[{"filename":"src/a.ts"}]'; CI=green; REFUSE=""
pr_json() { jq -nc --argjson x "$PR" '{state:"open", draft:false, mergeable:true, additions:3, deletions:1, changed_files:1, head:{ref:"claude/autofix-shop-abc", sha:"0123456789", repo:{full_name:"acme/shop"}}, base:{ref:"main"}} * $x'; }
gh() {
  case "$*" in
    "api -X PUT "*) echo "$*" >> "$CALLS"; [ -z "$REFUSE" ] || { case "$*" in *squash*) echo "Squash merges are not allowed" >&2; return 1 ;; esac; } ;;
    "api repos/acme/shop/pulls/7") pr_json ;;
    *"/pulls/7/files"*) echo "$FILES" ;;
    *) return 1 ;;
  esac
}
ci_of() { echo "{\"state\":\"$CI\",\"reason\":\"test\"}"; }
freeze_check() { :; }
m() { ( af_merge vercel shop "$@" ) 2>&1; }

has "dry run names the PR" "$(m --dry-run)" "Would merge acme/shop#7"
has "without a yes and a terminal nothing happens" "$(m </dev/null 2>/dev/null; m </dev/null)" "Nothing was changed"
expect "nothing was merged so far" "$(wc -l < "$CALLS" | tr -d ' ')" "0"
has "--yes merges" "$(m --yes)" "Merged acme/shop#7."
has "pinned to the commit looked at" "$(cat "$CALLS")" "-f sha=0123456789 -f merge_method=squash"
: > "$CALLS"; REFUSE=1; m --yes >/dev/null; has "a repo without squash merges with a merge commit" "$(tail -n 1 "$CALLS")" "merge_method=merge"; REFUSE=""; : > "$CALLS"
CI=pending; has "running checks refuse" "$(m --yes)" "are not green"; CI=none; has "no checks refuse" "$(m --yes)" "are not green"; CI=green
PR='{"additions":80}'; has "a large change refuses" "$(m --yes)" "changes 81 line(s)"
PR='{"head":{"repo":{"full_name":"evil/shop"}}}'; has "a fork refuses" "$(m --yes)" "in a fork"
PR='{"base":{"ref":"release"}}'; has "another base refuses" "$(m --yes)" "not into main"; PR='{}'
FILES='[{"filename":".github/workflows/x.yml"}]'; has "a workflow refuses" "$(m --yes)" "for you to merge"; FILES='[{"filename":"src/a.ts"}]'
has "a number autofix does not follow refuses" "$(m --pr 9 --yes)" "follows no open pull request"
expect "a number that is none is a usage error" "$(m --pr x >/dev/null; echo $?)" "2"
expect "none of the refusals merged" "$(wc -l < "$CALLS" | tr -d ' ')" "0"
exit "$fails"
