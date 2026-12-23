#!/bin/bash
# Tests for `deploys perf bench|battery|stacks|cloud` (lib/x-perf-bench.sh, x-perf-stacks.sh, x-perf-cloud.sh): made-up runs, stacks, sessions
# and builds. No load is started, no Docker is asked, nothing is moved. Run: bash tests/perf-bench-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" 2>/dev/null' EXIT
now=1800000000   # 2027-01-15 08:00:00 UTC
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_PERF_NOTIFY_CMD=true DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions"
mkdir -p "$HOME" "$DEPLOYS_LOCAL_SESSIONS_DIR"
part=0; fresh() { part=$((part + 1)); export DEPLOYS_CONFIG="$tmp/config$part"; P="$DEPLOYS_CONFIG/perf"; mkdir -p "$P"; }
fx="$tmp/fx"; mkdir -p "$fx"; cp tests/fixtures/perf-level/healthy/* "$fx/"; cp tests/fixtures/perf-sense/iobatt "$fx/"; echo 26.2 > "$fx/swvers"; export DEPLOYS_PERF_FIXTURE="$fx"
perf() { DEPLOYS_PERF_NOW=$now DEPLOYS_NOW=$now bash ./deploys perf "$@"; }
# shellcheck source=/dev/null
lib() { ( export json=0 CONFIG_DIR="$DEPLOYS_CONFIG" DISK_DIR="$DEPLOYS_CONFIG/disk"; with_timeout() { shift; "$@"; }
  for f in lib/x-joblock.sh lib/perf.sh lib/perfclean.sh lib/perfdocker.sh lib/perfmaint.sh lib/x-perf-report.sh lib/x-perf-usage.sh lib/x-perf-store.sh lib/x-perf-warn.sh lib/x-perf-bench.sh lib/x-perf-stacks.sh; do . "./$f"; done; "$@" ); }
# load <one core> <all, first 35 s> <all, last 10 s>
load() { { for _ in 1 2 3 4 5; do printf '%s ' "$1"; done; echo; for _ in $(seq 35); do printf '%s ' "$2"; done; for _ in $(seq 10); do printf '%s ' "$3"; done; echo; } > "$fx/bench"; }

# --- the load ---
fresh
expect "the load runs on as many cores as asked and counts every second" "$(lib perfbench_load 2 1 | awk 'NF == 1 && $1 > 0 { print "yes" }')" yes

# --- a run ---
fresh; load 1000 9000 7200
printf '{"t":%s,"c":45,"pad":false}\n' $((now - 60)) > "$P/thermal.jsonl"
o="$(perf bench --json 2>/dev/null)"
expect "the score: all cores, one core, what heat takes away" "$(jq -c '.last | [.score, .single, .keep, .cores]' <<<"$o")" '[8600,1000,80,14]'
expect "with macOS, the pad switch of the app and the temperature before" "$(jq -c '.last | [.os, .pad, .tc0, .by]' <<<"$o")" '["26.2",false,45,"hand"]'
printf '{"t":%s,"c":71}\n{"t":%s,"c":83}\n{"t":%s,"c":78}\n{"t":%s,"c":99}\n' $((now + 15)) $((now + 45)) $((now + 105)) $((now + 900)) >> "$P/thermal.jsonl"
expect "the temperatures come after it: the highest, and the time to 80 °C" "$(DEPLOYS_PERF_NOW=$((now + 1000)) bash ./deploys perf bench history --json | jq -c '.last | [.tcm, .to80]')" '[83,45]'
sed -i.bak 's/^{ .*/{ 30 30 30 }/' "$fx/sysctl"; rc=0; e="$(perf bench 2>&1 >/dev/null)" || rc=$?
expect "not on a busy Mac" "$rc $e" "1 perf bench: only while the Mac is green, else the score says nothing. Now: yellow (load 30 on 14 cores)"
cp tests/fixtures/perf-level/healthy/sysctl "$fx/sysctl"
: > "$fx/bench"; rc=0; perf bench >/dev/null 2>&1 || rc=$?; expect "a load that was cut off gives no score" "$rc $(wc -l < "$P/bench.jsonl" | tr -d ' ')" "1 1"
# Trend, best of 90 days, with and without pad.
b() { printf '{"t":%s,"n":1,"score":%s,"single":900,"keep":%s,"cores":14,"lpc":0.1,"ac":1,"os":"26.2","pad":%s,"tcm":%s,"to80":%s,"by":"hand"}\n' $((now - $1 * 86400)) "$2" "$3" "$4" "$5" "$6"; }
{ b 100 9999 99 null 70 null; b 40 9000 90 true 78 null; b 30 8800 88 true 80 60; b 20 8000 75 false 95 20; b 10 7800 71 false 97 15; } > "$P/bench.jsonl"
expect "the best of 90 days, not an older one" "$(perf bench history --json | jq -c '[.best90.score, .pctOfBest]')" '[9000,87]'
expect "with and without cooling pad" "$(perf bench history --json | jq -c '[.pad.with, .pad.without | .runs, .score, .keep, .maxC]')" '[2,8900,89,79,2,7900,73,96]'
expect "in words" "$(perf bench history | sed -n 2p)" "13 % under the best of 90 days (9000 on 2026-12-06)."
# The monthly run.
fresh; load 1000 9000 7200; status="{\"time\":$now}"
for i in 9 8 7 6 5 4 3 2 1 0; do echo "{\"t\":$((now - i * 60)),\"lvl\":\"green\",\"lpc\":0.1,\"ac\":1}"; done > "$P/history.jsonl"
DEPLOYS_PERF_NOW=$now lib perfbench_tick "$status"; expect "monthly: off by default" "$([ -e "$P/bench.jsonl" ] && echo ran)" ""
perf bench monthly on >/dev/null
lock="$DEPLOYS_CONFIG/locks/agent-perf-upkeep"; mkdir -p "$lock"; echo "$$" > "$lock/pid"
DEPLOYS_PERF_NOW=$now lib perfbench_tick "$status"; expect "not beside the upkeep of the agent; the next minute tries again" "$([ -e "$P/bench.jsonl" ] || [ -e "$P/bench.stamp" ] || echo waits)" waits
rm -rf "${lock:?}"
expect "the agent runs it itself, not in its throttled upkeep" "$(sed -n '/^perf_upkeep()/,/^}/p' lib/perfclean.sh | grep -c perfbench_tick) $(sed -n '/^perf_tick_main()/,/^}/p' lib/perfclean.sh | grep -c perfbench_tick)" "0 1"
DEPLOYS_PERF_NOW=$now lib perfbench_tick "$status"; expect "switched on: on a quiet Mac" "$(jq -c '[.score, .by]' "$P/bench.jsonl")" '[8600,"monthly"]'
DEPLOYS_PERF_NOW=$now lib perfbench_tick "{\"time\":$((now + 20 * 86400))}"; expect "and not again within 30 days" "$(wc -l < "$P/bench.jsonl" | tr -d ' ')" 1
rm -f "${P:?}/bench.jsonl" "${P:?}/bench.stamp"; sed -i.bak '5s/0.1/0.9/' "$P/history.jsonl"
DEPLOYS_PERF_NOW=$now lib perfbench_tick "$status"; expect "not while something runs" "$([ -e "$P/bench.jsonl" ] && echo ran)" ""
for a in "bench --pad" "bench --pad maybe" "bench monthly" "bench nope" "battery x" "stacks --days 0" "stacks x" "cloud --days 0" "cloud price x" "cloud price"; do rc=0; perf $a >/dev/null 2>&1 || rc=$?; expect "perf $a is a wrong call" "$rc" 2; done

