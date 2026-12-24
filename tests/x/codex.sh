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
# The usage limit ends the scan: the repos after it are not tried, the message is whole, the state stays.
g clone -q "$tmp/origin.git" "$tmp/roots/zoo" 2>/dev/null; g init -q "$tmp/roots/bare"
cat > "$tmp/limit" <<'SH'
#!/bin/bash
cat >/dev/null; echo x >> "$FAKE_DIR/limited"
echo "ERROR: You've hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again at 7:00 PM." >&2; exit 1
SH
chmod +x "$tmp/limit"; o="$(DEPLOYS_CODEX="$tmp/limit" cli codex --full --json)"
expect "limit: one call, the rest waits" "$(wc -l < "$tmp/limited" | tr -d ' ')$(jq -c '[.waiting, (.repos | length)]' <<<"$o")" '1[2,1]'
has "limit: the message from its start" "$(jq -r '.repos[0].error' <<<"$o")" "exited 1: You've hit your usage limit"
expect "no origin: said once, no error" "$(cli codex --only bare --json | jq -r '.repos[0].status')" "no origin"
rm -rf "$tmp/roots/zoo" "$tmp/roots/bare"
# One scan at a time; every repo saved as soon as it is done.
mkdir -p "$DEPLOYS_CONFIG/locks/codex-scan"; echo $$ > "$DEPLOYS_CONFIG/locks/codex-scan/pid"
has "a second scan does not start" "$(cli codex 2>&1)" "already running"; rm -rf "$DEPLOYS_CONFIG/locks/codex-scan"
cat > "$tmp/slow" <<'SH'
#!/bin/bash
n="$(cat "$FAKE_DIR/slown" 2>/dev/null || echo 0)"; echo $((n + 1)) > "$FAKE_DIR/slown"; cat >/dev/null
[ "$n" = 0 ] || sleep 30
while [ $# -gt 0 ]; do [ "$1" != --output-last-message ] || out="$2"; shift; done; echo '{"findings":[]}' > "$out"
SH
chmod +x "$tmp/slow"; g clone -q "$tmp/origin.git" "$tmp/roots/zoo" 2>/dev/null; rm -f "$DEPLOYS_CONFIG/codex-state.json" "$DEPLOYS_CONFIG"/codex/2*.json
DEPLOYS_CODEX="$tmp/slow" cli codex --json >/dev/null 2>&1 & p=$!
i=0; while [ "$i" -lt 100 ] && [ "$(cat "$tmp/slown" 2>/dev/null)" != 2 ]; do sleep 0.2; i=$((i + 1)); done
expect "progress says which repo" "$(jq -c '[.done, .total, .repo]' "$DEPLOYS_CONFIG/codex/progress.json")" '[1,2,"zoo"]'
expect "cut off in the second repo: the first is saved" "$(jq -c '[.repos[].status]' "$DEPLOYS_CONFIG"/codex/2*.json)$(jq length "$DEPLOYS_CONFIG/codex-state.json")" '["scanned"]1'
pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; rm -rf "$tmp/roots/zoo" "$DEPLOYS_CONFIG/locks/codex-scan"
DEPLOYS_CODEX="$tmp/nope" DEPLOYS_NOTIFY=1 DEPLOYS_NOTIFY_CMD="cat > $tmp/note2" cli codex --scheduled >/dev/null 2>&1
has "scheduled without codex: a notification" "$(cat "$tmp/note2" 2>/dev/null)" "did not run"
has "deploys jobs lists it" "$(cli jobs 2>/dev/null)" "codex"
expect "--full: whole tree again" "$(cli codex --full --json | jq -c '.repos[0].from')" "null"
cli codex --only nothere >/dev/null 2>&1; expect "--only an unknown repo: an error" "$?" "1"
expect "schedule status" "$(cli codex schedule status --json | jq -c .codex)" "true"
# A big first scan in parts: a part that fails keeps the finished ones; the next scan reads only the missing parts.
rm -rf "$tmp/roots/zoo" "$DEPLOYS_CONFIG/locks/codex-scan"; rm -f "$DEPLOYS_CONFIG/codex-state.json" "$DEPLOYS_CONFIG/codex-parts"/* 2>/dev/null
g clone -q "$tmp/origin.git" "$tmp/roots/big" 2>/dev/null
mkdir -p "$tmp/roots/big/aa" "$tmp/roots/big/bb"; echo 1 > "$tmp/roots/big/aa/f.py"; echo 1 > "$tmp/roots/big/bb/f.py"
g -C "$tmp/roots/big" add aa bb; g -C "$tmp/roots/big" commit -qm parts; g -C "$tmp/roots/big" push -q origin HEAD:main 2>/dev/null
for r in app; do mv "$tmp/roots/$r" "$tmp/hold-$r"; done
cat > "$tmp/parts" <<'SH'
#!/bin/bash
out=""; while [ $# -gt 0 ]; do case "$1" in --output-last-message) out="$2"; shift ;; esac; shift; done
p="$(cat)"; echo x >> "$FAKE_DIR/partcalls"
case "$p" in *"only at bb/"*) [ ! -f "$FAKE_DIR/bbfails" ] || { echo "ERROR: You've hit your usage limit." >&2; exit 1; } ;; esac
echo '{"findings":[]}' > "$out"
SH
chmod +x "$tmp/parts"; : > "$tmp/bbfails"; rm -f "$tmp/partcalls"
o="$(DEPLOYS_CODEX_FILES=1 DEPLOYS_CODEX="$tmp/parts" cli codex --json)"
has "part 2 fails: the error names the kept parts" "$(jq -r '.repos[0].error' <<<"$o")" "finished parts are kept"
n1="$(wc -l < "$tmp/partcalls" | tr -d ' ')"
rm -f "$tmp/bbfails"
o="$(DEPLOYS_CODEX_FILES=1 DEPLOYS_CODEX="$tmp/parts" cli codex --json)"
expect "next scan: only the missing parts are read (part aa/ is kept)" "$(( $(wc -l < "$tmp/partcalls" | tr -d ' ') - n1 ))" "2"
expect "next scan: the repo is scanned" "$(jq -r '.repos[0].status' <<<"$o")" "scanned"
expect "done: the saved parts are gone" "$(ls "$DEPLOYS_CONFIG/codex-parts" 2>/dev/null | wc -l | tr -d ' ')" "0"
rm -rf "$tmp/roots/big"; mv "$tmp/hold-app" "$tmp/roots/app"
has "more lists it" "$(cli more)" "codex"
exit "$fails"
