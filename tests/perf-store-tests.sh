#!/bin/bash
# Tests for what the perf agent keeps for longer than a day (lib/x-perf-store.sh): hourly.jsonl, daily.jsonl, gaps, clock jumps,
# the temperature of the app's log, the look every 5 seconds and the copy before the agent is removed.
# Made-up history lines and system outputs; nothing real is read. Run: bash tests/perf-store-tests.sh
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
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"; export DEPLOYS_PERF_FIXTURE="$fx"
# A new, empty config folder for each part; nothing has to be deleted.
part=0; fresh() { part=$((part + 1)); export DEPLOYS_CONFIG="$tmp/config$part"; P="$DEPLOYS_CONFIG/perf"; mkdir -p "$HOME" "$P"; }
again() { echo 0 > "$P/hourly.stamp"; echo 0 > "$P/daily.stamp"; }   # look at every hour and day once more
clock() { printf 'kern.boottime: { sec = %s, usec = 1 } Fri Jan  1\nkern.sleeptime: { sec = %s, usec = 0 } x\nkern.waketime: { sec = %s, usec = 0 } x\n' "$1" "$2" "$3" > "$fx/clock"; }
# shellcheck source=/dev/null
lib() { ( export json=0; for f in lib/perf.sh lib/perfclean.sh lib/x-perf-report.sh lib/x-perf-usage.sh lib/x-perf-store.sh; do . "./$f"; done; "$@" ); }
line() { printf '{"t":%s,"lvl":"%s","lpc":%s,"swap":%s,"free":%s,"checks":%s,"disk":100,"pk":{"l":%s,"s":%s,"o":1.5},"g":[["claude",%s],["chrome",1000]]%s}\n' "$@"; }

# --- the hour ---
fresh
H=$((now - 3600))
{ for i in $(seq 0 39); do line $((H + i * 60)) green 0.5 100 60 0 0.6 120 4000 ',"tc":50,"fan":null'; done
  line $((H + 2400)) yellow 1.5 300 40 2 3 900 5000 ',"tc":null'
  line $((H + 2430)) red 4.5 400 8 3 9.5 1000 6001 ',"tc":90'                # the same minute twice: the last one counts
  line $((H + 3540)) red 4.5 400 8 3 6 1000 6001 ',"gap":1080,"gw":"agent"'   # the agent was off for 18 minutes
  echo '{"t":17'; echo null
  line "$now" green 0.1 0 70 0 0.1 0 100 ''; } > "$P/history.jsonl"            # the running hour is not written
lib perfstore_tick "{\"time\":$now}"
hl() { jq -c "$1" "$P/hourly.jsonl"; }
expect "one line per finished hour" "$(hl .t)" "$H"
expect "the keys the app needs" "$(hl '[.n, .y, .r, .lpc, .pk.l, .pk.s, .swap, .free, .checks]')" "[42,0,2,0.69,9.5,1000,114,8,3]"
expect "whole numbers where the app reads whole numbers" "$(hl '[.t, .n, .y, .r, .swap, .checks, .pk.s, .g[][1]] | all(. == floor)')" true
expect "the mean of each group, the biggest first" "$(hl .g)" '[["claude",4095],["chrome",1000]]'
expect "min, mean, max and p95" "$(hl .st.lpc)" '[0.5,0.69,4.5,0.5]'
expect "a sensor is counted over its readings only, one without any is null" "$(hl '[.st.tc, .st.fan]')" '[[50,50.98,90,50],null]'
expect "the minutes without a line, and why" "$(hl '[.miss, .why.agent]')" '[18,18]'
lib perfstore_tick "{\"time\":$((now + 60))}"
expect "a second look adds nothing" "$(hl .n)" 42
expect "perf history names why minutes are missing" "$(DEPLOYS_PERF_NOW=$now bash ./deploys perf history --since 1h | sed -n 1p | grep -o 'the agent did not run 18 min')" "the agent did not run 18 min"
cp "$P/hourly.jsonl" "$tmp/full"; line $((H + 60)) red 9 9 9 9 9 9 9 '' > "$P/history.jsonl"; again
lib perfstore_tick "{\"time\":$now}"
expect "an hour with fewer minutes does not replace a full one" "$(cmp "$P/hourly.jsonl" "$tmp/full" && echo same)" same
: > "$P/history.jsonl"
expect "perf history reads the hour once its minutes are gone" "$(DEPLOYS_PERF_NOW=$now bash ./deploys perf history --since 6h --json | jq -c '[.minutes.total, .minutes.red, .peaks.loadPerCore.v]')" '[42,2,9.5]'
# 90 days: old lines go only when there are enough others.
fresh; line $((H + 60)) red 9 9 9 9 9 9 9 '' > "$P/history.jsonl"
{ jq -nc --argjson h "$H" 'range(0; 2300) | {t: ($h - (. + 1) * 3600), v: 1, n: 60, y: 6, r: 3, lpc: 1, swap: 10, free: 20, checks: 1, pk: {l: 2, s: 20, o: 0}, g: [["claude", 100]], miss: 0, why: {}, st: {lpc: [0.5, 1, 2, 1.5]}}'; echo broken; } > "$P/hourly.jsonl"
lib perfstore_tick "{\"time\":$now}"
expect "90 days are kept" "$(wc -l < "$P/hourly.jsonl" | tr -d ' ')" 2160
D=$((now - 28800))   # midnight
expect "days from the hours: whole days only, no p95" "$(jq -sc '.[-1] | [.d, .t, .n, .y, .r, .lpc, .pk.l, .st.lpc, .miss]' "$P/daily.jsonl")" "[\"2027-01-14\",$((D - 86400)),1440,144,72,1,2,[0.5,1,2,null],0]"
echo "{\"t\":$((H - 200 * 86400)),\"n\":60,\"y\":0,\"r\":0}" > "$P/hourly.jsonl"; again; lib perfstore_tick "{\"time\":$now}"
expect "a few old lines are not dropped by age alone" "$(wc -l < "$P/hourly.jsonl" | tr -d ' ')" 2