# --- the battery ---
fresh; lib perfbat_tick "$status"; lib perfbat_tick "{\"time\":$((now + 86400))}"
expect "cycles and capacity, once a week" "$(jq -c '[.cycles, .capacityPct]' "$P/battery.jsonl")" '[212,92]'
echo "{\"t\":$((now - 73 * 86400)),\"n\":1,\"cycles\":180,\"capacityPct\":94}" > "$P/battery.jsonl"; echo "{\"t\":$now,\"n\":1,\"cycles\":212,\"capacityPct\":92}" >> "$P/battery.jsonl"
drain() { for i in $(seq 14 -1 0); do echo "{\"t\":$((now - i * 60)),\"lvl\":\"green\",\"ac\":1,\"bw\":$1,\"bat\":60}"; done > "$P/history.jsonl"; }
drain -8; expect "battery: the pace of a year, and that it drains on mains" "$(perf battery --json | jq -c '[.battery.cycles, .perYear, .drainsOnMains]')" '[212,-10,true]'
jq -nc --argjson t "$now" '{time: $t, level: "green", admit: true, reasons: [], load: {perCore: 0.1}, checks: {running: 0, runs: []}, groups: [], top: [{name: "Editor", mb: 900}]}' > "$P/status.json"
expect "the warning for it" "$(perf warn --json | jq -c '.warnings[] | [.key, .text]')" '["battery","8 W more than the charger gives, 60 % left; biggest process: Editor"]'
drain 12; expect "charging is no warning" "$(perf warn --json | jq -c .warnings) $(perf battery --json | jq .drainsOnMains)" '[] false'
: > "$fx/iobatt"; expect "a Mac without a battery" "$(perf battery)" "This Mac has no battery."

