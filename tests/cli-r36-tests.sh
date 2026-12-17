#!/bin/bash
# Round 36 (docs/IDEEN-36.md, cli): perf time stamps, clocks only in tests, load guard, Claude accounts, exit codes. No network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG/perf"

# A cut-off write leaves an empty stamp: it reads as 0, not as an arithmetic error.
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys; '"$1"; }
: > "$DEPLOYS_CONFIG/perf/last-admit"; echo "12x" > "$DEPLOYS_CONFIG/perf/last-shed"; echo 1700000000 > "$DEPLOYS_CONFIG/perf/last-reap"
expect "perf_stamp: empty, not a number, a number" \
  "$(lib 'PERF_DIR="$DEPLOYS_CONFIG/perf"; echo "$(perf_stamp last-admit) $(perf_stamp last-shed) $(perf_stamp last-reap) $(perf_stamp none)"')" "0 0 1700000000 0"
expect "perf: no stamp read left in the old form" "$(grep -c 'cat "\$PERF_DIR/last-\(admit\|finished\|shed\|reap\|docker\)" 2>/dev/null || echo 0' lib/perf*.sh | awk -F: '{s+=$2} END {print s}')" 0

# Clock overrides only in tests.
expect "stranded: DEPLOYS_STRANDED_NOW outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_STRANDED_NOW=5 bash -c '. lib/stranded.sh 2>/dev/null; stranded_now' | grep -c '^[0-9]\{10,\}$')" 1
expect "stranded: and read in tests" "$(DEPLOYS_STRANDED_NOW=5 bash -c '. lib/stranded.sh 2>/dev/null; stranded_now')" 5
expect "perf: DEPLOYS_PERF_NOW outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_PERF_NOW=5 bash -c '. lib/perf.sh 2>/dev/null; perf_now' | grep -c '^[0-9]\{10,\}$')" 1
expect "local sessions: the clock override outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_LOCAL_SESSIONS_NOW=5 bash -c '. lib/localsessions.sh 2>/dev/null; lsess_now' | grep -c '^[0-9]\{10,\}$')" 1

# Load guard: perf not readable lets a throttled guard go.
echo '{"throttled":true,"since":1000,"at":1000,"level":"red","reasons":[]}' > "$DEPLOYS_CONFIG/loadguard-state.json"
out="$(lib 'lg_on() { return 0; }; lg_snapshot() { echo ""; }; DEPLOYS_NOW=100000 lg_check')"
expect "loadguard: perf not readable is full" "$out" "full"
expect "loadguard: and the state is let go" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json")" "false"

# Claude accounts: an empty or odd usage file reads as {}.
: > "$DEPLOYS_CONFIG/claude-usage.json"
out="$(lib 'cp_auth() { echo "{\"loggedIn\":false}"; }; cp_list_json' 2>&1)"; rc=$?
expect "claude accounts: an empty usage file does not crash" "$rc:$(printf '%s' "$out" | jq -r 'type' 2>/dev/null)" "0:array"
echo '[1,2]' > "$DEPLOYS_CONFIG/claude-usage.json"
lib 'cp_auth() { echo "{\"loggedIn\":false}"; }; cp_list_json' >/dev/null 2>&1
expect "claude accounts: an array usage file does not crash" "$?" 0
expect "claude sign-in: DEPLOYS_TESTING=0 is not a test" "$(grep -c 'if \[ -n "\${DEPLOYS_TESTING:-}" \]; then echo "would open Terminal' lib/claudeprofiles.sh)" 0

# Bad values are usage errors (exit 2).
cli() { bash ./deploys "$@" >/dev/null 2>&1; echo $?; }
expect "prepare on 25:00: exit 2" "$(cli prepare on 25:00)" 2
expect "prepare --only without a value: exit 2" "$(cli prepare on --only)" 2
expect "group add with a bad name: exit 2" "$(cli group add 'a b' x y)" 2
expect "autofix schedule on 2m: exit 2" "$(cli autofix schedule on 2m)" 2

# sessions --summary: "today" is since local midnight (Berlin: 23:30 UTC the day before is 00:30 today).
rep='{"sessions":[{"began":"2026-12-13T23:30:00Z","pr":null,"state":"open"},{"began":"2026-12-13T22:30:00Z","pr":null,"state":"open"}]}'
expect "sessions summary: local midnight, not UTC" \
  "$(TZ=Europe/Berlin DEPLOYS_NOW=1797238800 lib "sessions_summary '$rep'" | grep -o 'started today: [0-9]*')" "started today: 1"
expect "sessions midnight: Berlin" "$(TZ=Europe/Berlin DEPLOYS_NOW=1797238800 lib sessions_midnight)" 1797202800

echo
[ "$fails" = 0 ] && echo "All round 36 CLI tests passed." || { echo "$fails failed."; exit 1; }
