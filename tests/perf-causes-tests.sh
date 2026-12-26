#!/bin/bash
# Tests for who uses the Mac and why it was full (lib/x-perf-usage.sh, lib/x-perf-causes.sh): the minute sampler of the
# perf agent, `deploys perf usage|commands|causes|at|builds`. Made-up process lists, sessions and journal; nothing real.
# Run: bash tests/perf-causes-tests.sh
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
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
perf() { bash ./deploys perf "$@"; }
printf '{"pid":500,"sessionId":"aaaa","cwd":"/work/shop/.claude/worktrees/w1","name":"Fix the cart","startedAt":0}' > "$DEPLOYS_LOCAL_SESSIONS_DIR/500.json"
printf '{"pid":600,"sessionId":"bbbb","cwd":"/work/blog","name":"Write a post","startedAt":0}' > "$DEPLOYS_LOCAL_SESSIONS_DIR/600.json"
load() { printf '1\n61\n51539607552\n10\n{ %s %s 2.00 }\ntotal = 8192.00M  used = 1024.00M  free = 7168.00M  (encrypted)\n' "$1" "$1" > "$fx/sysctl"; }
cat > "$fx/usagecwd" <<'E'
p510
n/work/shop/.claude/worktrees/w1
p520
n/work/shop
E
# tick <minute> <load> and the process list on stdin: pid ppid rss-KB cpu-time etime args
tick() { local m="$1"; load "$2"; cat > "$fx/ps-usage"; awk '{ $4 = ""; $5 = ""; print }' "$fx/ps-usage" > "$fx/ps"
  DEPLOYS_PERF_NOW=$((now + m * 60)) DEPLOYS_NOW=$((now + m * 60)) bash ./deploys perf tick; }

base_ps() { cat <<E
500 1 1048576 $1 3:0$4:00 /Users/you/.local/share/claude/versions/2.1.0 --resume
600 1 524288 $2 3:0$4:00 claude
700 1 200000 $3 5:0$4:00 /Applications/Big Editor.app/Contents/MacOS/Editor /work/secret.txt
800 1 20000 0:01.00 0:30 /bin/bash /opt/x/deploys perf tick
E
}
base_ps 10:00.00 5:00.00 20:00.00 0 | tick 0 2
expect "the first look has nothing to compare with" "$(jq -c '.cpu.claude' "$P/usage/2027-01-15.json")" 0
{ base_ps 10:06.00 5:03.00 20:30.00 1
  echo '510 500 100000 0:01.00 0:50 npm run test'
  echo '511 510 5242880 1:40.00 0:49 node /work/shop/node_modules/.bin/vitest run --maxWorkers=8'
  echo '520 500 100000 1:20.00 0:40 node /work/shop/node_modules/.bin/vitest run --maxWorkers=8'; } | tick 1 50
u="$(DEPLOYS_PERF_NOW=$((now + 60)) perf usage --json)"
expect "CPU time goes to the session above the process" "$(jq -c '[.sessions[] | [.title, .folder, .cpuMin]]' <<<"$u")" '[["Fix the cart","shop",3.1],["Write a post","blog",0.1]]'
expect "an app of its own is neither Claude nor Deploy Center" "$(jq -c '[.cpuMin.other, .otherSharePct, .apps[0]]' <<<"$u")" '[0.5,14,{"name":"Big Editor","cpuMin":0.5}]'
expect "no argument and no path is kept" "$(cat "$P"/usage/*.json "$P/usage-live.json" "$P/causes.jsonl" | grep -cE 'secret|/work')" 0
expect "the cause of the spike: the checks by kind and folder" "$(jq -c '[.what, .by, .lvl, .n]' "$P/causes.jsonl")" '["2x vitest in shop","cpu","red",2]'
expect "the journal names it once" "$(jq -r 'select(.result == "note") | "\(.platform) \(.name): \(.detail)"' "$DEPLOYS_JOURNAL")" "local shop: Mac peak at 08:01 (load 5 per core), cause: 2x vitest in shop"
{ base_ps 10:12.00 5:06.00 20:31.00 2
  echo '510 500 100000 0:01.00 1:50 npm run test'
  echo '511 510 5242880 4:00.00 1:49 node /work/shop/node_modules/.bin/vitest run --maxWorkers=8'
  echo '900 600 100000 0:20.00 0:30 node /work/blog/node_modules/.bin/tsc --noEmit'; } | tick 2 50
