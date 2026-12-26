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
wt() { rm -f "$DEPLOYS_CONFIG/perf/wtdeps-last"; wt1; }   # as if a session file had changed
wt1() { bash -c '. lib/x-worktree-deps.sh; PERF_DIR="$DEPLOYS_CONFIG/perf"; PERF_CONF="$DEPLOYS_CONFIG/perf.json"; wtdeps_tick'; }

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
git -C "$W" worktree add -q -b w-e "$W/.claude/worktrees/e" 2>/dev/null
wt1; expect "wtdeps tick: no session file changed, no look" "$([ -e "$W/.claude/worktrees/e/node_modules" ] && echo made || echo none)" none
touch "$tmp/sessions/4242.json"; sleep 1; touch "$tmp/sessions/4242.json"
wt1; expect "wtdeps tick: a session file changed, new worktree cloned" "$([ -e "$W/.claude/worktrees/e/node_modules" ] && echo made || echo none)" made
rm -rf "$W/.claude/worktrees/a/node_modules"
wt; expect "wtdeps tick: a worktree is looked at once" "$(wc -l < "$tmp/calls" | tr -d ' ')" 2
# The main checkout without node_modules: tried again later, cloned once it has them.
git -C "$W" worktree add -q -b w-d "$W/.claude/worktrees/d" 2>/dev/null; mv "$W/node_modules" "$tmp/nm"
wt; expect "wtdeps tick: main checkout has no node_modules yet" "$([ -e "$W/.claude/worktrees/d/node_modules" ] && echo made || echo none)" none
mv "$tmp/nm" "$W/node_modules"; wt
expect "wtdeps tick: cloned once the main checkout has them" "$([ -e "$W/.claude/worktrees/d/node_modules/pkg/index.js" ] && echo made || echo none)" made
DEPLOYS_WTDEPS_OS=Linux wt; expect "wtdeps tick: nothing off macOS" "$(wc -l < "$tmp/calls" | tr -d ' ')" 3
unset DEPLOYS_WTDEPS_OS DEPLOYS_WTDEPS_CP

# --- perf maint: the weekly upkeep ---
mkdir -p "$tmp/mbin" "$tmp/fxm"; : > "$tmp/mcalls"
for t in docker pnpm npm uv brew xcrun tmutil; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/mcalls"\n[ "$1" != info ] || exit 0\n' "$t" "$tmp" > "$tmp/mbin/$t"; chmod +x "$tmp/mbin/$t"
done
# docker with images: two pulled (one a container uses), one built here (no RepoDigest), one pulled and new
cat >> "$tmp/mbin/docker" <<'SH'
case "$1 $2" in
  "ps -aq") echo c1 ;;
  "inspect --format") echo sha256:used ;;
  "image ls") printf 'sha256:old\nsha256:used\nsha256:built\nsha256:new\n' ;;
  "image inspect") printf 'sha256:old|2020-01-01T00:00:00.5Z|1|redis:7\nsha256:used|2020-01-01T00:00:00Z|1|postgres:16\nsha256:built|2020-01-01T00:00:00Z|0|acme-api:dev\nsha256:new|2999-01-01T00:00:00Z|1|nginx:latest\n' ;;
