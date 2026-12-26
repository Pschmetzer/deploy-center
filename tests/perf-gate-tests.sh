#!/bin/bash
# Tests for the log of the load brake and the balance of the Mac's protection (lib/x-perf-gate.sh, lib/x-perf-balance.sh):
# `deploys perf gate-stats|balance|calibrate`. Made-up process lists, logs and history; nothing real is stopped or started.
# Run: bash tests/perf-gate-tests.sh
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_PERF_NOTIFY_CMD=true
export DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions" DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG/perf" "$DEPLOYS_LOCAL_SESSIONS_DIR"
P="$DEPLOYS_CONFIG/perf"
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"; export DEPLOYS_PERF_FIXTURE="$fx"
echo '{"stagger":0,"pollEvery":1,"settle":1}' > "$DEPLOYS_CONFIG/perf.json"
perf() { DEPLOYS_PERF_NOW="$now" bash ./deploys perf "$@"; }
load() { printf '1\n61\n51539607552\n10\n{ %s %s 2.00 }\ntotal = 8192.00M  used = 1024.00M  free = 7168.00M  (encrypted)\n' "$1" "$1" > "$fx/sysctl"; }
last() { tail -n 1 "$P/gate.jsonl" | jq -c "$1"; }

# --- the log: every way a command leaves the brake ---
load 2.00; printf '1 1 100 /sbin/launchd\n' > "$fx/ps"
perf wait; expect "room: exit 0" "$?" "0"
expect "a command that starts at once" "$(last '[.k,.r,.l,.w <= 2,.q]')" '["normal","pass","green",true,0]'
expect "the line names no command and no folder" "$(last 'keys')" '["k","l","l0","q","r","t","w"]'
perf gate --light -- true; expect "gate --light is logged too" "$(last '[.k,.r]')" '["light","pass"]'
perf gate -- bash -c 'exit 7'; expect "gate keeps the exit code of its command" "$?" "7"
load 50.00
printf '{"level":"red","time":%s}\n' "$(date +%s)" > "$P/status.json"
perf wait --max-wait 2 2>/dev/null; expect "a red Mac: exit 75" "$?" "75"
expect "refused is logged with the wait and the levels" "$(last '[.r,.l0,.l,.w >= 2]')" '["refused","red","red",true]'
perf wait --max-wait 1 --fail-open --quiet; expect "--fail-open: exit 0" "$?" "0"
expect "a start on a red Mac" "$(last .r)" '"failopen"'
bash lib/perf.sh wait --max-wait 1 2>/dev/null; expect "the hook runs lib/perf.sh on its own: same exit code" "$?" "75"
expect "and its commands are in the log" "$(wc -l < "$P/gate.jsonl" | tr -d ' ')$(last .r)" '6"refused"'
load 15.00
perf wait --max-wait 2 --quiet; expect "load alone, nothing heavy running: starts at once" "$?$(last '[.r,.w <= 1,.l]')" '0["pass",true,"yellow"]'
printf '900 1 100000 node /w/a/node_modules/.bin/tsc --noEmit\n' >> "$fx/ps"
perf wait --max-wait 2 --quiet; expect "over the limit, not red: starts after the wait" "$?$(last .r)" '0"anyway"'
( sleep 3; load 2.00 ) &
perf wait --max-wait 60 --quiet; expect "waited, then room" "$?$(last '[.r,.w >= 2]')" '0["waited",true]'
wait
printf '1 1 100 /sbin/launchd\n' > "$fx/ps"
n="$(wc -l < "$P/gate.jsonl")"
perf wait --nonsense 2>/dev/null; expect "a wrong option is no command" "$?$(( $(wc -l < "$P/gate.jsonl") - n ))" "20"
DEPLOYS_PERF_GATE=0 perf wait; expect "nor is one with the gate switched off" "$?$(( $(wc -l < "$P/gate.jsonl") - n ))" "00"
date +%s | awk '{print $1 + 600}' > "$P/brake-paused-until"
load 50.00; perf wait; expect "the brake paused by hand" "$?$(last .r)" '0"paused"'
rm -f "$P/brake-paused-until"; load 2.00
if [ "$(id -u)" = 0 ]; then echo "skip a log that cannot be written (runs as root)"
else chmod 400 "$P/gate.jsonl"; perf wait 2>/dev/null; expect "a log that cannot be written stops nothing" "$?" "0"; chmod 600 "$P/gate.jsonl"; fi
case "$(ls -l "$P/gate.jsonl")" in -rw-------*) ok "the log is readable by this user only" ;; *) fail "the log is readable by this user only" "$(ls -l "$P/gate.jsonl")" ;; esac

