#!/bin/bash
# The lock of `deploys disk` (lib/diskschedule.sh): commands that delete run one at a time. A made-up home, no real tool.
# Run: tests/disk-lock-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" TMPDIR="$tmp/T" DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME/.Trash" "$TMPDIR" "$DEPLOYS_CONFIG/disk"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
# Nothing of the real Mac is measured or asked.
export DEPLOYS_DISK_APPS="$tmp/Applications" DEPLOYS_DISK_LIBRARY="$tmp/Library" DEPLOYS_DOCKER_BIN=/usr/bin/false DEPLOYS_DISK_TIMEOUT=5
export CONFIG_DIR="$DEPLOYS_CONFIG"
. lib/disk.sh; . lib/diskschedule.sh

there() { [ -e "$1" ] && echo held || echo free; }
inside() { there "$DISK_DIR/lock"; }
expect "lock: held while the command runs" "$(disk_locked inside)" held
expect "lock: released after it" "$(there "$DISK_DIR/lock")" free
boom() { exit 7; }
rc=0; disk_locked boom || rc=$?
expect "lock: released when the command exits, its code kept" "$rc $(there "$DISK_DIR/lock")" "7 free"
mkdir "$DISK_DIR/lock"
rc=0; disk_locked inside >/dev/null 2>&1 || rc=$?
expect "lock: taken: refused, and left to its owner" "$rc $(there "$DISK_DIR/lock")" "1 held"
: > "$HOME/.Trash/f"
rc=0; bash ./deploys disk clear trash --yes >/dev/null 2>&1 || rc=$?
expect "clear --yes waits for a running disk free" "$rc $(there "$HOME/.Trash/f")" "1 held"
expect "clear without --yes needs no lock" "$(bash ./deploys disk clear trash >/dev/null 2>&1 && echo ran)" ran
rmdir "$DISK_DIR/lock"

for i in 1 2 3 4 5 6; do bash ./deploys disk transcript-days "$i" >/dev/null 2>&1 & bash ./deploys disk schedule off >/dev/null 2>&1 & done; wait
expect "disk.json: writes at once lose nothing" "$(jq -r '(.transcriptDays > 0) and .auto == false' "$DEPLOYS_CONFIG/disk.json")" true

dd if=/dev/zero of="$DISK_DIR/free.log" bs=1024 count=1100 2>/dev/null
disk_log_trim
expect "free.log: over 1 MB is rotated" "$(there "$DISK_DIR/free.log") $(there "$DISK_DIR/free.log.1")" "free held"

# A cached report that is empty or broken counts as old (and is measured again), no arithmetic error.
c="$DISK_DIR/cache-time.json"; mkdir -p "$DISK_DIR"
: > "$c"; expect "cache time: empty file is 0" "$(disk_json_time "$c")" 0
echo '{' > "$c"; expect "cache time: broken file is 0" "$(disk_json_time "$c")" 0
echo '{"time":1700000000.5}' > "$c"; expect "cache time: a time, whole seconds" "$(disk_json_time "$c")" 1700000000
rm -f "$c"

[ "$fails" = 0 ] && echo "disk lock tests: all ok" || echo "disk lock tests: $fails failed"
exit "$fails"