expect "the same cause again: noted, not a second journal line (cooldown)" "$(wc -l < "$P/causes.jsonl" | tr -d ' ') $(grep -c 'Mac peak' "$DEPLOYS_JOURNAL")" "2 1"
expect "a finished run is written down" "$(jq -c '[.k, .d, .cpu, .dir, .sid, .w, .lvl]' "$P/runs.jsonl")" '["vitest",70,80,"shop","aaaa",2,"red"]'
base_ps 10:12.00 5:06.00 21:31.00 3 | tick 3 2
expect "a quiet minute has no cause" "$(wc -l < "$P/causes.jsonl" | tr -d ' ')" 2
expect "npm run test with vitest below it is vitest, with its peak RAM and all its CPU" "$(jq -c 'select(.cpu > 200) | [.k, .d, .cpu, .mb, .w]' "$P/runs.jsonl")" '["vitest",140,241,5217,2]'
export DEPLOYS_PERF_NOW=$((now + 200))
u="$(perf usage --json)"
expect "test runs count for their session, a tsc does not" "$(jq -c '[.sessions[] | [.folder, .tests]]' <<<"$u")" '[["shop",2],["blog",0]]'
expect "per project" "$(jq -c '[.projects[] | [.folder, .sessions, .tests]]' <<<"$u")" '[["shop",1,2],["blog",1,0]]'
expect "the text ranks by title, never by process id" "$(perf usage | sed -n 2p | grep -c 'Fix the cart — shop .* 2 test runs')" 1
c="$(perf causes --json)"
expect "causes: minutes per cause" "$(jq -c '[.minutes, (.causes[0] | .what, .minutes, .red, .peakLoad)]' <<<"$c")" '[2,"2x vitest in shop",2,2,5]'

echo '{"at":"2027-01-15T08:05:00Z","platform":"Vercel","name":"docs","result":"skipped","seconds":null,"detail":"nothing new"}' >> "$DEPLOYS_JOURNAL"
a="$(perf at 08:01 --json)"
expect "at: the level of that minute" "$(jq -c '[.history.level, .history.loadPerCore]' <<<"$a")" '["red",5]'
expect "at: the runs with folder and session" "$(jq -c '[.runs[] | [.kind, .folder, .session]] | unique' <<<"$a")" '[["tsc","blog","Write a post"],["vitest","shop","Fix the cart"]]'
expect "at: the cause and the journal" "$(jq -c '[.causes[0].what, .journal[0].name]' <<<"$a")" '["2x vitest in shop","docs"]'
printf '2027-01-15 08:02:10 shed: stopped 77 dev server (idle), 300 MB, 1 processes, in %s/shop: next dev\n2027-01-15 08:02:11 clean: none\n2027-01-15 05:00:00 reap: stopped 1\n' "$HOME" > "$P/clean.log"
expect "at: what the agent stopped then, without the home folder" "$(perf at 08:01 --json | jq -c .log)" '["2027-01-15 08:02:10 shed: stopped 77 dev server (idle), 300 MB, 1 processes, in ~/shop: next dev"]'
expect "at: a time later than now is yesterday's" "$(perf at 23:10 | head -n 1)" "The Mac on 2027-01-14 at 23:10: no history line (it keeps 24 hours; the Mac may have slept)"
expect "at: with a date" "$(perf at 2027-01-15 08:00 --json | jq .time)" "$now"
refused() { local rc=0; perf "$@" >/dev/null 2>&1 || rc=$?; expect "perf $* is a wrong call" "$rc" 2; }
refused at; refused at 25:00; refused at 2027-01-15 23:00; refused usage --days 0; refused commands --days x; refused causes --since x; refused builds --nope

