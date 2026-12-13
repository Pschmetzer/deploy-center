#!/bin/bash
# deploys codex (lib/x-codex.sh): a made-up repo with an origin, and a fake codex that answers from a file.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
g() { git -c init.defaultBranch=main -c core.hooksPath=/dev/null "$@"; }
mkdir -p "$tmp/roots"
g init -q --bare "$tmp/origin.git"
g clone -q "$tmp/origin.git" "$tmp/roots/app" 2>/dev/null
echo 'a = 1' > "$tmp/roots/app/x.py"; g -C "$tmp/roots/app" add x.py; g -C "$tmp/roots/app" commit -qm one; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null
printf '{"roots":["%s"]}' "$tmp/roots" > "$DEPLOYS_CONFIG/repos.json"

# The fake codex: records its arguments and the prompt, checks it runs outside the checkout, writes the answer to -o.
cat > "$tmp/codex" <<'SH'
#!/bin/bash
out=""; cd_=""; args="$*"
while [ $# -gt 0 ]; do case "$1" in --output-last-message|-o) out="$2"; shift ;; --cd|-C) cd_="$2"; shift ;; esac; shift; done
printf '%s\n' "$args" > "$FAKE_DIR/args"; cat > "$FAKE_DIR/prompt"; printf '%s' "$cd_" > "$FAKE_DIR/cd"
[ -f "$cd_/x.py" ] && echo yes > "$FAKE_DIR/sawtree"
[ -n "${FAKE_FAIL:-}" ] && { echo "not signed in" >&2; exit 1; }
cp "$FAKE_DIR/answer" "$out"
SH
chmod +x "$tmp/codex"; export FAKE_DIR="$tmp" DEPLOYS_CODEX="$tmp/codex"
echo '{"findings":[{"severity":"low","file":"x.py","line":1,"title":"small","detail":"d1"},{"severity":"high","file":"x.py","line":1,"title":"big","detail":"d2"}]}' > "$tmp/answer"

DEPLOYS_CODEX="$tmp/nope" cli codex >/dev/null 2>&1; expect "no codex: exit 3" "$?" "3"
has "no codex: says how to install" "$(DEPLOYS_CODEX="$tmp/nope" cli codex 2>&1)" "npm i -g @openai/codex"
cli codex --bogus >/dev/null 2>&1; expect "an unknown option: usage" "$?" "2"
expect "dry run: would scan the whole tree" "$(cli codex --dry-run --json | jq -c '[.repos[0].status, .repos[0].from, .dryRun]')" '["would scan",null,true]'
expect "dry run: no codex call" "$([ -f "$tmp/args" ] && echo called || echo none)" "none"

o="$(cli codex --json)"; expect "first scan exits 0" "$?" "0"
expect "first scan: two findings, whole tree" "$(jq -c '[.findings, .repos[0].status, .repos[0].from]' <<<"$o")" '[2,"scanned",null]'
has "codex runs read-only" "$(cat "$tmp/args")" "exec --sandbox read-only --ephemeral"
has "codex gets a schema" "$(cat "$tmp/args")" "--output-schema"
has "whole-tree prompt" "$(cat "$tmp/prompt")" "whole repository"
expect "codex saw the tree" "$(cat "$tmp/sawtree")" "yes"
case "$(cat "$tmp/cd")" in "$tmp/roots/app"*) fail "not in the checkout" "$(cat "$tmp/cd")" ;; *) ok "not in the checkout" ;; esac
expect "the temporary worktree is gone" "$(g -C "$tmp/roots/app" worktree list | wc -l | tr -d ' ')" "1"
expect "state saved" "$(jq -r --arg r "$tmp/roots/app" '.[$r].sha | length' "$DEPLOYS_CONFIG/codex-state.json")" "40"
t="$(cli codex last)"
has "last: high comes first" "$(grep -n '\[high\]\|\[low\]' <<<"$t" | head -n 1)" "[high]"
has "last: the line" "$t" "x.py:1  big"

rm -f "$tmp/args"
expect "nothing new: unchanged, no codex call" "$(cli codex --json | jq -r '.repos[0].status')$([ -f "$tmp/args" ] && echo +called)" "unchanged"

old="$(g -C "$tmp/roots/app" rev-parse HEAD)"
echo 'b = 2' >> "$tmp/roots/app/x.py"; g -C "$tmp/roots/app" commit -qam two; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null
echo '{"findings":[]}' > "$tmp/answer"
o="$(cli codex --json)"
expect "new commit: only the diff" "$(jq -r '.repos[0].from' <<<"$o")" "$old"
has "diff prompt" "$(cat "$tmp/prompt")" "git diff $old"
has "no findings: text" "$(cli codex last)" "no bugs found"

echo 'c = 3' >> "$tmp/roots/app/x.py"; g -C "$tmp/roots/app" commit -qam three; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null
before="$(cat "$DEPLOYS_CONFIG/codex-state.json")"
o="$(FAKE_FAIL=1 cli codex --json)"
expect "codex fails: an error line" "$(jq -r '.repos[0].status' <<<"$o")" "error"
has "codex fails: its message" "$(jq -r '.repos[0].error' <<<"$o")" "not signed in"
expect "codex fails: the state stays" "$(cat "$DEPLOYS_CONFIG/codex-state.json")" "$before"
echo 'd = 4' >> "$tmp/roots/app/x.py"; g -C "$tmp/roots/app" commit -qam four; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null
has "codex fails: a notification all the same" "$(FAKE_FAIL=1 DEPLOYS_NOTIFY=1 DEPLOYS_NOTIFY_CMD='cat' cli codex 2>/dev/null; FAKE_FAIL=1 DEPLOYS_NOTIFY=1 DEPLOYS_NOTIFY_CMD="cat > $tmp/note" cli codex >/dev/null 2>&1; cat "$tmp/note")" "1 error(s): app"
DEPLOYS_CODEX="$tmp/nope" DEPLOYS_NOTIFY=1 DEPLOYS_NOTIFY_CMD="cat > $tmp/note2" cli codex --scheduled >/dev/null 2>&1
has "scheduled without codex: a notification" "$(cat "$tmp/note2" 2>/dev/null)" "did not run"
has "deploys jobs lists it" "$(cli jobs 2>/dev/null)" "codex"
expect "--full: whole tree again" "$(cli codex --full --json | jq -c '.repos[0].from')" "null"
cli codex --only nothere >/dev/null 2>&1; expect "--only an unknown repo: an error" "$?" "1"
expect "schedule status" "$(cli codex schedule status --json | jq -c .codex)" "true"
has "more lists it" "$(cli more)" "codex"
exit "$fails"
