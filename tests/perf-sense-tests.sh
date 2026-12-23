#!/bin/bash
# Tests for the sensors in the minute line of the perf agent (lib/x-perf-sense.sh): CPU, compressor, disk, network, GPU, battery,
# speed limit, system services, simulators, test browsers, the sizes once a day. Made-up outputs of the macOS programs
# (tests/fixtures/perf-sense); nothing real is read. Run: bash tests/perf-sense-tests.sh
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
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_PERF_NOTIFY_CMD=true DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_CONFIG="$tmp/config"
P="$DEPLOYS_CONFIG/perf"; mkdir -p "$HOME" "$P"
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"; cp tests/fixtures/perf-sense/* "$fx/"; export DEPLOYS_PERF_FIXTURE="$fx"
# shellcheck source=/dev/null
lib() { ( export json=0; for f in lib/perf.sh lib/perfclean.sh lib/disk.sh lib/x-perf-report.sh lib/x-perf-usage.sh lib/x-perf-store.sh lib/x-perf-sense.sh; do . "./$f"; done; "$@" ); }
sense() { lib perfsense_line "{\"t\":$1,\"lvl\":\"green\"}"; }

# --- one line ---
echo "$now $((now - 7200))" > "$P/clock.tsv"
first="$(sense "$now")"
expect "CPU: the second look of iostat, not the mean since the start" "$(jq -c '[.cu, .cs, .ci]' <<<"$first")" '[31,12,57]'
expect "GPU and compressor" "$(jq -c '[.gpu, .cmp]' <<<"$first")" '[18,2048]'
expect "the first line has no rates: null, not 0" "$(jq -c '[.pi, .po, .dr, .dw, .ni, .no]' <<<"$first")" '[null,null,null,null,null,null]'
expect "battery: charge, no mains, watts out of it, watts of the whole Mac" "$(jq -c '[.bat, .ac, .bw, .sw]' <<<"$first")" '[74,0,-24,21.5]'
expect "speed limit, processes, threads, uptime" "$(jq -c '[.lim, .np, .nt, .up]' <<<"$first")" '[80,5,2894,7200]'
expect "Spotlight, Time Machine and XProtect as groups of their own" "$(jq -c '[.spot, .tm, .xp]' <<<"$first")" '[69.5,3.5,0]'
expect "open simulators and test browsers, never your own Chrome" "$(jq -c '[.sim, .tb]' <<<"$first")" '[1,1]'
expect "each with age and the memory of its tree" "$(jq -c '[.sims[0] | .name, .ageMin, .mb], [.browsers[0] | .name, .ageMin, .mb]' "$P/open.json" | tr '\n' ' ')" '["Test Phone 17",90,1000] ["Chrome Headless Shell",1560,200] '
# One minute later: 600 MB written, 60 MB read, 120 MB in, 6400 page-ins.
sed -i.bak 's/1001258291200/1001887436800/; s/2000629145600/2000692060160/' "$fx/ioblock"
sed -i.bak 's/5062914560/5188743680/' "$fx/netstat"; sed -i.bak 's/1006400\./1012800./' "$fx/vm_stat"
second="$(sense $((now + 60)))"
expect "rates since the line before" "$(jq -c '[.dr, .dw, .ni, .no, .pi, .po]' <<<"$second")" '[1,10,2,0,100,0]'
expect "what was written today is added up" "$(cat "$P/sense-written")" "2027-01-15 600"
expect "after a gap: no rate, but the volume counts" "$(sed -i.bak 's/1001887436800/1002936012800/' "$fx/ioblock"; sense $((now + 4000)) | jq -c '[.dw, .ni]') $(cat "$P/sense-written")" '[null,null] 2027-01-15 1600.0'
expect "after a restart the counters begin again" "$(sed -i.bak 's/1002936012800/104857600/; s/2000692060160/5/' "$fx/ioblock"; sense $((now + 4060)) | jq -c '[.dr, .dw]') $(cat "$P/sense-written")" '[null,null] 2027-01-15 1700.0'
sed -i.bak 's/"ExternalConnected" = No/"ExternalConnected" = Yes/; s/"InstantAmperage" = .*/"InstantAmperage" = 1500/; s/"SystemLoad"=21500,//' "$fx/iobatt"
expect "on mains: charging, the Mac's own watts not known" "$(sense $((now + 4120)) | jq -c '[.ac, .bw, .sw]')" '[1,18,null]'
for f in iostat vm_stat ioblock ioaccel iobatt netstat therm pscpu ps-open topline; do : > "$fx/$f"; done
gone="$(sense $((now + 9000)))"
expect "no source answers: every key is there and null" "$(jq -c '[.cu, .gpu, .cmp, .dr, .ni, .np, .nt, .bat, .ac, .bw, .sw, .lim, .spot, .sim, .tb] | unique' <<<"$gone")" '[null]'
expect "a line with everything stays short" "$([ "${#second}" -lt 420 ] && echo yes)" yes
expect "a broken line comes back as it was" "$(lib perfsense_line nonsense)" nonsense
echo "Note: No thermal warning level has been recorded" > "$fx/therm"
expect "a Mac without a speed limit says null" "$(sense $((now + 9060)) | jq -c .lim)" null

# --- the agent, and the sizes once a day ---
cp tests/fixtures/perf-sense/* "$fx/"
echo "{\"time\":$now,\"caches\":[{\"path\":\"~/.npm/_cacache\",\"mb\":900}]}" > "$P/caches.json"
printf '2027-01-14 51200.5\n2027-01-15 7\n' > "$P/sense-written"
DEPLOYS_PERF_NOW=$now DEPLOYS_NOW=$now bash ./deploys perf tick
expect "the agent's line has the sensors" "$(tail -n 1 "$P/history.jsonl" | jq -c '[.lvl, .cu, .gpu]')" '["green",31,18]'
expect "the agent's line stays under 1200 bytes" "$([ "$(tail -n 1 "$P/history.jsonl" | wc -c)" -lt 1200 ] && echo yes)" yes
expect "the sizes of the day before" "$(jq -c '[.d, .ssdMB, .ssdTotalTB, .dockerImagesMB, .dockerBuildMB, .caches[0].mb]' "$P/sizes.jsonl")" '["2027-01-14",51200.5,6.32,43520,8192,900]'
DEPLOYS_PERF_NOW=$((now + 60)) DEPLOYS_NOW=$((now + 60)) bash ./deploys perf tick
expect "once a day only" "$(wc -l < "$P/sizes.jsonl" | tr -d ' ')" 1
expect "the next line says what the run before cost" "$(tail -n 1 "$P/history.jsonl" | jq '.own > 0 and .own < 60000')" true

echo
if [ "$fails" = 0 ]; then echo "all perf sense tests passed"; else echo "$fails perf sense test(s) failed"; exit 1; fi
