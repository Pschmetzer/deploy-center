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

[ "$fails" -eq 0 ] && echo "all joblock tests passed" || { echo "$fails joblock test(s) failed"; exit 1; }