# Per kind of command: median, P95, and a factor only from five runs on.
: > "$P/runs.jsonl"
for i in 1 2 3 4 5 6; do echo "{\"k\":\"vitest\",\"s\":$((now - i * 1000)),\"d\":$((i * 100)),\"cpu\":$((i * 100)),\"mb\":900,\"w\":2,\"dir\":\"shop\"}"; done >> "$P/runs.jsonl"
echo "{\"k\":\"tsc\",\"s\":$((now - 50)),\"d\":60,\"cpu\":240,\"mb\":5000,\"w\":1,\"dir\":\"shop\"}
{\"k\":\"tsc\",\"s\":$((now - 60)),\"d\":9999,\"cpu\":1,\"mb\":1,\"w\":1,\"part\":true}" >> "$P/runs.jsonl"
c="$(perf commands --json)"
expect "commands: median, P95, CPU, peak RAM" "$(jq -c '.kinds[0] | [.kind, .runs, .medianS, .p95S, .medianCpuS, .peakMB]' <<<"$c")" '["vitest",6,350,600,350,900]'
expect "commands: predicted against measured, and the factor to consider" "$(jq -c '.kinds[0] | [.predicted, .measured, .suggest]' <<<"$c")" '[2,0.25,0.13]'
expect "commands: over 4 GB counts two; one run is no suggestion; a run seen halfway is left out" "$(jq -c '.kinds[1] | [.kind, .runs, .measured, .suggest]' <<<"$c")" '["tsc",1,2,null]'
expect "the gate's settings are untouched" "$(cat "$DEPLOYS_CONFIG/perf.json")" '{"stagger":0,"pollEvery":1}'

# Deploys with the load at their start: the start is the line's time less its build seconds.
{ echo '{"at":"2027-01-15T08:03:00Z","platform":"Vercel","name":"shop","result":"live","seconds":120,"detail":""}'
  echo '{"at":"2027-01-15T08:03:05Z","platform":"Vercel","name":"blog","result":"failed","seconds":null,"detail":""}'
  echo '{"at":"2027-01-15T08:03:05Z","platform":"cli","name":"disk","result":"live","seconds":null,"detail":""}'
  echo '{"at":"2027-01-10T08:03:05Z","platform":"Vercel","name":"old","result":"live","seconds":null,"detail":""}'; } >> "$DEPLOYS_JOURNAL"
before="$(cksum < "$DEPLOYS_JOURNAL")"
b="$(perf builds --json)"
expect "builds: the load at the start, cleanups and old lines left out" "$(jq -c '[.entries[] | [.name, .result, .level, .loadPerCore]]' <<<"$b")" '[["blog","failed","green",0.2],["shop","live","red",5]]'
expect "builds: per level" "$(jq -c '[.byLevel[] | [.level, .starts, .failed, .medianS]]' <<<"$b")" '[["green",1,1,null],["red",1,0,120]]'
expect "builds: a second look adds nothing, the journal is not changed" "$(perf builds --json | jq '.entries | length') $([ "$(cksum < "$DEPLOYS_JOURNAL")" = "$before" ] && echo same)" "2 same"

# `perf why`: one sentence on what slows the Mac now.
. lib/x-perf-causes.sh
rows='[{"session":"aaaa1111","folder":"shop","state":"working","alive":true,"stuck":true,"cpu":612,"calls":[{"pid":7,"ageS":2400,"command":"npm test"},{"pid":8,"ageS":5,"command":"git status"}]},
  {"session":"bbbb2222","folder":"blog","state":"working","alive":true,"stuck":false,"cpu":900,"calls":[]}]'
w="$(perfwhy_from "$rows" '[{"sid":"aaaa1111","k":"vitest","s":0,"seen":1000,"cpu":50}]' null 1000)"
expect "why: the hanging session comes first, with its run, cores and minutes" "$(jq -c '[.kind, .folder, .run, .cores, .minutes, .stuck, [.calls[].pid]]' <<<"$w")" '["session","shop","vitest",6,40,true,[7]]'
expect "why: an idle session is no cause" "$(perfwhy_from '[{"session":"c","folder":"x","state":"working","alive":true,"stuck":true,"cpu":3,"calls":[]}]' '[]' null 1000 | jq -r .kind)" none
expect "why: else the spike of the last minutes" "$(perfwhy_from '[]' '[]' '{"t":880,"what":"Big Editor"}' 1000 | jq -c '[.kind, .what, .agoMin]')" '["cause","Big Editor",2]'
expect "why: an old spike is not now" "$(perfwhy_from '[]' '[]' '{"t":1,"what":"Big Editor"}' 1000 | jq -r .kind)" none
expect "why: the command, without sessions" "$(DEPLOYS_PERF_NOW=$((now + 86400)) perf why)" "Nothing is slowing the Mac down right now."

echo
if [ "$fails" = 0 ]; then echo "all perf causes tests passed"; else echo "$fails perf causes test(s) failed"; exit 1; fi
