#!/bin/bash
# Tests for the performance guard (lib/perf.sh, lib/perfclean.sh, integrations/claude-code/hooks/perf-gate.sh).
# Made-up outputs of sysctl, vm_stat, ps, lsof and launchctl in tests/fixtures/perf-guard (DEPLOYS_PERF_FIXTURE):
# no real process is read or stopped, nothing is installed. Run: bash tests/perf-guard-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"
export DEPLOYS_PERF_FIXTURE="$fx"
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
perf() { bash lib/perf.sh "$@"; }
setsys() { printf '%s\n%s\n51539607552\n14\n{ %s 2.50 2.00 }\ntotal = 8192.00M  used = %s  free = 1.00M  (encrypted)\n' "$1" "$2" "$3" "$4" > "$fx/sysctl"; }

# --- status ---
j="$(perf status --json)"
expect "green on a quiet Mac" "$(jq -c '[.level, .admit]' <<<"$j")" '["green",true]'
expect "one Claude session (the disclaimer wrapper is not one)" "$(jq -r .claudeSessions <<<"$j")" "1"
expect "two heavy checks: tsc and next build, not its worker or the shell" "$(jq -c '.checks | [.running, .weight, .cap]' <<<"$j")" '[2,2,3]'
# Weight: a check run costs what its worker pool costs (workers / 4), a big-heap tsc 2, a plain eslint 1.
cp "$fx/ps" "$fx/ps.keep"
cat > "$fx/ps" <<'ROWS'
  501     1 100000 /bin/zsh -c npm run test
  502   501  50000 npm run test
  503   502  10000 sh -c vitest run
  504   503 300000 node /w/a/node_modules/.bin/vitest run
  505   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  506   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  507   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  508   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  509   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  510   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  511   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  512   504 200000 node /w/a/node_modules/vitest/dist/workers/forks.js
  520     1 100000 node --max-old-space-size=8192 /w/b/node_modules/.bin/tsc -b
  530     1 100000 node /w/c/node_modules/.bin/vitest run --maxWorkers=50%
  540     1 100000 node /w/d/node_modules/.bin/jest -w 2
  550     1 100000 node /w/e/node_modules/.bin/vitest run
  560     1 100000 node /w/f/node_modules/.bin/eslint .
ROWS
jw="$(DEPLOYS_PERF_NORECORD=1 perf status --json)"
w() { jq -r --argjson p "$1" '.checks.runs[] | select(.pid == $p) | "\(.weight) \(.workers)"' <<<"$jw"; }
expect "weight: npm run test with 8 vitest workers is one run of weight 2" "$(w 502)" "2 8"
expect "weight: tsc -b with an 8 GB heap is 2" "$(w 520)" "2 0"
expect "weight: --maxWorkers=50% on 14 cores is 7 workers" "$(w 530)" "1.75 7"
expect "weight: jest -w 2 is one ordinary check" "$(w 540)" "1 2"
expect "weight: vitest without a flag or workers seen: cores - 1" "$(w 550)" "3.25 13"
expect "weight: eslint is 1" "$(w 560)" "1 0"
expect "weight: six runs, weight 11 over the cap holds" "$(jq -c '[.checks.running, .checks.weight, .admit]' <<<"$jw")" '[6,11,false]'
expect "weight: the hold names it" "$(jq -r '.hold[]' <<<"$jw" | grep -c 'weight 11, cap 3')" "1"
mv "$fx/ps.keep" "$fx/ps"
# Compiler and pytest runs count against the cap too; an editor's background builds and `cargo run` do not.
cp "$fx/ps" "$fx/ps.keep"
cat > "$fx/ps" <<'ROWS'
  601     1  50000 /Users/you/.cargo/bin/cargo +nightly build --release
  602   601 900000 /Users/you/.rustup/bin/rustc --crate-name shop
  610     1  50000 /usr/local/bin/go test ./...
  620     1  50000 /usr/bin/swift build -c release
  621   620 400000 /usr/bin/swift-build -c release
  630     1  90000 /usr/bin/python3 -m pytest -q
  640     1  90000 /usr/local/bin/docker compose build
  650     1  50000 cargo check --message-format=json
  651     1  50000 /usr/bin/swift-build --experimental-prepare-for-indexing
  652     1  50000 cargo run
  653     1  50000 python3 server.py --name pytest
  654     1  50000 docker compose up --build
  655     1  50000 grep -rn go test
ROWS
jb="$(DEPLOYS_PERF_NORECORD=1 perf status --json)"
expect "builds: cargo, go, swift, pytest and docker build count, one per tree" "$(jq -c '[.checks.runs[].pid] | sort' <<<"$jb")" '[601,610,620,630,640]'
expect "builds: five of them fill the cap" "$(jq -c '[.checks.weight, .admit]' <<<"$jb")" '[5,false]'
cat > "$fx/ps" <<'ROWS'
  660     1  90000 /w/.venv/bin/python3 /w/.venv/bin/mypy src
  661     1  90000 python3 -m mypy app
  662     1  90000 node /w/node_modules/.bin/pyright
  663     1  90000 node /w/node_modules/pyright/langserver.index.js --stdio
  664     1  90000 /usr/bin/python3 /usr/bin/dmypy daemon
ROWS
expect "builds: mypy and pyright count, a language server does not" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c '[.checks.runs[].pid] | sort')" '[660,661,662]'
cat > "$fx/ps" <<'ROWS'
  670     1  90000 /opt/homebrew/bin/deno test -A
  671     1  90000 /usr/local/share/dotnet/dotnet test
  672     1  90000 /usr/bin/ruby3.2 /w/bin/rspec spec
  673     1  90000 /usr/lib/erlang/bin/beam.smp -- -root /usr/lib/erlang -- -extra /usr/bin/mix test
  674     1  90000 /f/bin/cache/dart-sdk/bin/dart --disable-dart-dev /f/bin/cache/flutter_tools.snapshot test
  675     1  90000 /usr/bin/java -Dorg.gradle.appname=gradlew -classpath /w/gradle/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain :app:test
  676     1  90000 /usr/bin/java -classpath /m/boot/plexus-classworlds.jar org.codehaus.plexus.classworlds.launcher.Launcher -q package
  677     1  90000 node /w/node_modules/.bin/vite build
  678     1  90000 node /w/node_modules/.bin/vue-tsc --noEmit
  679     1  90000 python3 -m unittest
  680     1  90000 /usr/bin/java -Xmx2g org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.10
  681     1  90000 /usr/local/share/dotnet/dotnet watch test
  682     1  90000 /usr/local/share/dotnet/dotnet exec /sdk/MSBuild.dll /nodeReuse:true
  683     1  90000 node /w/node_modules/.bin/vite build --watch
  684     1  90000 node /w/node_modules/.bin/vite
  685     1  90000 /f/bin/cache/dart-sdk/bin/dart /f/bin/cache/flutter_tools.snapshot daemon
  686     1  90000 /opt/homebrew/bin/deno run -A server.ts