# --- the stacks ---
fresh
stack() { printf 'aaaaaaaaaaaa\tshop-web-1\trunning\tshop\t\t/work/shop\t\nbbbbbbbbbbbb\tblog-db-1\t%s\tblog\t\t/work/blog\t\n' "$2" > "$fx/dockerps"
  printf 'aaaaaaaaaaaa\t%sMiB / 8GiB\t0.10%%\nbbbbbbbbbbbb\t500MiB / 8GiB\t0.10%%\n' "$1" > "$fx/dockerstats"; }
for i in $(seq 0 13); do
  stack $((1000 + i * 100)) "$([ "$i" -lt 7 ] && echo running || echo exited)"
  lib perfstacks_tick "{\"time\":$((now - (13 - i) * 600)),\"groups\":[{\"key\":\"docker\",\"mb\":6000}]}"
done
s="$(perf stacks --json)"
expect "each stack: now, mean, most, hours, growth" "$(jq -c '.stacks[] | [.stack, .nowMB, .meanMB, .maxMB, .hours, .trendMB]' <<<"$s" | tr '\n' ' ')" '["shop",2300,1650,2300,2.3,800] ["blog",null,500,500,1.2,null] '
expect "the virtual machine around them" "$(jq -c .vm <<<"$s")" '{"nowMB":6000,"maxMB":6000,"stacksMB":2300}'
echo "{\"t\":$((now - 60)),\"threads\":9,\"sims\":[{\"udid\":\"x\",\"name\":\"Test Phone 17\",\"ageMin\":300,\"mb\":2048}],\"browsers\":[]}" > "$P/open.json"
expect "simulators with age and memory" "$(perf stacks | grep 'Test Phone')" "  Test Phone 17               2 GB      open for 5 h"
# Turborepo's run summaries.
R="$tmp/work/shop"; mkdir -p "$R/.turbo/runs"; lib perfstacks_note_dir "$R"; lib perfstacks_note_dir "$R"
expect "a folder is noted once" "$(cat "$P/turbo-dirs")" "$R"
jq -nc --argjson e $((now * 1000)) '{id: "run1", execution: {command: "turbo run build --token=x", endTime: $e}, tasks: [{cache: {status: "HIT", source: "REMOTE", timeSaved: 90000}}, {cache: {status: "HIT", source: "LOCAL", timeSaved: 30000}}, {cache: {status: "MISS", timeSaved: 0}}, {cache: {status: "HIT", source: "REMOTE", timeSaved: 60000}}]}' > "$R/.turbo/runs/run1.json"
echo broken > "$R/.turbo/runs/run2.json"
lib perfstacks_cache "$now"; lib perfstacks_cache $((now + 4000))
expect "build cache: hits, from where, time saved; each run once" "$(perf stacks --json | jq -c .buildCache)" '{"runs":1,"tasks":4,"hits":3,"remoteHits":2,"savedMin":3,"hitPct":75}'
expect "no command is kept" "$(grep -c token "$P/buildcache.jsonl")" 0
expect "nothing seen" "$(fresh; perf stacks | sed -n 1p)" "No Docker stack was seen in 7 days."

