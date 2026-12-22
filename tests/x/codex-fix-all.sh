#!/bin/bash
# deploys codex fix-all (lib/x-codexfixall.sh): open findings pile up over incremental scans, Claude settles them, one PR
# per repo. A fake gh clones a made-up local origin and answers for the PR, a fake claude edits a file and reports.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_SCAN_DIR="$tmp/scan" CALLS="$tmp/calls" DEPLOYS_CODEX="$tmp/none"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG/codex"; : > "$CALLS"
g() { git -c init.defaultBranch=main -c core.hooksPath=/dev/null -c user.name=t -c user.email=t@example.invalid "$@"; }
g init -q --bare "$tmp/origin.git"
g clone -q "$tmp/origin.git" "$tmp/roots/shop" 2>/dev/null
echo 'let cart = null' > "$tmp/roots/shop/a.js"; g -C "$tmp/roots/shop" add a.js; g -C "$tmp/roots/shop" commit -qm one; g -C "$tmp/roots/shop" push -q origin HEAD:main 2>/dev/null
g -C "$tmp/roots/shop" fetch -q origin
g -C "$tmp/roots/shop" remote set-url origin https://github.com/acme-test/shop.git
export ORIGIN="$tmp/origin.git"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
case "$1 $2" in
  "repo clone") git -c core.hooksPath=/dev/null clone -q "$ORIGIN" "$4" ;;
  "api repos/acme-test/shop") echo "${PUSH:-true}" ;;
  "pr create") while [ "$1" != --body-file ]; do shift; done; cp "$2" "$CALLS.body"; echo "https://github.com/acme-test/shop/pull/77" ;;
  "pr view") cat "$CALLS.pr" ;;
  *) exit 1 ;;
esac
GH
cat > "$tmp/bin/claude" <<CL
#!/bin/bash
cat > "$CALLS.payload"; echo run >> "$CALLS.claude"
[ ! -e "$CALLS.hang" ] || sleep 60
[ ! -e "$CALLS.mute" ] || exit 1
if [[ "\$*" == *"Earlier this finding was skipped"* ]] && [ ! -e "$CALLS.decide" ]; then
  printf '%s\n' '{"type":"result","is_error":false,"result":"#1 skipped: the owner has to decide"}'; exit 0
fi
[[ "\$*" == *"Earlier this finding was skipped"* ]] && printf '%s\n' '{"type":"result","is_error":false,"result":"#1 fixed: chose the simple option"}' > "$CALLS.decided"
echo 'let cart = []' > a.js
[ ! -e "$CALLS.key" ] || echo 'k = "sk-ant-api03-ZZZZZZZZZZZZZZZZZZZZ"' > t.js
[ ! -e "$CALLS.decided" ] || { cat "$CALLS.decided"; rm "$CALLS.decided"; exit 0; }
printf '%s\n' '{"type":"result","is_error":false,"result":"Done.\n#1 fixed: the cart starts empty\n- #2 not-a-bug: b is never null\n**#3 skipped**: needs a decision"}'
CL
chmod +x "$tmp/bin/"*; export PATH="$tmp/bin:$PATH"
scan() {  # scan <day> <from or null> <findings JSON>
  jq -n --arg p "$tmp/roots/shop" --arg at "2026-01-$1T06:00:00Z" --argjson f "$2" --argjson x "$3" \
    '{at:$at, dryRun:false, repos:[{repo:"shop", path:$p, status:"scanned", from:$f, to:"abc", findings:$x}]}' > "$DEPLOYS_CONFIG/codex/2026-01-$1-060000.json"
}
one() { jq -nc --arg s "$1" --arg t "$2" '{severity:$s, file:"a.js", line:1, title:$t, detail:"d"}'; }
open() { cli overview --no-prs --json | jq -c '[.repos[].codex.findings[].title]'; }
st() { cli codex fix-all status --json | jq -c "$1"; }
ended() { local i=0; while [ "$i" -lt 300 ] && [ "$(st '.running')" = true ]; do sleep 0.2; i=$((i + 1)); done; }

scan 01 null "[$(one low before-the-full-scan)]"
scan 02 null "[$(one low undecided), $(one high "null cart sk-ant-api03-AAAAAAAAAAAAAAAAAAAA")]"
scan 03 '"abc"' "[$(one medium maybe)]"
expect "open: everything since the last full scan, high first" "$(open)" '["null cart sk-ant-api03-AAAAAAAAAAAAAAAAAAAA","maybe","undecided"]'

