#!/bin/bash
# A start that fails without a clear "no" says it may have gone through; a refusal does not.
# Run: bash tests/providers/unsure-start.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
expect() { [ "$2" = "$3" ] && echo "ok   $1" || { echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); }; }
# shellcheck source=../../lib/standalone.sh
. ./lib/standalone.sh
call() { echo "$1" >&2; return 1; }
for m in "X POST -> HTTP 000 (no answer: network or timeout)" "X POST -> HTTP 502" "AWS start-job failed: Read timed out"; do
  expect "unsure: $m" "$(start_post call "$m" 2>&1 | grep -c 'may have started anyway')" 1
done
for m in "X POST -> HTTP 401" "X POST -> HTTP 429 (rate limit)"; do
  expect "refused: $m" "$(start_post call "$m" 2>&1 | grep -c 'may have started anyway')" 0
done
expect "success: output and exit pass through" "$(start_post printf ok)|$?" "ok|0"
# The lock of a start that may have gone through stays; one that was refused is dropped. $lock is what start_post reads.
d="$(mktemp -d)"; export TMPDIR="$d/shared-tmp"; mkdir -p "$TMPDIR"; echo keep > "$d/victim"
ln -s "$d/victim" "$TMPDIR/deploys-unclear.$$"   # planted in a shared /tmp: never written through
lock="$d/web"; : > "$lock"; start_post call "X POST -> HTTP 000 (no answer)" >/dev/null 2>&1 || start_unlock "$lock"
expect "unsure start: the lock stays" "$([ -e "$lock" ] && echo kept || echo gone)" kept
expect "unsure start: a link planted in /tmp is not written through" "$(cat "$d/victim")" keep
expect "unsure start: no marker is left behind" "$([ -e "$lock.unclear" ] && echo left || echo none)" none
lock="$d/api"; : > "$lock"; start_post call "X POST -> HTTP 401" >/dev/null 2>&1 || start_unlock "$lock"
expect "refused start: the lock goes" "$([ -e "$lock" ] && echo kept || echo gone)" gone
# A marker left by an unclear start that never reached start_unlock: not another project's, and gone at the next request.
lock="$d/web"; start_post call "X POST -> HTTP 502" >/dev/null 2>&1
lock="$d/api"; : > "$lock"; start_post call "X POST -> HTTP 401" >/dev/null 2>&1 || start_unlock "$lock"
expect "a leftover marker does not hold another project's lock" "$([ -e "$lock" ] && echo kept || echo gone)" gone
lock="$d/web"; start_post call "X POST -> HTTP 401" >/dev/null 2>&1 || start_unlock "$lock"
expect "a leftover marker does not hold a later refused start" "$([ -e "$lock" ] && echo kept || echo gone)" gone
rm -rf "$d"
echo
[ "$fails" = 0 ] && echo "All unsure-start tests passed." || { echo "$fails failed."; exit 1; }
