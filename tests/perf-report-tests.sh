#!/bin/bash
# Tests for the reports from the performance history (lib/x-perf-report.sh): `deploys perf history` and `perf export`.
# Made-up history lines; nothing real is read. Run: bash tests/perf-report-tests.sh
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 TZ=UTC DEPLOYS_PERF_NOW=$now LC_ALL=C
mkdir -p "$HOME" "$DEPLOYS_CONFIG/perf"
h="$DEPLOYS_CONFIG/perf/history.jsonl"
perf() { bash ./deploys perf "$@"; }

expect "no history yet: said, not an error" "$(perf history)" "No history in this time. The perf agent writes it (deploys perf install --yes)."
expect "no history yet: JSON" "$(perf history --json | jq -c '[.minutes.total, .minutes.missing, .share, .peaks.loadPerCore, .causes]')" '[0,360,null,null,[]]'

old() { printf '{"t":%s,"lvl":"%s","lpc":%s,"swap":%s,"free":%s,"checks":%s,"disk":100}\n' "$((now - $1 * 60))" "$2" "$3" "$4" "$5" "$6"; }
new() { printf '{"t":%s,"lvl":"%s","lpc":%s,"swap":%s,"free":30,"checks":%s,"disk":90,"pr":2,"so":5,"l1":9,"w":2,"adm":0,"ses":7,"pk":%s,"g":[["other",9999],["claude",8000],["chrome",3000]],"top":[["secretshop",900,"checks"]]}\n' "$((now - $1 * 60))" "$2" "$3" "$4" "$5" "$6"; }
{ old 500 red 9 9999 1 9          # before the window
  old 10 green 0.2 0 60 0         # an old line: the first seven keys only
  old 9 yellow 1.5 100 50 2
  echo '{"t":17999'; echo 'null'; echo '{"t":"x","lvl":"red"}'   # cut off, no object, no time: left out
  new 8 yellow 0.5 4096 0 null
  new 7 red 4.2 5000 3 '{"l":6.5,"s":6144,"o":80}'
  new 7 red 4.4 5000 3 '{"l":6.5,"s":6144,"o":80}'   # the same minute twice counts once
} > "$h"
j="$(perf history --since 6h --json)"
expect "minutes by level, one per minute" "$(jq -c .minutes <<<"$j")" '{"total":4,"green":1,"yellow":2,"red":1,"missing":356}'
expect "shares" "$(jq -c .share <<<"$j")" '{"green":25,"yellow":50,"red":25}'
expect "peaks take the spike between two lines" "$(jq -c '[.peaks.loadPerCore.v, .peaks.swapMB.v, .peaks.swapoutMBPerMin.v, .peaks.checks.v, .peaks.lowestFreePct.v]' <<<"$j")" '[6.5,6144,80,3,30]'
expect "a peak has its time" "$(jq -c '.peaks.loadPerCore.t' <<<"$j")" "$((now - 420))"
expect "causes: checks under load, else the biggest group but never other" "$(jq -c '[.causes[] | [.key, .minutes, .red]]' <<<"$j")" '[["checks",2,1],["claude",1,0]]'
expect "blocks of 10 minutes" "$(jq -c '[.blocks[] | [.green, .yellow, .red]]' <<<"$j")" '[[1,2,1]]'
expect "--since narrows the window" "$(perf history --since 8m --json | jq -c .minutes.total)" 2
H="$DEPLOYS_CONFIG/perf/hourly.jsonl"; f="$(perf history --since 6h --json | jq .first)"
{ echo "{\"t\":$((f / 3600 * 3600 - 7200)),\"n\":60,\"y\":20,\"r\":10,\"lpc\":2,\"pk\":{\"l\":99,\"s\":50000},\"free\":1}"
  echo "{\"t\":$((f / 3600 * 3600)),\"n\":60,\"y\":60,\"r\":0}"; echo "{\"t\":$((f / 3600 * 3600 - 10800)),\"n\":60}"; echo broken; } > "$H"
expect "hours before the minutes count; the hour the minutes cover, one without y and r and a broken line do not" \
  "$(perf history --since 2d --json | jq -c '[.hoursFromHourly, .minutes.red, .peaks.loadPerCore.v, .peaks.swapMB.v, .peaks.lowestFreePct.v, .blocks[0].s, .blocks[0].green]')" '[1,12,99,50000,1,3600,30]'
rm -f "$H"
expect "days work too" "$(perf history --since 1d --json | jq -c .minutes.red)" 2
expect "csv: header and one row per minute" "$(perf history --csv | wc -l | tr -d ' ')" 5
expect "csv: an old line leaves the new cells empty" "$(perf history --csv | sed -n 2p)" "2027-01-15T07:50:00Z,green,0.2,,0,,60,,0,,,,100"
expect "summary: one line" "$(perf history --summary)" "1 min red, 2 min yellow, 1 min green; load per core up to 6.5; mostly Checks and builds"
expect "text names the peak and its time" "$(perf history | grep -c '6.5 at the most (07:53)')" 1
refused() { local rc=0; perf "$@" >/dev/null 2>&1 || rc=$?; expect "perf $* is a wrong call" "$rc" 2; }
refused history --since x; refused history --since; refused history --since 0; refused history --nope

out="$tmp/day.html"
expect "export: says where" "$(perf export --day 2027-01-15 --out "$out")" "Written: $out (no project, program or folder names in it)"
expect "export: no process name in the page" "$(grep -c secretshop "$out")" 0
expect "export: nothing is loaded from elsewhere" "$(grep -cE 'https?://|src=' "$out")" 0
expect "export: English" "$(grep -c '<html lang="en">' "$out")" 1
expect "export: one row per hour with data" "$(grep -c '<tr><td>07:00' "$out")" 1
expect "export: German" "$(perf export --lang de --out - | grep -c '<h1>Auslastung des Macs</h1>')" 1
expect "export --json" "$(perf export --out "$out" --json | jq -c .)" "{\"file\":\"$out\",\"day\":\"2027-01-15\"}"
rc=0; perf export --day 2026-01-01 --out "$tmp/none.html" >/dev/null 2>&1 || rc=$?
expect "export: a day without figures writes no file" "$rc $([ -e "$tmp/none.html" ] && echo file)" "1 "
refused export --day 2027-1-1; refused export --day 2027-13-45; refused export --lang fr; refused export --day

echo
if [ "$fails" = 0 ]; then echo "all perf report tests passed"; else echo "$fails perf report test(s) failed"; exit 1; fi
