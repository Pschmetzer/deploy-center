#!/bin/bash
# deploys codex fix <n> with the local autofix engine (lib/x-codex.sh codex_scan_fix_local, lib/autofixlocal.sh): the finding
# becomes a hand-over of kind "codex" and Claude on this Mac fixes it on its own branch. A fake gh clones a made-up local
# origin and records the PR, a fake claude edits a file and reports; no network, no account.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_AUTOFIX_ENGINE=local DEPLOYS_SCAN_DIR="$tmp/scan" CALLS="$tmp/calls"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG/codex"
g() { git -c init.defaultBranch=main -c core.hooksPath=/dev/null -c user.name=t -c user.email=t@example.invalid "$@"; }
g init -q --bare "$tmp/origin.git"
g clone -q "$tmp/origin.git" "$tmp/roots/shop" 2>/dev/null
echo 'let cart = null' > "$tmp/roots/shop/a.js"; g -C "$tmp/roots/shop" add a.js; g -C "$tmp/roots/shop" commit -qm one; g -C "$tmp/roots/shop" push -q origin HEAD:main 2>/dev/null
g -C "$tmp/roots/shop" fetch -q origin
g -C "$tmp/roots/shop" remote set-url origin https://github.com/acme-test/shop.git
sha="$(g -C "$tmp/roots/shop" rev-parse HEAD)"
export ORIGIN="$tmp/origin.git"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
case "$1 $2" in
  "repo clone") git -c core.hooksPath=/dev/null clone -q "$ORIGIN" "$4" ;;
  "pr create") echo "https://github.com/acme-test/shop/pull/77" ;;
  *) exit 1 ;;
esac
GH
# sc_claude passes no environment variable of ours on, so the paths are written into the fake.
cat > "$tmp/bin/claude" <<CL
#!/bin/bash
cat > "$CALLS.payload"; printf '%s\n' "\$*" > "$CALLS.args"
echo 'let cart = []' > a.js
printf '%s\n' '{"type":"result","is_error":false,"result":"Cause: the cart can be null\nFix: start with an empty cart\nVerified: node a.js"}'
CL
chmod +x "$tmp/bin/"*; export PATH="$tmp/bin:$PATH"
jq -n --arg s "$tmp/roots/shop" --arg sha "$sha" '{at:"2026-01-02T06:00:00Z", dryRun:false, findings:1, repos:[
  {repo:"shop", path:$s, status:"scanned", from:null, to:$sha, findings:[
    {severity:"high", file:"a.js", line:1, title:"null deref", detail:"crashes when the cart is empty; key sk-ant-api03-AAAAAAAAAAAAAAAAAAAA"}]}]}' \
  > "$DEPLOYS_CONFIG/codex/2026-01-02-060000.json"

o="$(cli codex fix 1)"; expect "local: exits 0" "$?" "0"
has "local: says Claude on this Mac takes it" "$o" "went to Claude on this Mac"
has "local: names the fix branch" "$o" "claude/autofix-shop-${sha:0:7}-codex1"
expect "local: no routine needed, no fire" "$(grep -c 'routines' "$CALLS" 2>/dev/null || echo 0)" "0"
f() { jq -c "[.fires[] | select(.kind == \"codex\")][0] | $1" "$DEPLOYS_CONFIG/autofix.json"; }
expect "local: a hand-over of kind codex" "$(f '[.platform, .engine, .project, .repo, .finding, .fixBranch]')" "[\"codex\",\"local\",\"shop\",\"acme-test/shop\",1,\"claude/autofix-shop-${sha:0:7}-codex1\"]"
# The run is detached: wait (at most ~30 s) until it says it ended.
i=0; while [ "$i" -lt 150 ] && [ "$(f '.localEnd // empty' 2>/dev/null)" = "" ]; do sleep 0.2; i=$((i + 1)); done
expect "local: the run ended without an error" "$(f '[(.localEnd != null), .error, .prState, .prNumber]')" '[true,null,"open",77]'
has "local: Claude got the finding" "$(cat "$CALLS.payload")" "kind: codex finding"
case "$(cat "$CALLS.payload")" in *AAAAAAAAAAAAAAAAAAAA*) fail "local: the key never reached Claude" "it did" ;; *) ok "local: the key never reached Claude" ;; esac
has "local: Claude's prompt knows a codex finding" "$(cat "$CALLS.args")" "kind: codex finding"
has "local: pushed the fix branch" "$(g -C "$tmp/origin.git" branch --list)" "claude/autofix-shop-${sha:0:7}-codex1"
has "local: the PR on that branch" "$(grep 'pr create' "$CALLS")" "--head claude/autofix-shop-${sha:0:7}-codex1 --base main"
has "local: the PR title is the cause" "$(grep 'pr create' "$CALLS")" "autofix(shop): the cart can be null"
expect "local: recorded in codex-fixes.json" "$(jq -c '.fixes[-1] | [.engine, .status, .n]' "$DEPLOYS_CONFIG/codex-fixes.json")" '["local","fired",1]'
# A codex hand-over counts against no cap of failed builds and is not synced as one: the sync reads the state of its own
# PR (AF_PRSYNC_SEL, lib/autofix.sh), never the list of merged ones that would start a deploy.
: > "$CALLS"; cli autofix sync >/dev/null 2>&1
expect "local: the sync reads only its own PR, not the merged ones of failed builds" "$(grep -o 'api repos/acme-test/shop/pulls.*' "$CALLS")" "api repos/acme-test/shop/pulls/77"
exit "$fails"
