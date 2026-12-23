#!/bin/bash
# Tests for the level that changes after two equal readings and for `deploys perf selftest` (lib/x-perf-level.sh). Three made-up
# recordings of a Mac in tests/fixtures/perf-level: healthy, red (memory), and the agent off for 40 minutes. Nothing real is read.
# Run: bash tests/perf-level-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1800000000   # 2027-01-15 08:00:00 UTC
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_PERF_NOTIFY_CMD=true DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME"
part=0; fresh() { part=$((part + 1)); export DEPLOYS_CONFIG="$tmp/config$part"; P="$DEPLOYS_CONFIG/perf"; mkdir -p "$P"; }
rec() { fx="$tmp/fx-$1-$part"; mkdir -p "$fx"; cp tests/fixtures/perf-level/"$1"/* "$fx/"; export DEPLOYS_PERF_FIXTURE="$fx"; }
tick() { DEPLOYS_PERF_NOW=$((now + $1 * 60)) DEPLOYS_NOW=$((now + $1 * 60)) bash ./deploys perf tick; }
load() { sed "s/^{ .*/{ $1 $1 $1 }/" tests/fixtures/perf-level/healthy/sysctl > "$fx/sysctl"; }
lvl() { jq -r '[.level, .levelRaw] | join("/")' "$P/status.json"; }
# steps <reading…>: g, y, r (load) or m (red by memory), a minute apart: the levels shown, one letter each
steps() { ( export json=0; . ./lib/perf.sh; . ./lib/x-perf-level.sh
  local r t="$now" l why out=""
  for r in "$@"; do
    case "$r" in g) l=green why='[]' ;; y) l=yellow why='["load 20 on 14 cores"]' ;; r) l=red why='["load 70 is over 4 per core"]' ;; *) l=red why='["kernel memory pressure is critical"]' ;; esac
    out="$out$(perflevel_tick "{\"time\":$t,\"level\":\"$l\",\"reasons\":$why}" | jq -r '.level[:1]')"; t=$((t + 60))
  done; echo "$out" ); }

# --- two equal readings ---
fresh; expect "one odd reading changes nothing, two do" "$(steps g y g g y y y g y g g)" gggggyyyyyg
fresh; expect "red by load waits for a second reading, and so does the way back" "$(steps g r g r r g r g g)" ggggrrrrg
fresh; expect "red by memory counts at once" "$(steps g m g g)" grrg
fresh; expect "yellow and red in turn: the nearer one, not green for ever" "$(steps g y r y r r)" ggyyyr
fresh; expect "down from red over yellow" "$(steps m g y g g)" rryyg
expect "a reading in the past or a broken file: the reading counts" "$(echo broken > "$P/level.json"; steps y)" y

# --- the healthy Mac ---
fresh; rec healthy; tick 0
expect "healthy: green, with the reading itself" "$(lvl)" green/green
load 70.00; tick 1
expect "a spike: still green, the reading is kept with its reason" "$(lvl) $(jq -c '[.reasons, .reasonsRaw[0]]' "$P/status.json")" 'green/red [[],"load 70 is over 4 per core"]'
expect "the minute line has both" "$(tail -n 1 "$P/history.jsonl" | jq -c '[.lvl, .lr]')" '["green","red"]'
expect "the load brake sees the reading, not the level" "$(DEPLOYS_PERF_NOW=$((now + 60)) bash ./deploys perf status --json | jq -c '[.level, .levelRaw, .admit]')" '["green","red",false]'
tick 2; expect "the second one in a row: red" "$(lvl)" red/red
load 2.10; tick 3
expect "the first quiet minute: still red, with the reason it had" "$(lvl) $(jq -r '.reasons[0]' "$P/status.json")" "red/green load 70 is over 4 per core"
expect "perf status shows the same and moves nothing on" "$(for i in 180 190 200; do DEPLOYS_PERF_NOW=$((now + i)) bash ./deploys perf status --json | jq -r .level; done | sort -u)" red
tick 4; expect "then green" "$(lvl)" green/green

# --- the red Mac ---
fresh; rec healthy; tick 0; cp tests/fixtures/perf-level/red/* "$fx/"; tick 1
expect "red by memory: at once" "$(lvl)" red/red
expect "and no heavy command starts" "$(jq -c '[.admit, .memoryTight]' "$P/status.json")" '[false,true]'

# --- the agent was off ---
fresh; rec agent-gap; cp "$fx/history.jsonl" "$P/history.jsonl"
echo "{\"t\":$((now - 2400)),\"level\":\"red\",\"reasons\":[\"old\"],\"raw\":\"red\"}" > "$P/level.json"
tick 0
expect "after a gap the first reading counts, the old level does not" "$(lvl)" green/green
expect "the gap is marked: the agent did not run" "$(tail -n 1 "$P/history.jsonl" | jq -c '[.gap, .gw]')" '[2400,"agent"]'
expect "perf history names it" "$(DEPLOYS_PERF_NOW=$now bash ./deploys perf history --since 1h | sed -n 1p | grep -c 'the agent did not run')" 1

# --- selftest ---
fresh; rec healthy; tick 0
self() { DEPLOYS_PERF_NOW=$((now + 30)) bash ./deploys perf selftest "$@"; }
s="$(self --json)"; rc=$?
expect "selftest: everything agrees with top" "$rc $(jq -c '[.ok, (.rows | map(.ok) | unique)]' <<<"$s")" '0 [true,[true]]'
expect "selftest: the second sample of top, next to ours" "$(jq -c '.rows[] | select(.key == "cpuUser" or .key == "compressor" or .key == "swapouts") | [.ours, .top]' <<<"$s" | tr '\n' ' ')" '[31,28.4] [2048,2050] [2000,2000] '
expect "selftest: when the agent ran" "$(jq -c '[.agent.ok, .agent.ageSec]' <<<"$s")" '[true,30]'
load 9.00; s="$(self)"; rc=$?
expect "selftest: a figure that is off is named, exit 1" "$rc $(grep -c 'OFF load' <<<"$s") $(sed -n 1p <<<"$s")" "1 1 Our figures against top: 1 differ more than allowed"
rm -f "${fx:?}/iostat"; load 2.10
expect "selftest: no value is no mistake" "$(self --json | jq -c '[.ok, (.rows[] | select(.key == "cpuIdle") | .ours, .ok)]')" '[true,null,null]'
expect "selftest: an agent that stopped, with the command" "$(DEPLOYS_PERF_NOW=$((now + 900)) bash ./deploys perf selftest | tail -n 1)" "  The perf agent last ran 15 min ago. Start it again: deploys perf install --yes"
: > "$fx/top2"; rc=0; self >/dev/null 2>&1 || rc=$?; expect "selftest: without top there is nothing to say" "$rc" 1
rc=0; self --nope >/dev/null 2>&1 || rc=$?; expect "selftest: a wrong call" "$rc" 2

echo
if [ "$fails" = 0 ]; then echo "all perf level tests passed"; else echo "$fails perf level test(s) failed"; exit 1; fi
