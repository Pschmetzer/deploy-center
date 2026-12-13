#!/bin/bash
# deploys codex fix <n> (lib/x-codex.sh): a finding of the newest bug scan goes to the autofix routine through the same
# masking (af_mask) and fire (af_fire) as a failed build. A fake curl answers for the routine API; no network.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_ROUTINE_API="http://routines.test" DEPLOYS_ROUTINE_TOKEN="sk-ant-oat01-TESTTOKEN" CALLS="$tmp/calls"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG/codex"
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
echo "argv $*" >> "$CALLS"; sed 's/^/stdin /' >> "$CALLS"
prev=""; for a in "$@"; do [ "$prev" != --data ] || sed 's/^/body /' "${a#@}" >> "$CALLS"; prev="$a"; done
case "${CODE:-200}" in
  200) printf '%s\n200' '{"type":"routine_fire","claude_code_session_url":"https://claude.ai/code/session_x"}' ;;
  *) printf '%s\n%s' '{"error":{"type":"x"}}' "$CODE" ;;
esac
CURL
chmod +x "$tmp/bin/curl"; export PATH="$tmp/bin:$PATH"

# A made-up checkout whose origin is on GitHub, and one on another host.
g() { git -c init.defaultBranch=main -c core.hooksPath=/dev/null -c user.name=t -c user.email=t@example.invalid "$@"; }
for r in shop wiki; do
  g init -q "$tmp/roots/$r"; echo x > "$tmp/roots/$r/a.js"; g -C "$tmp/roots/$r" add a.js; g -C "$tmp/roots/$r" commit -qm one
  g -C "$tmp/roots/$r" update-ref refs/remotes/origin/main HEAD
done
g -C "$tmp/roots/shop" remote add origin https://github.com/acme-test/shop.git
g -C "$tmp/roots/wiki" remote add origin https://git.example.invalid/acme-test/wiki.git
sha="$(g -C "$tmp/roots/shop" rev-parse HEAD)"
jq -n --arg s "$tmp/roots/shop" --arg w "$tmp/roots/wiki" --arg sha "$sha" '{at:"2026-01-02T06:00:00Z", dryRun:false, findings:4, repos:[
  {repo:"shop", path:$s, status:"scanned", from:null, to:$sha, findings:[
    {severity:"low", file:"a.js", line:3, title:"off by one near sk-ant-api03-BBBBBBBBBBBBBBBBBBBB", detail:"the loop stops early"},
    {severity:"high", file:"b.js", line:9, title:"null deref", detail:"crashes when the cart is empty; the test key is sk-ant-api03-AAAAAAAAAAAAAAAAAAAA"}]},
  {repo:"docs", path:"/nowhere", status:"unchanged", findings:[]},
  {repo:"wiki", path:$w, status:"scanned", from:null, to:$sha, findings:[{severity:"medium", file:"a.js", line:1, title:"t", detail:"d"}]},
  {repo:"gone", path:"/nowhere/gone", status:"scanned", from:null, to:$sha, findings:[{severity:"low", file:"a.js", line:1, title:"t", detail:"d"}]}]}' \
  > "$DEPLOYS_CONFIG/codex/2026-01-02-060000.json"

t="$(cli codex last)"
has "last: numbered, high first" "$t" "#1 [high] b.js:9  null deref"
has "last: the low one is #2" "$t" "#2 [low] a.js:3  off by one"
expect "last --repo --severity: narrowed, the numbers kept" "$(cli codex last --json --repo wiki --severity medium | jq -c '[.repos[] | (.findings // [])[] | .n]')" '[3]'
has "last --severity in text: the number kept" "$(cli codex last --severity low)" "#2 [low]"
cli codex last --severity urgent >/dev/null 2>&1; expect "last: an unknown severity is usage" "$?" "2"
has "last: the next repo goes on counting" "$t" "#3 [medium]"
has "last: how to fix one" "$t" "deploys codex fix <n>"
expect "last --json: the numbers" "$(cli codex last --json | jq -c '[.repos[] | (.findings // [])[] | .n]')" '[1,2,3,4]'

cli codex fix >/dev/null 2>&1; expect "fix without a number: usage" "$?" "2"
cli codex fix abc >/dev/null 2>&1; expect "fix with a word: usage" "$?" "2"
cli codex fix 9 >/dev/null 2>&1; expect "fix: a number that is not there" "$?" "1"
has "fix: says where the numbers are" "$(cli codex fix 9 2>&1)" "deploys codex last"