# --- the day ---
fresh
for i in $(seq 0 5 1435); do line $((D - 86400 + i * 60)) yellow 1 100 60 0 1 100 4000 ',"gap":300,"gw":"sleep"'; done > "$P/history.jsonl"
lib perfstore_tick "{\"time\":$((D + 60))}"
expect "a day from its minutes has a p95 and the reasons" "$(jq -c '[.d, .n, .y, .st.lpc[3], .why, .miss]' "$P/daily.jsonl")" '["2027-01-14",288,288,1,{"sleep":1435},1152]'
lib perfstore_tick "{\"time\":$((D + 120))}"
expect "a day is written once" "$(wc -l < "$P/daily.jsonl" | tr -d ' ')" 1
fresh; B="$(TZ=Europe/Berlin lib perf_day_start 2027-03-28)"   # the day the clocks go forward
line $((B + 600)) green 1 1 1 0 1 1 1 ',"tz":60' > "$P/history.jsonl"
TZ=Europe/Berlin lib perfstore_tick "{\"time\":$((B + 90000))}"
expect "a 23-hour day" "$(jq -c '[.d, .t, .n + .miss]' "$P/daily.jsonl")" "[\"2027-03-28\",$B,1380]"

# --- the minute line ---
fresh
bare() { printf '{"t":%s,"lvl":"green","lpc":1}' "$1"; }
add() { local l; l="$(lib perfstore_line "$(bare "$1")")"; echo "$l" >> "$P/history.jsonl"; echo "$l"; }
boot=$((now - 90000)); clock "$boot" 0 0
expect "the first line: no gap, no temperature" "$(add "$now" | jq -c .)" "{\"t\":$now,\"lvl\":\"green\",\"lpc\":1,\"tz\":0,\"tc\":null,\"fan\":null,\"th\":null}"
expect "one minute later: no gap" "$(add $((now + 60)) | jq -c '[.gap, .clk]')" '[null,null]'
expect "the agent did not run" "$(add $((now + 660)) | jq -c '[.gap, .gw]')" '[600,"agent"]'
clock "$boot" $((now + 700)) $((now + 4000))
expect "the Mac slept" "$(add $((now + 4060)) | jq -c '[.gap, .gw]')" '[3400,"sleep"]'
clock $((now + 5000)) 0 0
expect "the Mac was restarted" "$(add $((now + 5060)) | jq -c '[.gap, .gw, .clk]')" '[1000,"restart",null]'
expect "the offset from UTC, half hours too" "$(TZ=Asia/Kolkata lib perfstore_line "$(bare $((now + 5070)))" | jq .tz)" 330
expect "west of UTC" "$(TZ=America/New_York lib perfstore_line "$(bare $((now + 5080)))" | jq .tz)" -300
# The clock is set two days ahead and back again: the real history survives, the wrong lines go.
before="$(cat "$P/history.jsonl")"; J=172800
clock $((now + 5000 + J)) 0 0
expect "the clock was moved: a step, not a gap" "$(add $((now + 5120 + J)) | jq -c '[.gap, .clk]')" "[null,$J]"
printf '{"t":%s,"n":1,"y":0,"r":0}\n{"t":%s,"n":1,"y":0,"r":0}\n' "$((now - 3600))" "$((now + J))" > "$P/hourly.jsonl"
printf '{"t":%s,"lvl":"green"}\n' "$((now + 5120 + J))" > "$P/history.jsonl"     # the 24-hour window has dropped the rest
clock $((now + 5000)) 0 0
expect "moved back" "$(add $((now + 5180)) | jq -c '[.gap, .clk]')" "[null,-$J]"
expect "the history from before is back, the wrong line is gone" "$(sed '$d' "$P/history.jsonl")" "$before"
expect "no hour in the future stays" "$(jq -c .t "$P/hourly.jsonl")" "$((now - 3600))"
expect "the log says so" "$(grep -c "clock: moved by -$J s" "$P/clean.log")" 1
# A Mac that starts with an old date and gets the right one: nothing is restored or dropped.
cp "$P/history.jsonl" "$tmp/real"; clock 1000 0 0; add 1060 >/dev/null; clock $((now + 6000)) 0 0; add $((now + 6120)) >/dev/null
expect "an old date after a start costs no line" "$(head -n "$(wc -l < "$tmp/real")" "$P/history.jsonl" | cmp - "$tmp/real" && echo same)" same
: > "$fx/clock"
expect "without the kernel's times a clock set back is still seen" "$(lib perfstore_line "$(bare $((now + 100)))" | jq .clk)" -6020
expect "a broken line comes back as it was" "$(lib perfstore_line nonsense 2>/dev/null)" nonsense
printf '{"t":%s,"c":61.27,"fan":2100.4,"st":1,"pad":false}\n{"t":17' "$((now + 7000))" > "$P/thermal.jsonl"
expect "the temperature of the app's log, a cut line left out" "$(lib perfstore_line "$(bare $((now + 7060)))" | jq -c '[.tc, .fan, .th]')" '[61.3,2100,1]'
expect "an old reading is none" "$(lib perfstore_line "$(bare $((now + 7600)))" | jq -c '[.tc, .fan, .th]')" '[null,null,null]'
printf '{"t":%s,"st":0,"pad":false}\n' "$((now + 7000))" > "$P/thermal.jsonl"
expect "no sensor: null, not 0; the thermal state is kept" "$(lib perfstore_line "$(bare $((now + 7060)))" | jq -c '[.tc, .fan, .th]')" '[null,null,0]'