esac
SH
printf '#!/bin/bash\nexit 0\n' > "$tmp/mbin/taskpolicy"; chmod +x "$tmp/mbin/taskpolicy"
printf '1\n80\n17179869184\n8\n{ 0.50 0.40 0.30 }\ntotal = 1024.00M  used = 0.00M  free = 1024.00M  (encrypted)\n' > "$tmp/fxm/sysctl"
printf 'Mach Virtual Memory Statistics: (page size of 16384 bytes)\nSwapouts: 0.\n' > "$tmp/fxm/vm_stat"
printf '  900     1  1000 /Applications/OrbStack.app/Contents/MacOS/OrbStack\n  901     1  9000 /Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper vmgr\n' > "$tmp/fxm/ps"
mp() { env PATH="$tmp/mbin:$PATH" DEPLOYS_PERF_FIXTURE="$tmp/fxm" DEPLOYS_DOCKER_BIN="$tmp/mbin/docker" bash ./deploys "$@"; }
head -c 1100000 /dev/zero > "$DEPLOYS_CONFIG/perf/clean.log"; mkdir -p "$DEPLOYS_CONFIG/disk"; head -c 2000000 /dev/zero > "$DEPLOYS_CONFIG/disk/map.log"
echo small > "$DEPLOYS_CONFIG/disk/free.log"
plan="$(mp perf maint --json)"
expect "perf maint: plan without --yes, nothing run" "$(jq -c '[.plan[].id]' <<<"$plan") $(wc -l < "$tmp/mcalls" | tr -d ' ')" '["logs","docker","xcode","pnpm","npm","uv","brew","backup"] 0'
expect "perf maint: OrbStack is named" "$(jq -r '.plan[] | select(.id == "docker") | .what' <<<"$plan" | grep -c '^OrbStack')" 1
r="$(mp perf maint --yes --json)"
expect "perf maint: every step ok" "$(jq -c '[.steps[] | select(.ok) | .id] | length' <<<"$r")" 8
expect "perf maint: logs over 1 MB rotated, small ones stay" "$([ -f "$DEPLOYS_CONFIG/disk/map.log.1" ] && echo r)$([ -f "$DEPLOYS_CONFIG/perf/clean.log.1" ] && echo r)$([ -f "$DEPLOYS_CONFIG/disk/free.log.1" ] && echo r)" rr
expect "perf maint: build cache older than 7 days" "$(grep -c 'docker builder prune -f --filter until=168h' "$tmp/mcalls")" 1
expect "perf maint: only old, unused images from a registry go" "$(grep -E '^docker rmi|image prune -a' "$tmp/mcalls")" "docker rmi redis:7"
expect "perf maint: never containers or volumes" "$(grep -Ec 'docker (container|volume|system) ' "$tmp/mcalls")" 0
expect "perf maint: npm verify, not clean" "$(grep -c '^npm cache verify' "$tmp/mcalls") $(grep -c '^npm cache clean' "$tmp/mcalls")" "1 0"
expect "perf maint: uv prune, not clean" "$(grep '^uv ' "$tmp/mcalls")" "uv cache prune"
expect "perf maint: result kept, lock gone" "$(jq -r '.steps | length' "$DEPLOYS_CONFIG/perf/maint.json") $([ -d "$DEPLOYS_CONFIG/perf/maint.lock" ] && echo locked || echo free)" "8 free"
: > "$tmp/mcalls"
printf '  900     1  1000 /usr/sbin/cfprefsd agent\n' > "$tmp/fxm/ps"
expect "perf maint: no docker step while no engine runs" "$(mp perf maint --json | jq -r '[.plan[].id] | index("docker")')" null
echo '{"maintenance":{"dockerImageDays":100000}}' > "$DEPLOYS_CONFIG/perf.json"; : > "$tmp/mcalls"
printf '  901     1  9000 /Applications/Docker.app/Contents/MacOS/com.docker.backend\n' > "$tmp/fxm/ps"
mp perf maint --yes >/dev/null
expect "perf maint: dockerImageDays" "$(grep -c '^docker image ls' "$tmp/mcalls") $(grep -c '^docker rmi' "$tmp/mcalls")" "1 0"
# A hung engine: docker ignores SIGALRM, and its buildx helper keeps the output open. The upkeep still ends.
cp "$tmp/mbin/docker" "$tmp/docker.ok"
printf '#!/bin/bash\ncase "$1 $2" in "builder prune") trap "" ALRM; sleep 30 & wait ;; "info --format") exit 0 ;; esac\nexit 0\n' > "$tmp/mbin/docker"
s=$SECONDS; r="$(DEPLOYS_DOCKER_PRUNE_SECS=2 mp perf maint --yes --json)"
expect "perf maint: a hung prune is stopped, the step failed, the lock is free" "$([ $((SECONDS - s)) -lt 20 ] && echo quick) $(jq -r '.steps[] | select(.id == "docker") | .ok' <<<"$r") $([ -d "$DEPLOYS_CONFIG/perf/maint.lock" ] && echo locked || echo free)" "quick false free"
s=$SECONDS; out="$(DEPLOYS_DOCKER_PRUNE_SECS=2 bash -c '. lib/clean.sh; CONFIG_DIR="$DEPLOYS_CONFIG"; DEPLOYS_DOCKER_BIN="$1" clean_docker' _ "$tmp/mbin/docker")"
expect "clean: a hung prune is stopped and said so" "$([ $((SECONDS - s)) -lt 20 ] && echo quick) $(grep -c 'Docker build cache: no answer in time' <<<"$out")" "quick 1"
cp "$tmp/docker.ok" "$tmp/mbin/docker"

# backup: node_modules and build folders of the clean roots and of session repos (the session in worktree b of $W), not inside one another
: > "$tmp/mcalls"
B="$tmp/code"; mkdir -p "$B/one/node_modules/x/node_modules" "$B/one/.next" "$B/one/src" "$B/two/apps/web/.turbo"
echo "{\"roots\":[\"$B\"]}" > "$DEPLOYS_CONFIG/clean.json"
mp perf maint --yes >/dev/null
expect "perf maint backup: node_modules, .next, .turbo left out, nested not" "$(grep '^tmutil addexclusion' "$tmp/mcalls" | cut -d' ' -f3 | sed "s|^/private/var/|/var/|;s|^$B/||" | sort | tr '\n' ' ')" "$W/.claude/worktrees/c/node_modules $W/.claude/worktrees/d/node_modules $W/.claude/worktrees/e/node_modules $W/node_modules one/.next one/node_modules two/apps/web/.turbo "
printf '#!/bin/bash\necho "tmutil $*" >> "%s/mcalls"\n[ "$1" != isexcluded ] || echo "[Excluded]    $2"\n' "$tmp" > "$tmp/mbin/tmutil"
: > "$tmp/mcalls"; mp perf maint --yes >/dev/null
expect "perf maint backup: already left out, not again" "$(grep -c '^tmutil addexclusion' "$tmp/mcalls")" 0
rm -f "$DEPLOYS_CONFIG/clean.json"