p="$(cli codex fix 1 --preview)"; expect "preview exits 0" "$?" "0"
has "preview: a codex finding" "$p" "kind: codex finding"
has "preview: the GitHub repo" "$p" "repo: acme-test/shop"
has "preview: the branch and commit" "$p" "branch: main"
has "preview: the commit" "$p" "commit: $sha"
has "preview: its own fix branch" "$p" "fix branch: claude/autofix-shop-${sha:0:7}-codex1"
has "preview: the finding" "$p" "title: null deref"
has "preview: a key in the detail is masked" "$p" "[masked]"
case "$p" in *AAAAAAAAAAAAAAAAAAAA*) fail "preview: the key is gone" "it is there" ;; *) ok "preview: the key is gone" ;; esac
has "preview: nothing sent" "$p" "Nothing was sent"
expect "preview: no call" "$([ -f "$CALLS" ] && echo called || echo none)" "none"
expect "preview --json" "$(cli codex fix 1 --preview --json | jq -c '[.n, .sent, (.text | test("kind: codex finding"))]')" '[1,false,true]'

cli codex fix 1 >/dev/null 2>&1; expect "no routine set: exit 5" "$?" "5"
has "no routine set: how to set one" "$(cli codex fix 1 2>&1)" "deploys autofix routine"
expect "no routine set: no call" "$([ -f "$CALLS" ] && echo called || echo none)" "none"
cli autofix routine trig_test123 >/dev/null

o="$(cli codex fix 1)"; expect "fix: exits 0" "$?" "0"
has "fix: says a session opens a PR" "$o" "went to the autofix routine"
has "fix: the session link" "$o" "https://claude.ai/code/session_x"
has "fix: the routine's fire address" "$(grep '^argv' "$CALLS")" "http://routines.test/trig_test123/fire"
case "$(grep '^argv' "$CALLS")" in *TESTTOKEN*) fail "fix: no token on the command line" "it is there" ;; *) ok "fix: no token on the command line" ;; esac
sent="$(grep '^body' "$CALLS")"
has "fix: the finding went out" "$sent" "kind: codex finding"
case "$sent" in *AAAAAAAAAAAAAAAAAAAA*) fail "fix: the key did not go out" "it did" ;; *) ok "fix: the key did not go out" ;; esac
expect "fix: recorded" "$(jq -c '.fixes[-1] | [.n, .repo, .github, .status, .session]' "$DEPLOYS_CONFIG/codex-fixes.json")" '[1,"shop","acme-test/shop","fired","https://claude.ai/code/session_x"]'
expect "fix: the autofix state is not touched" "$([ -f "$DEPLOYS_CONFIG/autofix.json" ] && echo touched || echo untouched)" "untouched"

rm -f "$CALLS"
o="$(CODE=500 cli codex fix 2 2>&1)"; expect "a refused fire: exit 1" "$?" "1"
has "a refused fire: says so" "$o" "HTTP 500"
expect "a refused fire: recorded as failed" "$(jq -c '[(.fixes | length), .fixes[-1].status, .fixes[-1].n]' "$DEPLOYS_CONFIG/codex-fixes.json")" '[2,"failed",2]'
expect "no limit: the same finding again" "$(cli codex fix 1 --json | jq -r .status)" "fired"
o="$(DEPLOYS_NOTIFY=1 DEPLOYS_NOTIFY_CMD="cat > $tmp/note" cli codex fix 2 2>&1; cat "$tmp/note")"
has "the notification names the finding" "$o" "Codex finding 2"
case "$o$(cat "$DEPLOYS_CONFIG/codex-fixes.json")" in *BBBBBBBBBBBBBBBBBBBB*) fail "a key in the title reaches neither the notification nor the record" "it does" ;;
  *) ok "a key in the title reaches neither the notification nor the record" ;; esac
before="$(jq '.fixes | length' "$DEPLOYS_CONFIG/codex-fixes.json")"
cli codex fix 1 >/dev/null 2>&1 & cli codex fix 2 >/dev/null 2>&1 & cli codex fix 1 >/dev/null 2>&1 & wait
expect "three fixes at once: all three recorded" "$(jq '.fixes | length' "$DEPLOYS_CONFIG/codex-fixes.json")" "$((before + 3))"

has "another host: GitHub only" "$(cli codex fix 3 2>&1)" "GitHub repos only"
has "a checkout that is gone" "$(cli codex fix 4 2>&1)" "is not there any more"
DEPLOYS_READONLY=1 cli codex fix 1 >/dev/null 2>&1; expect "observer mode: refused" "$?" "1"
has "the routine prompt knows a codex finding" "$(cli autofix prompt)" "kind: codex finding"
exit "$fails"