# --- the agent as a whole ---
fresh; clock "$boot" 0 0
line $((now - 3000)) green 0.5 100 60 0 0.6 120 4000 '' > "$P/history.jsonl"
DEPLOYS_PERF_NOW=$now DEPLOYS_NOW=$now bash ./deploys perf tick
expect "the tick writes the schema, the hour and the gap" "$(jq .schema "$P/status.json") $(jq .n "$P/hourly.jsonl") $(tail -n 1 "$P/history.jsonl" | jq -c '[.gap, .gw]')" '2 1 [3000,"agent"]'
DEPLOYS_PERF_FAST_SECS=9999 DEPLOYS_PERF_FAST_EVERY=1 lib perfstore_fast green
expect "green: no look every 5 seconds" "$([ -s "$P/peak.tsv" ] && echo looked)" ""
printf '1\n61\n51539607552\n10\n{ 25.00 2.00 2.00 }\ntotal = 8192.00M  used = 2048.00M  free = 6144.00M  (encrypted)\n' > "$fx/sysctl"
# SECONDS counts from the start of the shell; `lib` is a subshell of this one.
DEPLOYS_PERF_FAST_SECS=$((SECONDS + 3)) DEPLOYS_PERF_FAST_EVERY=1 lib perfstore_fast red
expect "red: looks until the time is over, with load per core and swap" "$(awk -F'\t' '$2 == 2.5 && $3 == 2048 { n++ } END { print (n >= 2 && n <= 3 && n == NR) ? "yes" : NR }' "$P/peak.tsv")" yes
# A run that filled its minute goes on with the next reading, as the agent only: launchd counts from the end of a run.
rounds() { perf_tick_main() { echo x >> "$P/rounds"; [ "$(wc -l < "$P/rounds")" -gt 2 ] || sleep 1.1; }; rm -f "$P/rounds"; DEPLOYS_PERF_ROUND_SECS=1 perf_agent_run; wc -l < "$P/rounds" | tr -d ' '; }
expect "a full minute: the agent measures again, by hand once" "$(DEPLOYS_LOG_ROTATE=1 lib rounds) $(DEPLOYS_LOG_ROTATE='' lib rounds)" "3 1"
rm -f "$P/rounds"
expect "the copy before the agent is removed" "$(bash ./deploys perf uninstall | grep -c 'history is kept')" 1
expect "the copy holds the files" "$(cat "$P"/archive/*/history.jsonl | cmp - "$P/history.jsonl" && cat "$P"/archive/*/hourly.jsonl | wc -l | tr -d ' ')" 1
for i in 1 2 3 4 5 6; do mkdir -p "$P/archive/2020-01-0$i-000000"; done; lib perfstore_archive >/dev/null
expect "five copies are kept, the newest" "$(find "$P/archive" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ') $([ -d "$P/archive/2020-01-01-000000" ] && echo old)" "5 "

echo
if [ "$fails" = 0 ]; then echo "all perf store tests passed"; else echo "$fails perf store test(s) failed"; exit 1; fi