ROWS
expect "builds: every runner the hook holds counts; watchers and daemons do not" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c '[.checks.runs[].pid] | sort')" '[670,671,672,673,674,675,676,677,678,679]'
eval "$(sed -n "/^PERF_AWK_FN='/,/^'/p" lib/perf.sh)"
expect "builds: not what reap stops" "$(awk "$PERF_AWK_FN"'BEGIN { print ischeck("cargo build"), ischeck("go test ./..."), ischeck("python3 -m pytest") }')" "0 0 0"
mv "$fx/ps.keep" "$fx/ps"
# Names come from the program's path: spaces stay, a simulator or a dev build is told apart.
cp "$fx/ps" "$fx/ps.keep"
printf '601 1 900000 /Applications/Deploy Center.app/Contents/MacOS/Deploy Center --x\n602 1 800000 /u/Library/Developer/CoreSimulator/Devices/A/My App.app/My App\n603 1 700000 /w/My Apps/DerivedData/x/Demo\n' > "$fx/ps"
printf '  601 /Applications/Deploy Center.app/Contents/MacOS/Deploy Center\n  602 /u/Library/Developer/CoreSimulator/Devices/A/My App.app/My App\n  603 /w/My Apps/DerivedData/x/Demo\n' > "$fx/ps-comm"
expect "names: the whole program name, simulator and build marked" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -r '[.top[].name] | join("|")')" "Deploy Center|My App (Simulator)|Demo (Build)"
# A title a program gave itself holds its arguments: never shown as the name.
printf '601 1 900000 npm exec acme-mcp --api-key=made-up\n' > "$fx/ps"; printf '  601 npm exec acme-mcp --api-key=made-up\n' > "$fx/ps-comm"
expect "names: no arguments from a process title" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -r '[.top[].name] | join("|")')" "npm"
rm "$fx/ps-comm"; mv "$fx/ps.keep" "$fx/ps"
expect "groups by memory" "$(jq -r '.groups[0].key' <<<"$j")" "checks"
expect "the MCP server is grouped" "$(jq -r '[.groups[] | select(.key == "mcp") | .count][0]' <<<"$j")" "1"
expect "swap free in MB" "$(jq -r .swap.freeMB <<<"$j")" "7168"
expect "no swap rate without an earlier sample" "$(jq -r .swap.swapoutMBPerMin <<<"$j")" "null"
expect "a sample was recorded" "$(wc -l < "$DEPLOYS_CONFIG/perf/samples.tsv" | tr -d ' ')" "1"
expect "text: first line" "$(perf status | head -n 1)" "Performance: GREEN"

# Sessions: a native install (versions folder), a Homebrew `claude` that starts it (counted once), npm's cli.js, a
# session file whose pid ps lists under another name (pid reused: not one), and one of a pid that is gone.
fx2="$tmp/fx2"; cp -R "$fx" "$fx2"; sd="$tmp/sessions"; mkdir -p "$sd"
cat >> "$fx2/ps" <<'PS'
  120     1  30000 /opt/homebrew/bin/claude --resume
  121   120 300000 /Users/you/.local/share/claude/versions/2.1.9 --resume
  122     1 200000 node /opt/lib/node_modules/@anthropic-ai/claude-code/cli.js
PS
for p in 101 121 109 999; do echo '{}' > "$sd/$p.json"; done
j2="$(DEPLOYS_PERF_FIXTURE="$fx2" DEPLOYS_LOCAL_SESSIONS_DIR="$sd" DEPLOYS_PERF_NORECORD=1 perf status --json)"
expect "sessions: desktop, native via Homebrew once, npm; not a reused or gone pid" "$(jq -r .claudeSessions <<<"$j2")" "3"

# swap-out rate: 1000 pages of 16 KB in 60 s = 15.6 MB/min
now="$(date +%s)"
printf '%s 1000\n' "$((now - 60))" > "$DEPLOYS_CONFIG/perf/samples.tsv"
setsys 2 40 3.10 1024.00M
j="$(DEPLOYS_PERF_NOW=$now DEPLOYS_PERF_NORECORD=1 perf status --json)"
expect "rate from the stored sample" "$(jq -r .swap.swapoutMBPerMin <<<"$j")" "15.6"
expect "warn, slow swap, free swap: yellow but admitted" "$(jq -c '[.level, .admit]' <<<"$j")" '["yellow",true]'
printf '%s 0\n' "$((now - 60))" > "$DEPLOYS_CONFIG/perf/samples.tsv"
j="$(DEPLOYS_PERF_NOW=$now DEPLOYS_PERF_NORECORD=1 perf status --json)"
expect "warn and swapping 31 MB/min: held" "$(jq -c '[.level, .admit]' <<<"$j")" '["yellow",false]'
setsys 4 40 3.10 1024.00M
expect "critical pressure is red" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c '[.level, .admit]')" '["red",false]'
setsys 1 40 60.00 1024.00M
expect "load over 4 per core is red" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -r .level)" "red"
setsys 1 61 3.10 1024.00M
echo '{"stagger":0,"pollEvery":1,"maxChecks":2}' > "$DEPLOYS_CONFIG/perf.json"
expect "the cap on running checks holds" "$(DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c '[.admit, .checks.cap]')" '[false,2]'
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"