# claude: Claude Code's leftovers older than 30 days, never those of a running session
C="$HOME/.claude"; mkdir -p "$C/debug" "$C/todos" "$C/shell-snapshots" "$C/file-history/old-sess" "$C/file-history/s1" "$C/file-history/mixed"
old() {  # 40 days ago: BSD touch (macOS) takes no -d @epoch
  local at; at=$(( $(date +%s) - 40 * 86400 ))
  touch -d "@$at" "$@" 2>/dev/null || touch -t "$(date -r "$at" +%Y%m%d%H%M)" "$@"
}
echo x > "$C/debug/old-sess.txt"; echo x > "$C/debug/s1.txt"; echo x > "$C/debug/new.txt"
echo x > "$C/todos/old-sess-agent-old-sess.json"; echo x > "$C/shell-snapshots/snapshot-zsh-1.sh"
echo x > "$C/file-history/old-sess/a@v1"; echo x > "$C/file-history/s1/a@v1"; echo x > "$C/file-history/mixed/a@v1"; echo x > "$C/file-history/mixed/b@v2"
old "$C/debug/old-sess.txt" "$C/debug/s1.txt" "$C/todos/old-sess-agent-old-sess.json" "$C/shell-snapshots/snapshot-zsh-1.sh" \
    "$C/file-history/old-sess/a@v1" "$C/file-history/old-sess" "$C/file-history/s1/a@v1" "$C/file-history/s1" "$C/file-history/mixed/a@v1" "$C/file-history/mixed"
mp perf maint --yes >/dev/null
left="$(cd "$C" && find debug todos shell-snapshots file-history -mindepth 1 | sort | tr '\n' ' ')"
expect "perf maint claude: old leftovers go; a running session's, new ones and a folder with a new file stay" "$left" "debug/new.txt debug/s1.txt file-history/mixed file-history/mixed/a@v1 file-history/mixed/b@v2 file-history/s1 file-history/s1/a@v1 "

# due: weekly, green, enabled
due() { env DEPLOYS_PERF_NOW="$1" bash -c '. lib/perf.sh; . lib/perfmaint.sh; PERF_DIR="$DEPLOYS_CONFIG/perf"; rm -f "$PERF_DIR/last-maint-check"; perf_maint_due && echo due || echo not'; }
t0="$(jq -r .time "$DEPLOYS_CONFIG/perf/maint.json")"
echo '{"level":"green"}' > "$DEPLOYS_CONFIG/perf/status.json"
expect "perf maint due: not within a week" "$(due $((t0 + 86400)))" not
expect "perf maint due: after a week" "$(due $((t0 + 8 * 86400)))" due
echo '{"level":"yellow"}' > "$DEPLOYS_CONFIG/perf/status.json"
expect "perf maint due: not while the Mac is busy" "$(due $((t0 + 8 * 86400)))" not
echo '{"level":"green"}' > "$DEPLOYS_CONFIG/perf/status.json"; echo '{"maintenance":{"enabled":false}}' > "$DEPLOYS_CONFIG/perf.json"
expect "perf maint due: off" "$(due $((t0 + 8 * 86400)))" not
rm -f "$DEPLOYS_CONFIG/perf.json"

# disk_detach (the automatic disk free and report): at background priority
mkdir -p "$tmp/tp"; printf '#!/bin/bash\necho "taskpolicy $*" > "%s/tp/called"\nshift\nexec "$@"\n' "$tmp" > "$tmp/tp/taskpolicy"; chmod +x "$tmp/tp/taskpolicy"
printf '#!/bin/bash\necho "ran $*" > "%s/tp/ran"\n' "$tmp" > "$tmp/tp/self"
env PATH="$tmp/tp:$PATH" SELF="$tmp/tp/self" bash -c '. lib/disk.sh 2>/dev/null; disk_detach /dev/null disk free --yes --auto; wait'
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$tmp/tp/ran" ] && break; sleep 0.2; done
expect "disk_detach: under taskpolicy -b" "$(cut -d' ' -f1-2 "$tmp/tp/called" 2>/dev/null) / $(cat "$tmp/tp/ran" 2>/dev/null)" "taskpolicy -b / ran disk free --yes --auto"

[ "$fails" = 0 ] && echo "perf-maint: all passed" || { echo "perf-maint: $fails failed"; exit 1; }