# --- the cloud ---
fresh; mkdir -p "$P/usage"
echo "{\"moved\":$((now - 2 * 86400)),\"stayed\":$((now - 2 * 86400)),\"today\":$((now - 3600))}" > "$DEPLOYS_CONFIG/cloud-move.json"
echo '{"cpu":{"claude":9000},"sessions":{"moved":{"title":"Fix the cart","dir":"shop","cpu":5400,"gbh":12.04},"stayed":{"title":"Docs","dir":"docs","cpu":600,"gbh":1}}}' > "$P/usage/2027-01-13.json"
echo '{"cpu":{"claude":7000,"other":3000},"sessions":{"stayed":{"title":"Docs","dir":"docs","cpu":900,"gbh":1},"s1":{"cpu":4000},"s2":{"cpu":2000},"s3":{"cpu":1000}}}' > "$P/usage/2027-01-15.json"
for i in 1 2 3; do echo "{\"k\":\"next build\",\"s\":$((now - i * 900)),\"d\":$((i * 100)),\"dir\":\"shop\"}"; done > "$P/runs.jsonl"
{ echo '{"at":"2027-01-14T08:03:00Z","platform":"Vercel","name":"Shop","result":"live","seconds":80,"detail":""}'; echo '{"at":"2027-01-14T08:03:00Z","platform":"local","name":"shop","result":"live","seconds":9999,"detail":""}'; } > "$DEPLOYS_JOURNAL"
for i in 1 2 3 4; do echo "{\"t\":$((now - i * 3600)),\"n\":60,\"y\":0,\"r\":0,\"st\":{\"sw\":[10,$((i * 10)),60,50]}}"; done > "$P/hourly.jsonl"
c="$(perf cloud --json)"
expect "moved: only a session that did not go on here, called an estimate" "$(jq -c '[(.moved.sessions | map(.title)), .moved.cpuMin, .moved.gbHours, .moved.estimate]' <<<"$c")" '[["Fix the cart"],90,12,true]'
expect "builds: here against the host" "$(jq -c '.builds' <<<"$c")" '[{"project":"shop","localS":200,"localRuns":3,"hostS":80,"hostRuns":1}]'
expect "energy: kWh from the watts, no cost without a price" "$(jq -c '.energy | [.kWh, .hours, .meanW, .cost]' <<<"$c")" '[0.1,4,25,null]'
perf cloud price 0,40 >/dev/null; expect "with a price" "$(perf cloud --json | jq -c '.energy | [.pricePerKWh, .cost]') $(perf cloud | grep -c 'costs 0.04 at 0.4 per kWh')" '[0.4,0.04] 1'
from() { lib_cloud perfcloud_from "$now" 30 '{}' "$(jq -c '[. + {day: "2027-01-15"}]' "$P/usage/2027-01-15.json")" '[]' '[]' '[]' null "$1"; }
# shellcheck source=/dev/null
lib_cloud() { ( . ./lib/perf.sh; . ./lib/x-perf-usage.sh; . ./lib/x-perf-cloud.sh; "$@" ); }
expect "these sessions use most of the CPU: move them?" "$(from '[{"id":"s1","title":"One","folder":"shop","fit":true},{"id":"s2","title":"Two","folder":"blog","fit":true},{"id":"s3","title":"Xcode","folder":"app","fit":false}]' | jq -c '.suggestion | [.sharePct, (.sessions | map(.title))]')" '[60,["One","Two"]]'
expect "no suggestion for a small share" "$(from '[{"id":"s2","title":"Two","folder":"blog","fit":true}]' | jq -c .suggestion)" null
expect "nothing was moved by looking" "$(jq -c 'keys' "$DEPLOYS_CONFIG/cloud-move.json")" '["moved","stayed","today"]'

echo
if [ "$fails" = 0 ]; then echo "all perf bench tests passed"; else echo "$fails perf bench test(s) failed"; exit 1; fi