expect "no push access: no Claude run" "$(PUSH=false cli codex fix-all --auto >/dev/null; ended; st '[.run.errors[0].error, .run.fixed]'; cat "$CALLS.claude" 2>/dev/null)" '["no push access to acme-test/shop",0]'

o="$(cli codex fix-all)"; expect "starts" "$?" "0"; has "says so" "$o" "Started"
ended
expect "one of each, one PR, and the missing Codex is named" "$(st '[.run.step, .run.fixed, .run.dismissed, .run.skipped, .run.prs, .run.errors[0].repo]')" '["done",1,1,1,["https://github.com/acme-test/shop/pull/77"],"codex"]'
case "$(cat "$CALLS.payload")" in *AAAAAAAAAAAAAAAAAAAA*) fail "the key never reached Claude" "it did" ;; *) ok "the key never reached Claude" ;; esac
has "pushed a branch the overview lists" "$(g -C "$tmp/origin.git" branch --list)" "claude/codexfix-shop-"
case "$(grep "pr create" "$CALLS")" in *autofix*) fail "not taken for a build fix, whose merge may deploy" "branch or title says autofix" ;; *) ok "not taken for a build fix, whose merge may deploy" ;; esac
has "the PR names the fix" "$(cat "$CALLS.body")" "the cart starts empty"
case "$(cat "$CALLS.body")" in *"needs a decision"*) fail "the PR keeps skipped bugs to itself" "it names one" ;; *) ok "the PR keeps skipped bugs to itself" ;; esac
expect "PR open: only the false alarm is settled" "$(open | jq length)" "2"

echo '{"state":"OPEN","mergedAt":null}' > "$CALLS.pr"; n="$(wc -l < "$CALLS.claude")"
cli codex fix-all >/dev/null; ended
expect "a repo with an open fix PR waits" "$(wc -l < "$CALLS.claude")" "$n"
echo '{"state":"MERGED","mergedAt":"2026-01-04T00:00:00Z"}' > "$CALLS.pr"
cli codex fix-all --auto >/dev/null; ended
expect "merged: settled, the skipped one stays" "$(open)" '["undecided"]'
expect "--auto leaves the skipped one alone" "$(wc -l < "$CALLS.claude")" "$n"
scan 05 '"abc"' "[$(one high "null cart sk-ant-api03-AAAAAAAAAAAAAAAAAAAA"), $(one medium maybe)]"
expect "reported again after the merge: open again; a false alarm stays settled" "$(open | jq length)" "2"

touch "$CALLS.mute"; cli codex fix-all --auto >/dev/null; ended
has "no answer from Claude is an error" "$(st '.run.errors')" "Claude gave no answer"
expect "and settles nothing" "$(open | jq length)" "2"
rm "$CALLS.mute"

touch "$CALLS.hang"; cli codex fix-all --auto >/dev/null
i=0; while [ "$i" -lt 100 ] && [ "$(wc -l < "$CALLS.claude")" -lt "$((n + 2))" ]; do sleep 0.2; i=$((i + 1)); done
expect "running" "$(st '[.running, .run.step, .run.repo]')" '[true,"fix","shop"]'
has "stop" "$(cli codex fix-all stop)" "Stopped"; ended
expect "stopped: marked so, no checkout left" "$(st '[.running, .run.step]')$(ls "$DEPLOYS_SCAN_DIR/work")" '[false,"stopped"]'

# Nothing stays lying around: what pass 1 skipped is tried again with the decision made; a key-like file is left out alone.
rm -f "$DEPLOYS_CONFIG/codex-fixall.json" "$CALLS.mute" "$CALLS.hang"; echo '{"state":"OPEN","mergedAt":null}' > "$CALLS.pr"
touch "$CALLS.decide" "$CALLS.key"; cli codex fix-all >/dev/null; ended
expect "pass 2 settles the skipped one" "$(st '[.run.fixed, .run.dismissed, .run.skipped]')" '[2,1,0]'
files="$(for b in $(g -C "$tmp/origin.git" branch --list 'claude/codexfix-*' | tr -d ' *'); do g -C "$tmp/origin.git" ls-tree -r --name-only "$b"; done | sort -u | tr '\n' ' ')"
expect "the file with a key stays out, the rest goes" "$files" "a.js "
rm "$CALLS.decide" "$CALLS.key"

cli codex fix-all auto on >/dev/null; expect "auto on" "$(st .auto)" "true"
cli codex fix-all auto off >/dev/null; expect "auto off" "$(st .auto)" "false"
cli codex fix-all nonsense >/dev/null 2>&1; expect "a wrong word is a usage error" "$?" "2"
exit "$fails"