# --- load alone, with nothing heavy running ---
cp "$fx/ps" "$fx/ps.keep"
busy() { printf '%s\n61\n51539607552\n14\n{ 21.00 21.00 2.00 }\ntotal = 8192.00M  used = 1024.00M  free = 7168.00M  (encrypted)\n' "$1" > "$fx/sysctl"; }
st() { DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c '[.level, .admit, (.hold | length)]'; }
busy 1
expect "load alone holds next to a running check" "$(st)" '["yellow",false,1]'
expect "load next to a check: waits, then starts anyway" "$(perf wait --max-wait 0 2>&1 | grep -c 'load 21 is over.*starting anyway')" "1"
printf '1 1 100 /sbin/launchd\n' > "$fx/ps"
expect "load alone, no heavy check: admitted, the level stays yellow" "$(st)" '["yellow",true,0]'
expect "load alone, no heavy check: starts at once" "$(perf wait --max-wait 0 2>&1; echo $?)" "0"
expect "load alone: a full run starts too" "$(perf wait --pool --max-wait 0 2>&1; echo $?)" "0"
busy 2
expect "load with pressure at warn still holds" "$(st | jq -c '[.[1], .[2] > 0]')" '[false,true]'
busy 4
expect "load on a red Mac: still refused" "$(perf wait --max-wait 0 2>/dev/null; echo $?)" "75"
busy 1
echo '{"stagger":300,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
date +%s > "$DEPLOYS_CONFIG/perf/last-admit"
expect "load alone: the stagger still spaces the starts" "$(perf wait --max-wait 0 2>&1 | grep -c 'started just now')" "1"
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
mkdir -p "$DEPLOYS_CONFIG/perf/queue"; sleep 30 & older=$!
: > "$DEPLOYS_CONFIG/perf/queue/$(printf '%010d' 1000).$older"
expect "load alone: the line keeps its order" "$(perf wait --max-wait 0 2>&1 | grep -c 'in line behind 1 earlier')" "1"
kill "$older" 2>/dev/null; wait "$older" 2>/dev/null
rm -f "$DEPLOYS_CONFIG/perf/queue"/* "$DEPLOYS_CONFIG/perf/last-admit"
mv "$fx/ps.keep" "$fx/ps"
setsys 1 61 3.10 1024.00M

# --- gate and wait ---
out="$(perf gate --max-wait 5s sh -c 'echo ran; exit 3' 2>&1)"; rc=$?
expect "green: the command runs, its exit code is kept" "$out $rc" "ran 3"
expect "gate with -- works too" "$(perf gate -- echo yes 2>/dev/null)" "yes"
expect "--json is passed to the command, not taken by perf" "$(perf gate echo --json 2>/dev/null)" "--json"
setsys 4 40 3.10 1024.00M
out="$(perf gate --max-wait 0 sh -c 'echo ran' 2>&1)"; rc=$?
expect "red after the wait: not started, exit 75" "$rc $(grep -c '^ran' <<<"$out")" "75 0"
expect "red: the reason says not to retry at once" "$(grep -c 'Do not retry right away' <<<"$out")" "1"
expect "red with --fail-open: started" "$(perf gate --max-wait 0 --fail-open echo ran 2>/dev/null)" "ran"
expect "DEPLOYS_PERF_GATE=0 skips the wait" "$(DEPLOYS_PERF_GATE=0 perf wait --max-wait 0 2>/dev/null; echo $?)" "0"
# The load brake paused by hand: red still starts, until the time is over or it is switched on again.
expect "brake: on by default" "$(perf brake --json | jq -c '[.paused, .until]')" '[false,null]'
expect "brake: pause needs a sane time" "$(perf brake pause soon 2>/dev/null; echo $?)" "2"
expect "brake: pause 30m" "$(perf brake pause 30m --json | jq -c '[.paused, .minutesLeft]')" '[true,30]'
expect "brake: paused, red starts at once" "$(perf gate --max-wait 0 echo ran 2>/dev/null)" "ran"
expect "brake: at most 24 hours" "$(perf brake pause 48h --json | jq -r .minutesLeft)" "1440"
expect "brake: text says when it is back" "$(perf brake | grep -c 'Back on in')" "1"
expect "brake: on again" "$(perf brake on --json | jq -r .paused)" "false"
expect "brake: on again, red waits" "$(perf wait --max-wait 0 2>/dev/null; echo $?)" "75"
echo "$(( $(date +%s) - 5 ))" > "$DEPLOYS_CONFIG/perf/brake-paused-until"
expect "brake: a past time is on" "$(perf brake --json | jq -r .paused)" "false"
expect "brake: a past time is cleaned up" "$([ -f "$DEPLOYS_CONFIG/perf/brake-paused-until" ] && echo left || echo gone)" "gone"
setsys 2 40 3.10 1024.00M
printf '%s 0\n' "$(( $(date +%s) - 60 ))" > "$DEPLOYS_CONFIG/perf/samples.tsv"
out="$(perf wait --max-wait 0 2>&1)"; rc=$?
expect "yellow after the wait: fail open with a message" "$rc $(grep -c 'starting anyway' <<<"$out")" "0 1"
rm -f "$DEPLOYS_CONFIG/perf/samples.tsv"
setsys 1 61 3.10 1024.00M
echo '{"stagger":300,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
date +%s > "$DEPLOYS_CONFIG/perf/last-admit"
expect "a second heavy start within the stagger waits" "$(perf wait --max-wait 0 2>&1 | grep -c 'started just now')" "1"
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
mkdir -p "$DEPLOYS_CONFIG/perf/admit.lock"; echo 999999 > "$DEPLOYS_CONFIG/perf/admit.lock/pid"
expect "a lock of a dead process is broken" "$(perf wait --max-wait 0 2>/dev/null; echo $?)" "0"
# Herd protection: the oldest waiting command goes first; a newcomer does not jump the line.
q="$DEPLOYS_CONFIG/perf/queue"; mkdir -p "$q"
sleep 30 & older=$!
: > "$q/$(printf '%010d' 1000).$older"
out="$(perf wait --max-wait 0 2>&1)"; rc=$?
expect "herd: a live earlier waiter is first (after the wait: starts anyway)" "$rc $(grep -c 'in line behind 1 earlier' <<<"$out")" "0 1"
others=0; for f in "$q"/*; do [ -e "$f" ] && [ "${f##*.}" != "$older" ] && others=$((others + 1)); done
expect "herd: the newcomer's place is given back" "$others" "0"
kill "$older" 2>/dev/null; wait "$older" 2>/dev/null
out="$(perf wait --max-wait 0 2>&1)"; rc=$?
expect "herd: the place of a gone process is removed and does not hold" "$rc [$out] $(ls "$q" | wc -l | tr -d ' ')" "0 [] 0"
# Held while red, then room: it needs two readings in a row (settle) before it starts.
setsys 4 40 3.10 1024.00M
( perf wait --max-wait 20 > "$tmp/settle.out" 2>&1; echo "rc $?" >> "$tmp/settle.out" ) &
bg=$!
for _ in $(seq 1 40); do [ -n "$(ls "$q" 2>/dev/null)" ] && break; sleep 0.1; done
expect "herd: a held command takes a place in the line" "$(ls "$q" | wc -l | tr -d ' ')" "1"
setsys 1 61 3.10 1024.00M
wait "$bg"
expect "herd: room twice in a row, then it starts" "$(grep -c 'room now, starting' "$tmp/settle.out") $(tail -n 1 "$tmp/settle.out")" "1 rc 0"
expect "herd: the line is empty afterwards" "$(ls "$q" | wc -l | tr -d ' ')" "0"
queued() { [ -n "$(ls "$q" 2>/dev/null)" ]; }
echo '{"stagger":0,"pollEvery":1,"settle":5}' > "$DEPLOYS_CONFIG/perf.json"
setsys 4 40 3.10 1024.00M
( perf wait --max-wait 3 > "$tmp/settle.out" 2>&1; echo "rc $?" >> "$tmp/settle.out" ) &
bg=$!; wait_for 10 queued; setsys 1 61 3.10 1024.00M; wait "$bg"
expect "herd: a short dip is not enough (settle 5 within 3 s)" "$(grep -c 'checking that it lasts' "$tmp/settle.out")" "1"
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
mv "$fx/sysctl" "$fx/sysctl.off"
expect "the guard fails open when it cannot read the system" "$(perf gate --max-wait 0 echo ran 2>/dev/null)" "ran"
mv "$fx/sysctl.off" "$fx/sysctl"

# --- cleanup (only the fixtures; nothing is stopped in a dry run) ---
out="$(perf clean --json)"
expect "orphans: old vitest (A), tsc in a deleted worktree (B), test browser (P), dev server without a session (C)" "$(jq -c '[.processes[] | [.pid, .rule]]' <<<"$out")" '[[201,"A"],[209,"B"],[213,"P"],[214,"C"]]'
expect "the user's Chrome and a dev server in a terminal are not listed" "$(jq -r '[.processes[].pid] | map(select(. == 215 or . == 216)) | length' <<<"$out")" "0"
expect "dry run by default" "$(jq -r .stopped <<<"$out")" "false"
expect "dry run is logged" "$(grep -c 'would stop 201' "$DEPLOYS_CONFIG/perf/clean.log")" "1"
expect "a dev server needs --dev" "$(perf clean | grep -c '214  rule C (needs --dev)')" "1"
expect "text dry run says nothing was stopped" "$(perf clean | tail -n 1)" "(4 found; dry run, nothing was stopped. deploys perf clean --yes stops them.)"

# --- reap: hung check runs (a real dummy process named tsc, so the stop can be seen) ---
# started by a shell that exits at once: not a job of this script, so its end prints nothing
dummy="$(bash -c '(exec -a "tsc --noEmit" sleep 300) >/dev/null 2>&1 & echo $!')"
for _ in $(seq 1 100); do case "$(ps -o args= -p "$dummy" 2>/dev/null)" in *tsc*) break ;; esac; sleep 0.05; done   # until it has its name
# reap reads `ps -o pid,ppid,etime,rss,stat,time,tty,args` (fixture psr); perf/cpu.tsv holds the CPU progress
cat > "$fx/psr" <<ROWS
$dummy 1 1:10:00 51200 S 0:01.00 ?? tsc --noEmit
301 1 50:00 1000 S 0:00.10 ?? /bin/zsh -c npm run verify
302 301 50:00 40000 S 0:02.00 ?? npm run verify
303 302 50:00 1000 S 0:00.10 ?? sh -c npm run lint
304 303 49:00 900000 S 2:00.00 ?? npm run lint
305 304 49:00 800000 R 9:00.00 ?? node /work/app/node_modules/.bin/eslint .
306 1 50:00 300000 S 0:10.00 ?? node /work/site/node_modules/.bin/next dev
307 1 50:00 300000 S 0:10.00 ?? node /work/x/mcp-server/index.js --stdio
308 1 10:00 300000 S 0:10.00 ?? npx vitest run
309 1 3:00:00 300000 S 0:10.00 ?? node /work/old/node_modules/.bin/vite
310 1 3:00:00 300000 S 0:10.00 ?? node /work/w/node_modules/.bin/tsc -w
311 1 3:00:00 900000 T 0:10.00 ?? node /work/dbg/node_modules/.bin/tsc
312 1 40:00 300000 S 0:10.00 ?? /Users/you/Library/Caches/ms-playwright/chromium-1/chrome-mac/Chromium.app/Contents/MacOS/Chromium --headless
313 900 50:00 700000 S 1:00.00 ?? node /work/s/node_modules/.bin/tsc --noEmit
900 1 5:00:00 1000 S 0:01.00 ttys002 /bin/zsh -l
ROWS
now="$(date +%s)"
printf '313\t%s\t60\t%s\n' "$((now - 3000))" "$((now - 1200))" > "$DEPLOYS_CONFIG/perf/cpu.tsv"
echo '{"stagger":0,"reap":{"perCommand":{"verify":60}}}' > "$DEPLOYS_CONFIG/perf.json"
setsys 1 61 3.10 1024.00M
j="$(DEPLOYS_PERF_NOW=$now perf reap --all --json)"
v() { jq -r --argjson p "$1" '.runs[] | select(.pid == $p) | "\(.class) \(.verdict) \(.auto)"' <<<"$j"; }
expect "reap: the topmost run of a tree counts once" "$(jq -c '[.runs[] | select(.pid == 302 or .pid == 304) | .pid]' <<<"$j")" '[302]'
expect "reap: the tree's memory adds up" "$(jq -r '.runs[] | select(.pid == 302) | .mb' <<<"$j")" "1700"
expect "reap: a check whose session is gone is an orphan" "$(v "$dummy")" "check orphan true"
expect "reap: 50 min with CPU progress is fine" "$(v 302)" "check ok false"
expect "reap: 50 min without CPU progress for 20 min hangs" "$(v 313)" "check hang true"
expect "reap: an MCP server without its session is an orphan" "$(v 307)" "mcp orphan true"
expect "reap: a test browser without its run is an orphan" "$(v 312)" "testbrowser orphan true"
expect "reap: a dev server without a session for 3 h: report only" "$(v 309)" "devserver useless false"
# a launchd job (launchctl list) is never an orphan
cp "$fx/launchctl" "$fx/launchctl.bak"; printf '307\t0\tcom.example.mcpjob\n' >> "$fx/launchctl"
j2="$(DEPLOYS_PERF_NOW=$now perf reap --all --json)"
expect "reap: an MCP server that is a launchd job is not listed as an orphan" "$(jq -c '[.runs[] | select(.pid == 307)] | length' <<<"$j2")" "0"
expect "reap: the other orphans stay" "$(jq -r '.runs[] | select(.pid == 312) | .verdict' <<<"$j2")" "orphan"
mv "$fx/launchctl.bak" "$fx/launchctl"
expect "reap: a young dev server is fine" "$(v 306)" "devserver ok false"
expect "reap: tsc -w is a dev server, not a check" "$(v 310)" "devserver useless false"
expect "reap: a stopped process (debugger) is never listed" "$(v 311)" ""
expect "reap: a young run is fine" "$(v 308)" "check ok false"
expect "reap: CPU progress is kept for the next run" "$(cut -f1 "$DEPLOYS_CONFIG/perf/cpu.tsv" | grep -c '^313$')" "1"
expect "reap: dry run by default" "$(DEPLOYS_PERF_NOW=$now perf reap | tail -n 1)" "(dry run, nothing was stopped. deploys perf reap --yes stops the ones not marked report only.)"
expect "reap: the dummy is still alive after the dry run" "$(pid_alive "$dummy" && echo alive)" "alive"
setsys 4 40 3.10 1024.00M
expect "reap: red shortens the limits (verify 60 x 0.35 = 21 min)" "$(DEPLOYS_PERF_NOW=$now perf reap --all --json | jq -c '.runs[] | select(.pid == 302) | [.verdict, .reason]')" '["hang","over 21 min"]'
setsys 1 61 3.10 1024.00M
expect "reap --pid needs a listed process" "$(perf reap --pid 900 --yes >/dev/null 2>&1; echo $?)" "1"
# only the dummy may be stopped for real: the made-up rows go
grep -E "^$dummy " "$fx/psr" > "$fx/psr.r" && mv "$fx/psr.r" "$fx/psr"
DEPLOYS_PERF_KILL_AFTER=0 perf reap --yes >/dev/null
gone() { ! pid_alive "$dummy"; }
wait_for 10 gone
expect "reap --yes stops the run over its limit" "$(pid_alive "$dummy" && echo alive || echo stopped)" "stopped"
expect "reap: logged with class, reason and runtime" "$(grep -c "reap: stopped $dummy check (orphan: its session is gone) after 70 min" "$DEPLOYS_CONFIG/perf/clean.log")" "1"
kill "$dummy" 2>/dev/null; rm -f "$fx/psr"
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"

# --- Docker (a fake docker that only records its calls) ---
mkdir -p "$tmp/bin"; printf '#!/bin/bash\n[ "$1" = inspect ] && { [ ! -f "%s" ]; exit; }\necho "$*" >> "%s"\n' "$tmp/docker.gone" "$tmp/docker.calls" > "$tmp/bin/docker"; chmod +x "$tmp/bin/docker"
export PATH="$tmp/bin:$PATH" DEPLOYS_PERF_DB_WAIT=0
j="$(perf docker --json)"
expect "stacks: the compose project groups its two containers" "$(jq -c '[.[] | [.stack, .running, .total]]' <<<"$j")" '[["shop",2,2],["notes-pg",1,1],["cache-redis",1,1],["old-pg",0,1]]'
expect "memory adds up (200 MiB + 1.5 GiB)" "$(jq -r '.[0].memMB' <<<"$j")" "1736"
expect "an open connection to its port makes a stack active" "$(jq -r '.[] | select(.stack == "notes-pg") | .active' <<<"$j")" "true"
expect "CPU over 1 % makes a stack active" "$(jq -r '.[] | select(.stack == "cache-redis") | .active' <<<"$j")" "true"
expect "stop without --yes only says what it would do" "$(perf stop shop | grep -c '^Would stop'; [ -f "$tmp/docker.calls" ] && echo called || echo none)" "1
none"
perf stop shop --yes >/dev/null
expect "stop: the db last" "$(cat "$tmp/docker.calls")" "stop bbbbbbbbbbbb
stop aaaaaaaaaaaa"
expect "the stopped stack is remembered" "$(jq -r 'keys[0]' "$DEPLOYS_CONFIG/perf/docker-stopped.json")" "shop"
: > "$tmp/docker.calls"; perf wake shop >/dev/null
expect "wake: the db first" "$(cat "$tmp/docker.calls")" "start aaaaaaaaaaaa
start bbbbbbbbbbbb"
expect "woken stacks are forgotten" "$(jq -r 'length' "$DEPLOYS_CONFIG/perf/docker-stopped.json")" "0"
# compose down and up again: the remembered ids are gone, the containers there now are started
echo '{"shop":{"stack":"shop","ids":"cccccccccccc","dbIds":""}}' > "$DEPLOYS_CONFIG/perf/docker-stopped.json"; cp "$tmp/docker.calls" "$tmp/docker.kept"; : > "$tmp/docker.calls"
perf wake shop >/dev/null
expect "wake: the containers there now, not the remembered ids" "$(tr '\n' ' ' < "$tmp/docker.calls")" "start aaaaaaaaaaaa start bbbbbbbbbbbb "
# every container removed: no "Started", the record stays
echo '{"gone":{"stack":"gone","ids":"cccccccccccc","dbIds":""}}' > "$DEPLOYS_CONFIG/perf/docker-stopped.json"; touch "$tmp/docker.gone"; : > "$tmp/docker.calls"
r="$(perf wake gone 2>/dev/null)"; rc=$?
expect "wake: nothing left is an error, nothing is started" "$rc [$r] $(wc -c < "$tmp/docker.calls" | tr -d ' ') $(jq -r 'keys[0]' "$DEPLOYS_CONFIG/perf/docker-stopped.json")" "1 [] 0 gone"
rm -f "$tmp/docker.gone"; echo '{}' > "$DEPLOYS_CONFIG/perf/docker-stopped.json"; cp "$tmp/docker.kept" "$tmp/docker.calls"
expect "no rm, no volume command ever" "$(grep -cE '(^| )(rm|volume|down|prune)( |$)' "$tmp/docker.calls")" "0"
: > "$tmp/docker.calls"
echo '{"docker":{"autoStop":true,"always":["notes-pg"]}}' > "$DEPLOYS_CONFIG/perf.json"
setsys 1 61 3.10 1024.00M
t0="$(date +%s)"
DEPLOYS_PERF_NOW=$t0 perf tick
expect "idle stop: nothing on first sight" "$(wc -c < "$tmp/docker.calls" | tr -d ' ')" "0"
rm -f "$DEPLOYS_CONFIG/perf/last-docker"
DEPLOYS_PERF_NOW=$((t0 + 7300)) DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "idle stop after 2 h: only the idle stack" "$(cut -d' ' -f2 "$tmp/docker.calls" | tr '\n' ' ')" "bbbbbbbbbbbb aaaaaaaaaaaa "
# shop is running again (the fixture still shows it up) after that idle stop: kept for 24 h, not stopped again
: > "$tmp/docker.calls"; rm -f "$DEPLOYS_CONFIG/perf/last-docker"
DEPLOYS_PERF_NOW=$((t0 + 7400)) DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "a stack started again after an idle stop is not stopped again" "$(wc -c < "$tmp/docker.calls" | tr -d ' ')" "0"
expect "it is forgotten as stopped" "$(jq -r 'has("shop")' "$DEPLOYS_CONFIG/perf/docker-stopped.json")" "false"
expect "and logged" "$(grep -c 'kept shop: started again after an idle stop' "$DEPLOYS_CONFIG/perf/clean.log")" "1"
rm -f "$DEPLOYS_CONFIG/perf/last-docker"
DEPLOYS_PERF_NOW=$((t0 + 7400 + 3600 * 23)) DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "still left alone 23 h later" "$(wc -c < "$tmp/docker.calls" | tr -d ' ')" "0"
echo '{"docker":{"autoStop":false}}' > "$DEPLOYS_CONFIG/perf.json"; : > "$tmp/docker.calls"; rm -f "$DEPLOYS_CONFIG/perf/last-docker" "$DEPLOYS_CONFIG/perf/docker-seen.json"
DEPLOYS_PERF_NOW=$((t0 + 99999)) perf tick
expect "idle stop is off by default" "$(wc -c < "$tmp/docker.calls" | tr -d ' ')" "0"
j="$(perf consumers --json)"
expect "consumers: the booted simulator" "$(jq -c '[.simulators[].name]' <<<"$j")" '["iPhone Test"]'
expect "consumers: the Docker stacks" "$(jq -r '.docker | length' <<<"$j")" "4"

# --- tick (what the launchd agent runs) ---
setsys 4 40 3.10 1024.00M
echo '{"stagger":0,"notifyAfterMin":0,"notifyEveryMin":30}' > "$DEPLOYS_CONFIG/perf.json"
printf '#!/bin/bash\nprintf "%%s|%%s\\n" "$1" "$2" >> "%s"\n' "$tmp/notes" > "$tmp/notify"; chmod +x "$tmp/notify"
DEPLOYS_PERF_NOTIFY_CMD="$tmp/notify" perf tick
expect "tick writes status.json" "$(jq -r .level "$DEPLOYS_CONFIG/perf/status.json")" "red"
expect "red: a notification naming the biggest group" "$(grep -c 'Checks and builds' "$tmp/notes")" "1"
DEPLOYS_PERF_NOTIFY_CMD="$tmp/notify" perf tick
expect "no second notification within notifyEveryMin" "$(wc -l < "$tmp/notes" | tr -d ' ')" "1"
rm -f "$DEPLOYS_CONFIG/perf/last-notify"
env -u LC_ALL LANG=de_DE.UTF-8 DEPLOYS_PERF_NOTIFY_CMD="$tmp/notify" ./deploys perf tick >/dev/null 2>&1
expect "German: title and reason" "$(grep -c 'Min. überlastet|.*Arbeitsspeicher kritisch knapp' "$tmp/notes")" "1"
setsys 1 61 3.10 1024.00M
perf tick
expect "green again: red-since is cleared" "$([ -f "$DEPLOYS_CONFIG/perf/red-since" ] && echo there || echo gone)" "gone"

# --- the agent lowers the priority of running checks (a fake taskpolicy that records its calls; real dummies) ---
c1="$(bash -c '(exec -a "node /w/a/node_modules/.bin/vitest run" sleep 300) >/dev/null 2>&1 & echo $!')"
c2="$(bash -c '(exec -a "node /w/a/node_modules/vitest/dist/workers/forks.js" sleep 300) >/dev/null 2>&1 & echo $!')"
d1="$(bash -c '(exec -a "node /w/a/server.js" sleep 300) >/dev/null 2>&1 & echo $!')"
for p in "$c1" "$c2" "$d1"; do for _ in $(seq 1 100); do case "$(ps -o args= -p "$p" 2>/dev/null)" in node*) break ;; esac; sleep 0.05; done; done
me="$(id -u)"
printf '%s 1 %s S node /w/a/node_modules/.bin/vitest run\n%s %s %s S node /w/a/node_modules/vitest/dist/workers/forks.js\n%s 1 %s S node /w/a/server.js\n%s 1 0 S node /w/b/node_modules/.bin/tsc\n' \
  "$c1" "$me" "$c2" "$c1" "$me" "$d1" "$me" 4242 > "$fx/psl"
printf '#!/bin/bash\necho "$*" >> "%s"\n' "$tmp/tp.calls" > "$tmp/tp"; chmod +x "$tmp/tp"
export DEPLOYS_PERF_TASKPOLICY="$tmp/tp"
echo '{"stagger":0}' > "$DEPLOYS_CONFIG/perf.json"
setsys 2 40 3.10 1024.00M
printf '%s 0\n' "$(( $(date +%s) - 60 ))" > "$DEPLOYS_CONFIG/perf/samples.tsv"
DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "priority: busy Mac, every process of the check run goes to background QoS" "$(sort "$tmp/tp.calls" | tr '\n' ' ')" "$(printf -- '-b -p %s\n-b -p %s\n' "$c1" "$c2" | sort | tr '\n' ' ')"
expect "priority: not a dev server, not another user's check" "$(grep -cE -- "-p ($d1|4242)\$" "$tmp/tp.calls")" "0"
DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "priority: lowered once, not every minute" "$(wc -l < "$tmp/tp.calls" | tr -d ' ')" "2"
setsys 1 61 3.10 1024.00M; rm -f "$DEPLOYS_CONFIG/perf/samples.tsv"
DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "priority: green again, the QoS is given back" "$(grep -c -- '^-B -p' "$tmp/tp.calls") $([ -f "$DEPLOYS_CONFIG/perf/lowered.tsv" ] && echo kept || echo gone)" "2 gone"
expect "priority: logged" "$(grep -c 'moved to background priority' "$DEPLOYS_CONFIG/perf/clean.log")" "1"
printf '#!/bin/bash\nexit 1\n' > "$tmp/tp"
echo '{"stagger":0,"lowPriority":"always"}' > "$DEPLOYS_CONFIG/perf.json"
DEPLOYS_PERF_NOTIFY_CMD=true perf tick
own="$(ps -o ni= -p $$ | tr -d ' ')"  # the niceness this test itself runs with
expect "priority: no taskpolicy for a running process: renice +10" "$(ps -o ni= -p "$c2" | tr -d ' ') $(cut -f3 "$DEPLOYS_CONFIG/perf/lowered.tsv" | sort -u)" "$((own + 10)) nice"
DEPLOYS_PERF_NOTIFY_CMD=true perf tick
expect "priority: renice only once" "$(ps -o ni= -p "$c2" | tr -d ' ')" "$((own + 10))"
kill "$c1" "$c2" "$d1" 2>/dev/null; rm -f "$fx/psl" "$DEPLOYS_CONFIG/perf/lowered.tsv"; unset DEPLOYS_PERF_TASKPOLICY
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"

# --- as the agent: measured first, the upkeep is a run of its own (one at a time) ---
rm -f "$DEPLOYS_CONFIG/perf/last-clean" "$DEPLOYS_CONFIG/perf/upkeep.log"
mkdir -p "$DEPLOYS_CONFIG/locks/agent-perf-upkeep"; echo "$$" > "$DEPLOYS_CONFIG/locks/agent-perf-upkeep/pid"
DEPLOYS_LOG_ROTATE=1 DEPLOYS_PERF_NOTIFY_CMD=true ./deploys perf tick >/dev/null 2>&1; sleep 1
expect "agent: an upkeep that still runs is not started again" "$([ -e "$DEPLOYS_CONFIG/perf/upkeep.log" ] && echo started)" ""
rm -rf "$DEPLOYS_CONFIG/locks/agent-perf-upkeep"
DEPLOYS_LOG_ROTATE=1 DEPLOYS_PERF_NOTIFY_CMD=true ./deploys perf tick >/dev/null 2>&1
for _ in $(seq 1 150); do [ ! -f "$DEPLOYS_CONFIG/perf/last-clean" ] || break; sleep 0.2; done
expect "agent: the upkeep ran beside it" "$([ -f "$DEPLOYS_CONFIG/perf/last-clean" ] && [ -e "$DEPLOYS_CONFIG/perf/upkeep.log" ] && echo yes)" "yes"
for _ in $(seq 1 100); do [ -d "$DEPLOYS_CONFIG/locks/agent-perf-upkeep" ] && kill -0 "$(cat "$DEPLOYS_CONFIG/locks/agent-perf-upkeep/pid")" 2>/dev/null || break; sleep 0.2; done

# --- the agent pauses check runs while the load is over 4 per core (real dummies, through deploys for the journal) ---
mkcheck() { bash -c '(exec -a "$1" sleep 300) >/dev/null 2>&1 & echo $!' _ "$1"; }
r1="$(mkcheck "node /w/a/node_modules/.bin/vitest run")"; sleep 1.2
r2="$(mkcheck "node /w/b/node_modules/.bin/vitest run")"; w2="$(mkcheck "node /w/b/node_modules/vitest/dist/workers/forks.js")"
r3="$(mkcheck "node /w/c/node_modules/.bin/eslint .")"
for p in "$r1" "$r2" "$w2" "$r3"; do for _ in $(seq 1 100); do case "$(ps -o args= -p "$p" 2>/dev/null)" in node*) break ;; esac; sleep 0.05; done; done
me="$(id -u)"
printf '%s 1 %s S node /w/a/node_modules/.bin/vitest run\n%s 1 %s S node /w/b/node_modules/.bin/vitest run\n%s %s %s S node /w/b/node_modules/vitest/dist/workers/forks.js\n%s 1 %s S node /w/c/node_modules/.bin/eslint .\n' \
  "$r1" "$me" "$r2" "$me" "$w2" "$r2" "$me" "$r3" "$me" > "$fx/psl"
st() { ps -o stat= -p "$1" 2>/dev/null | cut -c1; }
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
tk() { DEPLOYS_PERF_NOTIFY_CMD=true ./deploys perf tick >/dev/null 2>&1; }
echo '{"stagger":0,"lowPriority":false,"notifyAfterMin":999}' > "$DEPLOYS_CONFIG/perf.json"
setsys 1 61 60.00 1024.00M
tk
expect "pause: off by default" "$(st "$r2")$([ -f "$DEPLOYS_CONFIG/perf/checks-paused.tsv" ] && echo file)" "S"
echo '{"stagger":0,"lowPriority":false,"notifyAfterMin":999,"pauseChecks":{"enabled":true,"maxMin":10}}' > "$DEPLOYS_CONFIG/perf.json"
t0="$(date +%s)"
DEPLOYS_PERF_NOW=$t0 tk
expect "pause: over 4 per core every run but the oldest is stopped, the workers too" "$(st "$r1")$(st "$r2")$(st "$w2")$(st "$r3")" "STTT"
expect "pause: in the journal" "$(grep -c 'Paused a check run' "$DEPLOYS_JOURNAL")" "2"
DEPLOYS_PERF_NOW=$((t0 + 60)) tk
expect "pause: not paused twice" "$(wc -l < "$DEPLOYS_CONFIG/perf/checks-paused.tsv" | tr -d ' ') $(grep -c 'Paused a check run' "$DEPLOYS_JOURNAL")" "3 2"
expect "pause: perf resume lists them" "$(./deploys perf resume | grep -c 'by the load brake')" "2"
setsys 1 61 35.00 1024.00M
DEPLOYS_PERF_NOW=$((t0 + 120)) tk
expect "pause: load falling (2.5 per core): one run a minute continues" "$(wc -l < "$DEPLOYS_CONFIG/perf/checks-paused.tsv" | tr -d ' ' | sed 's/^[12]$/one-left/')" "one-left"
setsys 1 61 3.10 1024.00M
DEPLOYS_PERF_NOW=$((t0 + 180)) tk
expect "pause: load low, all continue" "$(st "$r2")$(st "$w2")$(st "$r3")$([ -f "$DEPLOYS_CONFIG/perf/checks-paused.tsv" ] && echo file)" "SSS"
setsys 1 61 60.00 1024.00M
DEPLOYS_PERF_NOW=$((t0 + 240)) tk
expect "pause: red again, paused again" "$(st "$r2")$(st "$r3")" "TT"
DEPLOYS_PERF_NOW=$((t0 + 240 + 601)) tk
expect "pause: after maxMin always continued, even while red" "$(st "$r2")$(st "$w2")$(st "$r3")" "SSS"
expect "pause: the forced continue is in the journal" "$(grep -c 'paused for 10 min under load' "$DEPLOYS_JOURNAL")" "2"
expect "pause: and the log" "$(grep -c 'past the 10 min limit' "$DEPLOYS_CONFIG/perf/clean.log")" "2"
DEPLOYS_PERF_NOW=$((t0 + 900)) tk
expect "pause: a run continued after maxMin is not paused again" "$(st "$r2")$(st "$r3")" "SS"
rm -f "$DEPLOYS_CONFIG/perf/checks-nopause.tsv"
DEPLOYS_PERF_NOW=$((t0 + 960)) tk
expect "pause: resume --yes continues them" "$(./deploys perf resume --yes | head -n 1) $(st "$r2")$(st "$r3")" "perf resume: 3 check processes continued. SS"
# perf uninstall must not leave paused runs frozen: it continues them before the agent goes.
DEPLOYS_PERF_NOW=$((t0 + 1000)) setsys 1 61 60.00 1024.00M
DEPLOYS_PERF_NOW=$((t0 + 1000)) tk
expect "pause: paused again before uninstall" "$(st "$r2")$(st "$r3")" "TT"
expect "uninstall: continues paused runs and says how many" "$(./deploys perf uninstall 2>&1 | grep -c 'Continued [0-9]* paused check process')$(st "$r2")$(st "$r3")" "1SS"
kill -CONT "$r2" "$w2" "$r3" 2>/dev/null; kill "$r1" "$r2" "$w2" "$r3" 2>/dev/null
rm -f "$fx/psl" "$DEPLOYS_CONFIG/perf/checks-paused.tsv"; unset DEPLOYS_JOURNAL
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"; setsys 1 61 3.10 1024.00M

# --- the hook ---
hook=integrations/claude-code/hooks/perf-gate.sh
hk() { jq -nc --arg c "$1" '{tool_input:{command:$c}}' | DEPLOYS_PERF_LIB="$PWD/lib/perf.sh" DEPLOYS_PERF_MAX_WAIT=0 bash "$hook" 2>"$tmp/hook.err"; echo $?; }
setsys 4 40 3.10 1024.00M
expect "hook: a light command passes even when red" "$(hk 'git status')" "0"
expect "hook: grep tsc is not heavy" "$(hk 'grep -rn tsc src')" "0"
expect "hook: npm run verify is held and refused when red" "$(hk 'cd app && npm run verify')" "2"
expect "hook: the reason reaches Claude" "$(grep -c 'overloaded' "$tmp/hook.err")" "1"
expect "hook: npx tsc is heavy" "$(hk 'npx tsc --noEmit')" "2"
expect "hook: a shell suite is heavy" "$(hk 'cd /w && bash tests/all.sh --changed')" "2"
expect "hook: the precheck is heavy" "$(hk 'scripts/precheck.sh')" "2"
for c in 'pnpm -r test' 'pnpm --filter web build' 'npm --prefix web -w api run build' 'yarn workspace web build' 'uv run pytest' \
         'python3 -m pytest -q' 'cargo nextest run' './mvnw test' 'npm i' 'if true; then CI=1 npm test; fi' 'pnpm -w test' 'pnpm --filter test build' 'for d in a b; do npm test; done' '(npm test)' 'corepack pnpm test' 'docker buildx build .' 'docker buildx bake' 'docker build -t shop .' 'docker buildx --builder big build .' 'mypy src' 'uv run mypy .' 'npx pyright' 'python3 -m mypy app'; do
  expect "hook: $c is heavy" "$(hk "$c")" "2"
done
for c in 'pnpm --filter web dev' 'pnpm add -D vitest' 'npm view test' 'python -m http.server' 'echo "then npm test"' \
         'pip install mypy' 'pyright-langserver --stdio' 'docker buildx ls' 'docker buildx inspect' 'docker builder prune -f' 'pnpm --filter test dev' 'npm --prefix build run dev' 'npm -w e2e run dev' 'yarn --cwd test dev' 'npm -w api --prefix test run dev'; do
  expect "hook: $c is not heavy" "$(hk "$c")" "0"
done
expect "hook: reading a suite is not" "$(hk 'cat tests/all.sh; grep -n x scripts/precheck.sh')" "0"
eval "$(sed -n "/^PERF_AWK_FN='/,/^'/p" lib/perf.sh)"
expect "a running suite counts as a check, its reader does not" "$(awk "$PERF_AWK_FN"'BEGIN { print ischeck("bash scripts/precheck.sh"), ischeck("/bin/bash ./tests/shop-tests.sh"), ischeck("cat tests/all.sh"), ischeck("bash ./deploys status") }')" "1 1 0 0"
expect "hook: DEPLOYS_PERF_GATE=0 turns it off" "$(jq -nc '{tool_input:{command:"npx vitest run"}}' | DEPLOYS_PERF_GATE=0 bash "$hook"; echo $?)" "0"
expect "hook: no lib, no block" "$(jq -nc '{tool_input:{command:"npx vitest run"}}' | DEPLOYS_PERF_LIB=/nonexistent bash "$hook"; echo $?)" "0"
expect "hook: broken input, no block" "$(echo 'not json' | bash "$hook"; echo $?)" "0"
setsys 1 61 3.10 1024.00M
expect "hook: heavy command on a green Mac passes" "$(hk 'npm test')" "0"
# Targeted runs are light: they wait only while red (a fake lib records how the hook calls it).
printf '#!/bin/bash\necho "$*" > "%s"\n' "$tmp/lib.args" > "$tmp/fakelib.sh"
hl() { rm -f "$tmp/lib.args"; jq -nc --arg c "$1" '{tool_input:{command:$c}}' | DEPLOYS_PERF_LIB="$tmp/fakelib.sh" bash "$hook" 2>/dev/null; [ -f "$tmp/lib.args" ] && grep -c -- '--light' "$tmp/lib.args" || true; }
expect "hook: one test file is light" "$(hl 'npx vitest run src/cart.test.ts')" "1"
expect "hook: jest with a test name is light" "$(hl 'cd app && npx jest -t "adds an item"')" "1"
expect "hook: eslint on two files is light" "$(hl 'npx eslint src/a.ts src/b.tsx')" "1"
expect "hook: a full vitest run is not" "$(hl 'npx vitest run')" "0"
expect "hook: eslint on a folder is not" "$(hl 'npx eslint .')" "0"
expect "hook: one test file, then a full build, is not" "$(hl 'npx vitest run a.test.ts && npm run build')" "0"
expect "hook: npm test is not" "$(hl 'npm test')" "0"
hp() { rm -f "$tmp/lib.args"; jq -nc --arg c "$1" '{tool_input:{command:$c}}' | DEPLOYS_PERF_LIB="$tmp/fakelib.sh" bash "$hook" 2>/dev/null; [ -f "$tmp/lib.args" ] && grep -c -- '--pool' "$tmp/lib.args" || true; }
expect "hook: npm test starts a worker pool" "$(hp 'cd app && npm test')" "1"
expect "hook: a full vitest run starts a worker pool" "$(hp 'npx vitest run')" "1"
expect "hook: npm run verify starts a worker pool" "$(hp 'npm run verify')" "1"
expect "hook: a workspace build starts a worker pool" "$(hp 'pnpm --filter web build')" "1"
expect "hook: a full vitest run after then starts a worker pool" "$(hp 'if true; then vitest run; fi')" "1"
expect "hook: one test file after then is light" "$(hl 'if true; then vitest run a.test.ts; fi')" "1"
expect "hook: a test file after then, then a full run, is not light" "$(hp 'if true; then vitest run a.test.ts && vitest run; fi')" "1"
expect "hook: a test file, then your own heavy command, is not light" "$(DEPLOYS_PERF_HEAVY_EXTRA='pnpm --filter api deploy' hl 'npx vitest run a.test.ts && pnpm --filter api deploy')" "0"
expect "hook: two targeted runs stay light" "$(hl 'npx vitest run a.test.ts && npx eslint src/a.ts')" "1"
expect "hook: your own pattern sees the command as written" "$(DEPLOYS_PERF_HEAVY_EXTRA='pnpm --filter api deploy' hl 'pnpm --filter api deploy')" "0"
expect "hook: and it is held when red" "$(setsys 4 40 3.10 1024.00M; DEPLOYS_PERF_HEAVY_EXTRA='pnpm --filter api deploy' hk 'pnpm --filter api deploy'; setsys 1 61 3.10 1024.00M)" "2"
expect "hook: tsc does not" "$(hp 'npx tsc --noEmit')" "0"
expect "hook: one test file does not (light)" "$(hp 'npx vitest run src/a.test.ts')" "0"
setsys 1 61 3.10 1024.00M
echo '{"stagger":0,"pollEvery":1,"maxChecks":2}' > "$DEPLOYS_CONFIG/perf.json"
expect "wait --light: held by the cap, it starts at once" "$(perf wait --light --max-wait 0 2>&1)" ""
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"
expect "wait --pool: weight 2 running, 2 + 13/4 over the cap 3: held" "$(perf wait --pool --max-wait 0 2>&1 | grep -c 'does not fit next to heavy checks of weight 2')" "1"
expect "wait: a plain heavy command (weight 1) still starts next to them" "$(perf wait --max-wait 0 2>&1)" ""
echo '{"stagger":0,"pollEvery":1,"maxChecks":6}' > "$DEPLOYS_CONFIG/perf.json"
expect "wait --pool: fits under a cap of 6" "$(perf wait --pool --max-wait 0 2>&1)" ""
setsys 4 40 3.10 1024.00M
expect "wait --light: red still holds it" "$(perf wait --light --max-wait 0 2>/dev/null; echo $?)" "75"
setsys 1 61 3.10 1024.00M
echo '{"stagger":0,"pollEvery":1}' > "$DEPLOYS_CONFIG/perf.json"

# --- through deploys ---
expect "deploys perf status --json" "$(DEPLOYS_PERF_NORECORD=1 ./deploys perf status --json | jq -r .level)" "green"
expect "perf install needs --yes" "$(./deploys perf install >/dev/null 2>&1; echo $?)" "2"
mkdir -p "$tmp/lbin"; printf '#!/bin/sh\ncase "$1" in print) exit 1;; esac\nexit 0\n' > "$tmp/lbin/launchctl"; chmod +x "$tmp/lbin/launchctl"
cp "$DEPLOYS_CONFIG/perf.json" "$tmp/perf.json.keep"
( export DEPLOYS_LAUNCH_DIR="$tmp/la" PATH="$HOME/.claude/rm-guard/0a1b:$tmp/lbin:$PATH"; ./deploys perf install --yes >/dev/null 2>&1 )
expect "the agent that measures is no background job" "$(grep -cE 'ProcessType</key><string>Standard|LowPriorityIO</key><false/>' "$tmp/la/app.deploycenter.perf.plist")" "2"
expect "a job does not keep the folder of one Claude session in its PATH" "$(grep -c 'rm-guard' "$tmp/la/app.deploycenter.perf.plist"):$(grep -c "<string>$tmp/lbin:" "$tmp/la/app.deploycenter.perf.plist")" "0:1"
mv "$tmp/perf.json.keep" "$DEPLOYS_CONFIG/perf.json"
expect "perf hook prints the settings entry" "$(./deploys perf hook | sed -n '3,$p' | jq -r '.hooks[0].timeout')" "660"

# --- perf status --json: many callers within a few seconds share one measurement ---
mkdir -p "$DEPLOYS_CONFIG/perf"; rm -f "$DEPLOYS_CONFIG/perf/status-json.cache"
c1="$(DEPLOYS_PERF_CACHE_SECS=60 DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c .time)"
sleep 2
c2="$(DEPLOYS_PERF_CACHE_SECS=60 DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c .time)"
expect "perf status --json: the second call within the cache time is the first answer" "$c2" "$c1"
c3="$(DEPLOYS_PERF_CACHE_SECS=1 DEPLOYS_PERF_NORECORD=1 perf status --json | jq -c .time)"
[ "$c3" != "$c1" ] && ok "perf status --json: an old answer is measured again" || fail "perf status --json: an old answer is measured again" "same time $c3"
rm -f "$DEPLOYS_CONFIG/perf/status-json.cache"
expect "perf status --json: no cache in a test run unless asked" "$(DEPLOYS_PERF_NORECORD=1 perf status --json >/dev/null; [ -e "$DEPLOYS_CONFIG/perf/status-json.cache" ] && echo cached || echo none)" none
# The fast way of deploys (lib/perffast.sh): a fresh answer without lib/perf.sh, and one caller at a time measures anew.
pfc="$DEPLOYS_CONFIG/perf/status-json.cache"; pfl="$DEPLOYS_CONFIG/perf/status-json.lock"
fast() { DEPLOYS_PERF_CACHE_SECS="$1" DEPLOYS_PERF_NORECORD=1 ./deploys perf status --json | jq -r '.fast // "measured"'; }
echo '{"fast":"cache"}' > "$pfc"
expect "deploys perf status --json: a fresh answer comes from the cache" "$(fast 60)" cache
touch -t "$(date -v-20S +%Y%m%d%H%M.%S 2>/dev/null || date -d '20 seconds ago' +%Y%m%d%H%M.%S)" "$pfc"; mkdir -p "$pfl"
expect "while one caller measures, the others get the last answer" "$(fast 5)" cache
rmdir "$pfl"
expect "nobody measures: this call does, and gives the lock back" "$(fast 5):$([ -d "$pfl" ] && echo locked || echo free)" measured:free
echo '{"fast":"cache"}' > "$pfc"; touch -t 202601010000 "$pfc"; mkdir -p "$pfl"
expect "an answer older than a minute is never given out" "$(fast 5)" measured
mkdir -p "$pfl"; touch -t 202601010000 "$pfl"; echo '{"fast":"cache"}' > "$pfc"; touch -t "$(date -v-20S +%Y%m%d%H%M.%S 2>/dev/null || date -d '20 seconds ago' +%Y%m%d%H%M.%S)" "$pfc"
expect "a lock left over from an ended caller holds nobody up" "$(fast 5):$([ -d "$pfl" ] && echo locked || echo free)" measured:free
rm -f "$pfc"

echo
[ "$fails" = 0 ] && echo "perf-guard: all passed" || echo "perf-guard: $fails failed"
[ "$fails" = 0 ]
