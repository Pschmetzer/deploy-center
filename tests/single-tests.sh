#!/bin/bash
# tests/single-tests.sh — lib/x-single.sh: one run of each scheduled agent at a time, and a time limit for each.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
export DEPLOYS_CONFIG="$T/config"; mkdir -p "$DEPLOYS_CONFIG/locks"
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }

. "$ROOT/lib/x-single.sh"   # no SELF here: only the functions
is() { local want="$1"; shift; local got; got="$(single_plan "$@")"; [ "$got" = "$want" ] && ok "plan: $*" || bad "plan: $* gave '$got', not '$want'"; }
is "3600 rescue" repos rescue --auto --yes
is "" repos rescue --auto
is "" repos rescue /some/folder --yes
is "900 idle-archive" idle-archive --yes
is "900 perf-tick" perf tick
is "3600 perf-upkeep" perf tick --upkeep
is "3600 disk-refresh" disk --refresh
is "" disk --refresh --json
is "600 -" changed --json
is "21600 autofix" autofix
is "" autofix status

# A run whose lock a living process holds is skipped, without doing anything.
sleep 30 & holder=$!
mkdir "$DEPLOYS_CONFIG/locks/agent-idle-archive"; echo "$holder" > "$DEPLOYS_CONFIG/locks/agent-idle-archive/pid"
out="$(bash "$ROOT/deploys" idle-archive --yes 2>&1)"; rc=$?
case "$rc:$out" in "0:deploys: idle-archive runs already"*) ok "a second start is skipped" ;; *) bad "second start: rc $rc, $out" ;; esac
out="$(DEPLOYS_CALLER=app bash "$ROOT/deploys" idle-archive --yes 2>&1)"; [ $? = 1 ] && ok "for the app a skipped start is an error" || bad "app skip: $out"
kill "$holder" 2>/dev/null

# A holder that is gone does not block; the run happens and keeps the exit code.
out="$(bash "$ROOT/deploys" idle-archive --yes --bogus 2>&1)"; rc=$?
case "$rc:$out" in 2:*Usage*) ok "a dead holder is taken over; the exit code is the run's" ;; *) bad "takeover: rc $rc, $out" ;; esac

# As launchd starts it (DEPLOYS_LOG_ROTATE): the time limit for scheduled jobs must not start it again into its own lock.
out="$(DEPLOYS_LOG_ROTATE=1 bash "$ROOT/deploys" idle-archive --yes --bogus 2>&1)"; rc=$?
case "$rc:$out" in 2:*Usage*) ok "a scheduled run does not skip itself" ;; *) bad "scheduled run: rc $rc, $out" ;; esac

# A run over its time is ended with its whole tree.
printf '#!/bin/bash\nsleep 30\n' > "$T/slow"; chmod +x "$T/slow"
start=$(date +%s)
( export SELF="$T/slow" CONFIG_DIR="$DEPLOYS_CONFIG"; . "$ROOT/lib/x-joblock.sh"
  eval "$(sed -n '/^limit_run() {$/,/^}$/p' "$ROOT/deploys")"
  DEPLOYS_SINGLE_LIMIT=1 single_guard cloud-move --yes ) >/dev/null 2>&1; rc=$?
[ "$rc" = 124 ] && [ $(( $(date +%s) - start )) -lt 15 ] && ok "a hung run is ended" || bad "time limit: rc $rc"
exit "$fail"
