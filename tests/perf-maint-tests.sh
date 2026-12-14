#!/bin/bash
# Tests for what the perf agent maintains on its own (lib/perfclean.sh perf_tick and the helpers it calls): new
# worktrees get node_modules as a clone (lib/x-worktree-deps.sh wtdeps_tick). Made-up folders and a fake cp; nothing
# real is read. Run: bash tests/perf-maint-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG/perf" "$tmp/bin"
wt() { bash -c '. lib/x-worktree-deps.sh; PERF_DIR="$DEPLOYS_CONFIG/perf"; PERF_CONF="$DEPLOYS_CONFIG/perf.json"; wtdeps_tick'; }

# --- wtdeps_tick ---
W="$tmp/src/app"; mkdir -p "$W/node_modules/pkg"; git init -q "$W"
echo '{"lockfileVersion":3}' > "$W/package-lock.json"; printf 'node_modules/\n' > "$W/.gitignore"
echo 'module.exports = 1' > "$W/node_modules/pkg/index.js"
git -C "$W" add package-lock.json .gitignore && git -C "$W" -c user.email=t@t -c user.name=t commit -q -m init
for b in a b c; do git -C "$W" worktree add -q -b "w-$b" "$W/.claude/worktrees/$b" 2>/dev/null; done
echo '{"lockfileVersion":3,"x":1}' > "$W/.claude/worktrees/b/package-lock.json"
mkdir -p "$W/.claude/worktrees/c/node_modules"
printf '#!/bin/bash\necho "cp $*" >> "%s/calls"\n[ "$1 $2" = "-c -R" ] && exec cp -R "$3" "$4"\nexit 1\n' "$tmp" > "$tmp/bin/clonecp"; chmod +x "$tmp/bin/clonecp"
export DEPLOYS_WTDEPS_OS=Darwin DEPLOYS_WTDEPS_CP="$tmp/bin/clonecp" DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions"
mkdir -p "$tmp/sessions"

wt; expect "wtdeps tick: no session, nothing done" "$(cat "$tmp/calls" 2>/dev/null | wc -l | tr -d ' ')" 0
# One session works in worktree b; a, c and b are the repo's worktrees.
printf '{"pid":4242,"sessionId":"s1","cwd":"%s"}' "$W/.claude/worktrees/b" > "$tmp/sessions/4242.json"
echo '{"level":"red"}' > "$DEPLOYS_CONFIG/perf/status.json"
wt; expect "wtdeps tick: not while the Mac is red" "$(cat "$tmp/calls" 2>/dev/null | wc -l | tr -d ' ')" 0
echo '{"level":"green"}' > "$DEPLOYS_CONFIG/perf/status.json"
echo '{"worktreeDeps":false}' > "$DEPLOYS_CONFIG/perf.json"
wt; expect "wtdeps tick: off in perf.json" "$(cat "$tmp/calls" 2>/dev/null | wc -l | tr -d ' ')" 0
rm -f "$DEPLOYS_CONFIG/perf.json"
wt
expect "wtdeps tick: worktree a (same lockfile) cloned" "$(cmp -s "$W/node_modules/pkg/index.js" "$W/.claude/worktrees/a/node_modules/pkg/index.js" && echo same)" same
expect "wtdeps tick: b (other lockfile) and c (has one) left alone" "$([ -e "$W/.claude/worktrees/b/node_modules" ] && echo b)$(ls "$W/.claude/worktrees/c/node_modules" | wc -l | tr -d ' ')" 0
expect "wtdeps tick: one cp, logged" "$(wc -l < "$tmp/calls" | tr -d ' ') $(grep -c 'worktree-deps .*/a: node_modules cloned' "$DEPLOYS_CONFIG/perf/clean.log")" "1 1"
rm -rf "$W/.claude/worktrees/a/node_modules"
wt; expect "wtdeps tick: a worktree is looked at once" "$(wc -l < "$tmp/calls" | tr -d ' ')" 1
# The main checkout without node_modules: tried again later, cloned once it has them.
git -C "$W" worktree add -q -b w-d "$W/.claude/worktrees/d" 2>/dev/null; mv "$W/node_modules" "$tmp/nm"
wt; expect "wtdeps tick: main checkout has no node_modules yet" "$([ -e "$W/.claude/worktrees/d/node_modules" ] && echo made || echo none)" none
mv "$tmp/nm" "$W/node_modules"; wt
expect "wtdeps tick: cloned once the main checkout has them" "$([ -e "$W/.claude/worktrees/d/node_modules/pkg/index.js" ] && echo made || echo none)" made
DEPLOYS_WTDEPS_OS=Linux wt; expect "wtdeps tick: nothing off macOS" "$(wc -l < "$tmp/calls" | tr -d ' ')" 2
unset DEPLOYS_WTDEPS_OS DEPLOYS_WTDEPS_CP

[ "$fails" = 0 ] && echo "perf-maint: all passed" || { echo "perf-maint: $fails failed"; exit 1; }
