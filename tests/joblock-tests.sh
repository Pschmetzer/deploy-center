#!/bin/bash
# Tests for lib/x-joblock.sh: one run of a job at a time, free again when the holder is gone.
# Run: tests/joblock-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. lib/x-joblock.sh
L="$tmp/lock"
rc() { "$@" && echo 0 || echo 1; }

expect "free: taken" "$(rc job_lock "$L")" 0
expect "the pid is kept" "$(cat "$L/pid")" "$$"
expect "held by a living process: refused" "$(rc job_lock "$L")" 1
expect "locked says so" "$(rc job_locked "$L")" 0
touch -t 202001010000 "$L"
expect "older than a day goes, pid alive or not" "$(rc job_lock "$L")" 0
job_unlock "$L"; expect "unlock removes it" "$([ -d "$L" ] && echo there || echo gone)" gone

sleep 0 & dead=$!; wait "$dead"
mkdir "$L"; echo "$dead" > "$L/pid"
expect "a dead holder: taken at once" "$(rc job_lock "$L")" 0
job_unlock "$L"

sleep 30 & other=$!
mkdir "$L"; echo "$other" > "$L/pid"
expect "another living holder: refused" "$(rc job_lock "$L")" 1
job_unlock "$L"; expect "another's lock is not given back by us" "$([ -d "$L" ] && echo there || echo gone)" there
kill "$other" 2>/dev/null; rm -rf "$L"

mkdir "$L"
expect "a fresh folder without a pid: held" "$(rc job_lock "$L")" 1
touch -t 202001010000 "$L"
expect "an old folder without a pid: taken" "$(rc job_lock "$L")" 0
job_unlock "$L"
expect "nothing left over" "$(ls "$tmp")" ""

# --- deploys' own locks: a time limit, the owner's pid, stale ones found (sc_lock, sc_repo_lock, ad_lock, lock_clear_stale) ---
cfg="$tmp/cfg"; mkdir -p "$cfg"
dl() { ( export DEPLOYS_CONFIG="$cfg" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/h" NO_COLOR=1; mkdir -p "$HOME"; . ./deploys 2>/dev/null; set +e; eval "$1" ); }
sleep 0 & dead=$!; wait "$dead"
sleep 60 & alive=$!
mkdir -p "$cfg/locks/scan-state"; echo "$alive" > "$cfg/locks/scan-state/pid"
expect "sc_lock: a living holder is waited for only so long" "$(dl 'DEPLOYS_SCAN_LOCK_WAIT=1; sc_lock 2>/dev/null; echo $?')" "1"
expect "sc_edit: no change without the lock, and it says so" "$(dl 'DEPLOYS_SCAN_LOCK_WAIT=1; sc_edit ".x = 1" 2>&1 >/dev/null | grep -c "could not be updated"; [ -f "$SCAN_STATE" ] && echo written || echo untouched')" $'1\nuntouched'
echo "$dead" > "$cfg/locks/scan-state/pid"
expect "sc_lock: a dead holder loses it at once" "$(dl 'DEPLOYS_SCAN_LOCK_WAIT=1; sc_lock && cat "$CONFIG_DIR/locks/scan-state/pid" | grep -c .')" "1"
rm -rf "$cfg/locks/scan-state"
mkdir -p "$cfg/locks/repo-me-web"; echo "$alive" > "$cfg/locks/repo-me-web/pid"
expect "sc_repo_lock: a time limit too, then 1 and why" "$(dl 'DEPLOYS_REPO_LOCK_WAIT=1; sc_repo_lock me/web 2>&1; echo $?' | tail -c 40 | grep -c 'waited 1s')" "1"
rm -rf "$cfg/locks/repo-me-web"
# ad_lock writes its pid; ad_unlock gives back only its own lock.
expect "ad_lock: the owner file holds the pid" "$(dl 'ad_lock && cat "$CONFIG_DIR/locks/autodeploy/owner" | grep -cx "[0-9][0-9]*"; ad_unlock; [ -d "$CONFIG_DIR/locks/autodeploy" ] && echo there || echo gone')" $'1\ngone'
mkdir -p "$cfg/locks/autodeploy"; echo "$alive" > "$cfg/locks/autodeploy/owner"
expect "ad_unlock: another process's lock stays" "$(dl 'ad_unlock; cat "$CONFIG_DIR/locks/autodeploy/owner"')" "$alive"
echo "$dead" > "$cfg/locks/autodeploy/owner"
expect "ad_lock: the lock of a dead owner is taken at once" "$(dl 'ad_lock && echo got')" "got"
rm -rf "$cfg/locks/autodeploy"
# lock_clear_stale on a folder: a dead owner is stale however young; a living one keeps it until six times the limit.
. lib/locking.sh 2>/dev/null || true
mkdir "$tmp/fl"; echo "$dead" > "$tmp/fl/owner"; lock_clear_stale "$tmp/fl" 300
expect "lock_clear_stale: a young folder lock of a dead owner goes" "$([ -d "$tmp/fl" ] && echo there || echo gone)" "gone"
mkdir "$tmp/fl"; echo "$alive" > "$tmp/fl/owner"; touch -t "$(date -d '@'$(( $(date +%s) - 400 )) +%Y%m%d%H%M.%S 2>/dev/null || date -r $(( $(date +%s) - 400 )) +%Y%m%d%H%M.%S)" "$tmp/fl"; lock_clear_stale "$tmp/fl" 300
expect "lock_clear_stale: a living owner keeps it past the limit" "$([ -d "$tmp/fl" ] && echo there || echo gone)" "there"
touch -t 202001010000 "$tmp/fl"; lock_clear_stale "$tmp/fl" 300
expect "lock_clear_stale: after six times the limit even a living owner's goes" "$([ -d "$tmp/fl" ] && echo there || echo gone)" "gone"
kill "$alive" 2>/dev/null; wait "$alive" 2>/dev/null
rm -rf "$cfg" "$tmp/h"

[ "$fails" -eq 0 ] && echo "all joblock tests passed" || { echo "$fails joblock test(s) failed"; exit 1; }
