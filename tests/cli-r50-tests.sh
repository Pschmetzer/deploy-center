#!/bin/bash
# CLI hardening, part 7 (IDEEN-NEU-2026-12-17 CLI): exit traps with quoting-safe paths, decimal durations, a check that ends at once. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"

# job_unlock through trap_fn: a lock path with an apostrophe and a space is released at exit (it broke the quoting of trap_add).
lk="$tmp/it's a lock"
( export DEPLOYS_LIB=1; . ./deploys; job_lock "$lk" && trap_fn job_unlock "$lk"; exit 0 ) 2>"$tmp/err"
expect "trap_fn job_unlock: a path with ' and a blank is released" "$([ -e "$lk" ] && echo held || echo free)" free
expect "trap_fn job_unlock: no error" "$(cat "$tmp/err")" ""

pd() { ( export DEPLOYS_LIB=1; . ./deploys; perf_dur "$1" ) 2>&1; }
expect "perf_dur: 1.5h" "$(pd 1.5h)" 5400
expect "perf_dur: 0.5m" "$(pd 0.5m)" 30
expect "perf_dur: 90m" "$(pd 90m)" 5400
expect "perf_dur: text is refused" "$(pd abc; echo "rc=$?")" "rc=1"

# prscheck_timed: after the time the group gets TERM and the call returns at once (it slept five seconds before).
t0="$(date +%s)"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; PRSCHECK_TIMEOUT=1 prscheck_timed "$tmp" 'sleep 30' ) 2>&1; echo "rc=$?" )"
t1="$(date +%s)"
case "$out" in *"rc=124"*) ok "prscheck_timed: exit 124 after the time" ;; *) fail "prscheck_timed: exit 124" "$out" ;; esac
[ $((t1 - t0)) -le 4 ] && ok "prscheck_timed: ended within a few seconds ($((t1 - t0)) s)" || fail "prscheck_timed: took too long" "$((t1 - t0)) s"

echo; [ "$fails" = 0 ] && echo "cli r50 tests: all ok" || { echo "cli r50 tests: $fails failed"; exit 1; }