# --- one query of the gate hook starts few jq processes (status, settings, the round itself) ---
mkdir -p "$tmp/jqbin"; printf '#!/bin/sh\necho x >> "%s/jq.n"\nexec %s "$@"\n' "$tmp" "$(command -v jq)" > "$tmp/jqbin/jq"; chmod +x "$tmp/jqbin/jq"
rm -f "$P/last-admit" "$P/status.json" "$tmp/jq.n"; load 2.00
PATH="$tmp/jqbin:$PATH" bash lib/perf.sh wait; expect "counted query: room" "$?$(last .r)" '0"pass"'
expect "at most 4 jq processes for one query" "$([ "$(wc -l < "$tmp/jq.n")" -le 4 ] && echo yes || wc -l < "$tmp/jq.n")" "yes"
cp "$DEPLOYS_CONFIG/perf.json" "$tmp/perf.json.bak"
printf 'no json' > "$DEPLOYS_CONFIG/perf.json"; rm -f "$P/last-admit"
expect "a broken perf.json counts as empty" "$(bash -c '. lib/perf.sh; perf_conf' | jq -c '[.stagger,.maxWait]')" '[20,"10m"]'
cp "$tmp/perf.json.bak" "$DEPLOYS_CONFIG/perf.json"

# --- the line and the paused brake, once a minute ---
mkdir -p "$P/queue"; : > "$P/queue/1799999990.$$"; echo $((now + 60)) > "$P/brake-paused-until"
printf '1 0 100 0:00.10 1-00:00:00 /sbin/launchd\n' > "$fx/ps-usage"
DEPLOYS_PERF_NOW=$now DEPLOYS_NOW=$now bash ./deploys perf tick
expect "one waits, the brake is paused" "$(cat "$P/gate-min.tsv")" "$(printf '%s\t1\t1' "$now")"
rm -f "$P/queue"/* "$P/brake-paused-until"
DEPLOYS_PERF_NOW=$((now + 60)) DEPLOYS_NOW=$((now + 60)) bash ./deploys perf tick
expect "a minute with nobody in it is not kept" "$(wc -l < "$P/gate-min.tsv" | tr -d ' ')" "1"

# --- gate-stats ---
{ for i in 1 2 3 4 5 6; do echo "{\"t\":$((now - i * 600)),\"w\":0,\"k\":\"light\",\"r\":\"pass\",\"l0\":\"green\",\"l\":\"green\",\"q\":0}"; done
  echo "{\"t\":$((now - 3600)),\"w\":60,\"k\":\"normal\",\"r\":\"waited\",\"l0\":\"red\",\"l\":\"green\",\"q\":1}"
  echo "{\"t\":$((now - 7200)),\"w\":600,\"k\":\"pool\",\"r\":\"refused\",\"l0\":\"red\",\"l\":\"red\",\"q\":0}"
  echo "{\"t\":$((now - 100000)),\"w\":240,\"k\":\"pool\",\"r\":\"failopen\",\"l0\":\"yellow\",\"l\":\"red\",\"q\":0}"
  echo "{\"t\":$((now - 172800)),\"w\":0,\"k\":\"pool\",\"r\":\"paused\",\"l0\":null,\"l\":null,\"q\":0}"
  echo 'broken'; echo "{\"t\":$((now - 90 * 86400)),\"w\":999,\"k\":\"pool\",\"r\":\"waited\"}"; } > "$P/gate.jsonl"
printf '%s\t1\t0\n%s\t3\t0\n%s\t0\t1\n' $((now - 3600)) $((now - 3540)) $((now - 90000)) > "$P/gate-min.tsv"
hist() { local i=0; : > "$P/history.jsonl"; while [ "$i" -lt 30 ]; do echo "{\"t\":$((now - 60 * (30 - i))),\"lvl\":\"$1\",\"lpc\":$2,\"checks\":3,\"w\":3}" >> "$P/history.jsonl"; i=$((i + 1)); done; }
echo '{"checks":{"cap":3}}' > "$P/status.json"
hist yellow 0.3
j="$(perf gate-stats --json)"
expect "ten commands in two days, three waited" "$(jq -c '[.commands,.perDay,.waited,.waitedPct]' <<<"$j")" '[10,5,3,30]'
expect "mean, median and longest wait" "$(jq -c '[.wait.meanS,.wait.medianS,.wait.maxS,.wait.totalS]' <<<"$j")" '[300,240,600,900]'
expect "lost today: only the waits since midnight" "$(jq -c .lostTodayS <<<"$j")" '660'
expect "refused, fail-open, paused, held on a red Mac" "$(jq -c '[.refused,.failOpen,.whilePaused,.heldWhileRed]' <<<"$j")" '[1,1,1,2]'
expect "the histogram has every command once" "$(jq -c '[.histogram[].commands]' <<<"$j")" '[7,0,1,1,0,1]'
expect "the line over the day" "$(jq -c '.queue | [.longest,.minutes,.byHour[0].hour,.byHour[0].mean]' <<<"$j")" '[3,2,7,2]'
expect "minutes with the brake paused" "$(jq -c .brakePausedMin <<<"$j")" '1'
expect "room at the cap and waits: one more" "$(jq -c '.suggestion | [.cap,.maxChecks,.minutesAtCap]' <<<"$j")" '[3,4,30]'
hist red 2.5; expect "overloaded at the cap: one less" "$(perf gate-stats --json | jq -c .suggestion.maxChecks)" '2'
hist yellow 0.8; expect "it fits: no suggestion" "$(perf gate-stats --json | jq -c '.suggestion | [.maxChecks,.why]')" '[null,"the cap fits"]'
rm -f "$P/history.jsonl"; expect "no history: no suggestion" "$(perf gate-stats --json | jq -c .suggestion.maxChecks)" 'null'
expect "perf.json is never written" "$(cat "$DEPLOYS_CONFIG/perf.json")" '{"stagger":0,"pollEvery":1,"settle":1}'
out="$(perf gate-stats)"
case "$out" in *"10 heavy commands, 5 a day; 3 waited (30 %): 5 min on average, 10 min at most"*"exit 75): 1"*) ok "the text says it" ;; *) fail "the text says it" "$out" ;; esac
mv "$P/gate.jsonl" "$tmp/gate.keep"; case "$(perf gate-stats)" in "No heavy command"*) ok "without a log it says so" ;; *) fail "without a log it says so" "$(perf gate-stats)" ;; esac

# --- balance ---
cat > "$P/clean.log.1" <<'L'
2027-01-01 10:00:00 reap: stopped 11 check (hang: over 45 min) after 50 min, 9000 MB, 3 processes, in /w/a: vitest run
2027-01-13 10:00:00 reap: stopped 12 check (hang: over 45 min) after 50 min, 2048 MB, 3 processes, in /w/a: vitest run --note 77777 MB
L
cat > "$P/clean.log" <<'L'
2027-01-14 10:00:00 reap: stopped 13 mcp (orphan: its session is gone) after 20 min, 512 MB, 1 processes, in ?: node server.js
2027-01-14 10:00:05 reap: KILL 13 (did not stop on TERM)
2027-01-14 11:00:00 shed: stopped 14 dev server (no visitors for 40 min, level red), 1024 MB, 2 processes, in /w/b: next dev
2027-01-14 12:00:00 finished: stopped 15 dev server (archived for 30 min), 1536 MB, in /w/b: next dev
2027-01-14 12:10:00 pause: STOP run 900 (4 processes, vitest), load 3 per core
2027-01-14 12:20:00 pause: CONT run 900 (4 processes, room again)
2027-01-14 13:00:00 cpuhog: Big Editor (77) has used a core for 45 min
2027-01-14 15:00:00 cpuhog: Big Editor (78) has used a core for 90 min
2027-01-14 16:00:00 clean: none
L
r=$((now - 1200))
cat > "$P/relief-history.json" <<J
[{"at":$r.5,"action":"quitApp","kind":"app","name":"Big Editor","mb":2048,"loadBefore":3.0,"freeBefore":10},
 {"at":$((r + 60)),"action":"quitApp","kind":"app","name":"Notes","mb":1024,"loadBefore":2.0},
 {"at":$((now - 100)),"action":"pause","kind":"app","name":"Too new","mb":1,"loadBefore":2.0}]
J
echo "{\"t\":$((r + 200)),\"lvl\":\"yellow\",\"lpc\":1.5,\"free\":30}" > "$P/history.jsonl"
cat > "$fx/ps-usage" <<'E'
1 0 100 0:00.10 1-00:00:00 /sbin/launchd
700 1 200000 0:10.00 15:00 /Applications/Big Editor.app/Contents/MacOS/Editor
710 1 200000 0:10.00 30:00 /Applications/Notes.app/Contents/MacOS/Notes
E
run() { echo "{\"k\":\"vitest\",\"s\":$1,\"d\":$2,\"cpu\":$3,\"mb\":500,\"w\":1,\"dir\":\"shop\",\"lvl\":\"$4\",\"lpc\":$5}"; }
{ run $((now - 6 * 3600)) 60 30 green 0.3; run $((now - 3600)) 60 90 green 0.3; run $((now - 3000)) 60 0 green 0.2; } > "$P/runs.jsonl"
b="$(perf balance --json)"
expect "hung runs: the last 7 days, the figure before the command line" "$(jq -c '[.reap.stopped,.reap.gb]' <<<"$b")" '[1,2]'
expect "orphans, shed, finished" "$(jq -c '[.orphans.stopped,.orphans.gb,.shed.stopped,.shed.gb,.finished.stopped,.finished.gb]' <<<"$b")" '[1,0.5,1,1,1,1.5]'
expect "paused runs and brake minutes" "$(jq -c '[.pausedRuns,.brakePausedMin]' <<<"$b")" '[1,1]'
expect "a busy core, by program" "$(jq -c .cpuHogs <<<"$b")" '[{"name":"Big Editor","times":2,"longestMin":90}]'
expect "relief: what the load did, and opened again within 10 min" "$(jq -c '.relief.apps[0] | [.name,.meanMB,.loadChange,.freePctChange,.reopened]' <<<"$b")" '["Big Editor",2048,-1.5,20,1]'
expect "an app that ran on is not opened again" "$(jq -c '.relief.apps[1] | [.name,.reopened,.freePctChange]' <<<"$b")" '["Notes",0,null]'
expect "one that is not 10 min old waits" "$(jq -c .relief.actions <<<"$b")" '2'
perf balance --json >/dev/null; expect "each is noted once" "$(wc -l < "$P/relief-effects.jsonl" | tr -d ' ')" "2"
expect "the night window: 1 of 3 runs, a quarter of the CPU time" "$(jq -c '.night | [.window,.runs,.ofRuns,.cpuPct]' <<<"$b")" '["01:00-06:00",1,3,25]'
case "$(perf balance)" in *"Big Editor: 1x, 2048 MB, load -1.5 per core, free memory +20 points, opened again within 10 min 1x"*) ok "the balance as text" ;; *) fail "the balance as text" "$(perf balance)" ;; esac

# --- calibrate ---
{ for i in 1 2 3 4; do run $((now - i * 1000)) 100 10 green 0.3; done
  for i in 1 2 3 4 5; do run $((now - i * 1000 - 9)) 110 10 yellow 1.2; done
  for i in 1 2 3 4 5; do run $((now - i * 1000 - 19)) 200 10 red 2.6; done
  echo "{\"k\":\"tsc\",\"s\":$((now - 50)),\"d\":999,\"cpu\":5,\"mb\":1,\"dir\":\"shop\",\"lvl\":\"red\",\"lpc\":3}"; } > "$P/runs.jsonl"
c="$(perf calibrate --json)"
expect "a kind without green runs is not compared" "$(jq -c '[.runs,.compared]' <<<"$c")" '[15,14]'
expect "yellow was not slower, red was" "$(jq -c '[.levels[] | [.level,.slowPct,.medianFactor]]' <<<"$c")" '[["green",0,1],["yellow",0,1.1],["red",100,2]]'
expect "the lowest load at which half were slow, not one that slowed nothing" "$(jq -c .suggest <<<"$c")" '{"maxLoadPerCore":2,"redLoadPerCore":null}'
case "$(perf calibrate)" in *"Only a suggestion"*) ok "a suggestion only" ;; *) fail "a suggestion only" "$(perf calibrate)" ;; esac
rm -f "$P/runs.jsonl"; case "$(perf calibrate)" in "Not enough check runs yet"*) ok "nothing to compare: it says so" ;; *) fail "nothing to compare: it says so" "$(perf calibrate)" ;; esac
perf gate-stats --days 0 >/dev/null 2>&1; expect "gate-stats --days 0: usage" "$?" "2"
perf balance --days x >/dev/null 2>&1; expect "balance --days x: usage" "$?" "2"
perf calibrate --foo >/dev/null 2>&1; expect "calibrate --foo: usage" "$?" "2"

[ "$fails" = 0 ] && echo "all perf gate tests passed" || { echo "$fails perf gate test(s) failed"; exit 1; }
