#!/bin/bash
# CLI hardening, part 9 (IDEEN-NEU-2026-12-17 CLI): one wait for job locks, the perf maint lock. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( export DEPLOYS_LIB=1; . ./deploys; "$@" ); }

# job_lock_wait: free at once; held by a living process: gives up after the time; freed in the meantime: gets it.
d="$tmp/lock1"
expect "job_lock_wait: a free lock is taken" "$(lib job_lock_wait "$d" 2; echo "rc=$?")" "rc=0"
rm -rf "$d"
mkdir "$d"; sleep 30 & holder=$!; echo "$holder" > "$d/pid"
t0="$(date +%s)"; rc=0; lib job_lock_wait "$d" 1 || rc=$?; t1="$(date +%s)"
expect "job_lock_wait: a living holder is waited for, then 1" "$rc" 1
[ $((t1 - t0)) -le 4 ] && ok "job_lock_wait: it waited about the time given ($((t1 - t0)) s)" || fail "job_lock_wait: too long" "$((t1 - t0)) s"
( sleep 1; kill "$holder" ) &
rc=0; lib job_lock_wait "$d" 6 || rc=$?
expect "job_lock_wait: a lock that frees up is taken" "$rc" 0
wait 2>/dev/null

# perf maint: a living holder keeps the lock; a dead one is taken over.
PD="$tmp/perf"; mkdir -p "$PD/maint.lock"; sleep 30 & h2=$!; echo "$h2" > "$PD/maint.lock/pid"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; export PERF_DIR="$PD"; perf_maint_main --yes ) 2>&1 )"
has "perf maint: a living holder is named" "$out" "perf maint runs already (pid $h2)"
kill "$h2" 2>/dev/null; wait "$h2" 2>/dev/null
rm -rf "$PD/maint.lock"; mkdir -p "$PD/maint.lock"; echo 999999 > "$PD/maint.lock/pid"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; export PERF_DIR="$PD"; perf_maint_plan() { :; }; perf_maint_main --yes ) 2>&1 )"
case "$out" in *"runs already"*) fail "perf maint: the lock of a dead run is taken over" "$out" ;; *) ok "perf maint: the lock of a dead run is taken over" ;; esac
expect "perf maint: the lock is gone at the end" "$([ -e "$PD/maint.lock" ] && echo held || echo free)" free

# all_json: a provider that never answers is given up after DEPLOYS_PROVIDER_TIMEOUT and named; the others still count.
printf '#!/bin/bash\ncase "$1" in vercel) sleep 30 ;; *) echo "[{\\"name\\":\\"x\\"}]" ;; esac\n' > "$tmp/fakeself"; chmod +x "$tmp/fakeself"
export RENDER_API_KEY=test   # render counts as set up, on a machine without a keychain too
t0="$(date +%s)"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; export SELF="$tmp/fakeself"; active_providers() { echo vercel; echo render; }; DEPLOYS_PROVIDER_TIMEOUT=1 all_json 2>&1 ) )"
t1="$(date +%s)"
has "all_json: the provider that hangs is named" "$out" "could not read vercel"
has "all_json: the answer of the other one is there" "$out" '"platform": "render"'
[ $((t1 - t0)) -le 6 ] && ok "all_json: it did not wait for the hanging one ($((t1 - t0)) s)" || fail "all_json: waited too long" "$((t1 - t0)) s"
# Without the execute bit (`bash deploys` in a copy that lost it) the providers are still read.
chmod -x "$tmp/fakeself"
# shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
out="$( ( export DEPLOYS_LIB=1; . ./deploys; export SELF="$tmp/fakeself"; DEPLOYS_ONLY_PLATFORM=render; all_json 2>&1 ) )"
has "all_json: a script without the execute bit is read" "$out" '"platform": "render"'

echo; [ "$fails" = 0 ] && echo "cli r52 tests: all ok" || { echo "cli r52 tests: $fails failed"; exit 1; }
