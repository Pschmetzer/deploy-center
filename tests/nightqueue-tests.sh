#!/bin/bash
# Tests for `deploys night-queue` (lib/x-night-queue.sh): add (folder, name, no duplicate), the window, run one after the
# other with the gate off, the time limit, the journal lines, a failure as a fix order and a one-time task for
# `deploys tasks`, autofix off, remove and clear. Fakes only: harmless commands, no launchd, no routine is fired.
# Run: tests/nightqueue-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/j.jsonl" LANG=C LC_ALL=
mkdir -p "$DEPLOYS_CONFIG" "$tmp/app" "$tmp/plain"
git -C "$tmp/app" init -q && git -C "$tmp/app" remote add origin https://github.com/acme/mac-app.git
d() { bash ./deploys night-queue "$@" 2>&1; }
q() { jq -r "$1" "$DEPLOYS_CONFIG/night-queue.json"; }
night() { DEPLOYS_TASKS_CLOCK="2026-12-15 $1 2" d run --yes "${@:2}"; }
J() { jq -rs "$1" "$DEPLOYS_JOURNAL"; }

has "list: empty" "$(d)" "The night queue is empty"
has "add needs a command" "$(d add)" "Usage"
o="$(d add --dir "$tmp/app" --name "Mac app tests" -- bash -c 'echo gate=$DEPLOYS_PERF_GATE; echo ok-run')"
has "add: queued with the window" "$o" "Queued for the night (01:00-06:00): Mac app tests"
has "add: the same again changes nothing" "$(d add --dir "$tmp/app" --name "Mac app tests" -- bash -c 'echo gate=$DEPLOYS_PERF_GATE; echo ok-run')" "Already queued"
o="$(cd "$tmp/app" && bash "$OLDPWD/deploys" night-queue add -- bash -c 'echo "SECRET_TOKEN=sk-ant-api03-abcdefghijklmnopqrstuv"; echo "error: build failed" >&2; exit 3' 2>&1)"
has "add: this folder by default, a name from folder and command" "$o" "app: bash -c"
d add --dir "$tmp/plain" --timeout 1 -- bash -c 'exit 0' >/dev/null
expect "add: three queued" "$(q '[.jobs[] | .status] | join(",")')" "queued,queued,queued"
has "add: a bad timeout is refused" "$(d add --timeout x -- true)" "--timeout"
has "add: a missing folder is refused" "$(d add --dir "$tmp/nope" -- true)" "No folder"

# --- the window, --yes ---
has "run needs --yes" "$(d run)" "Add --yes"
o="$(night 14:00)"
has "run: outside the window nothing starts" "$o" "outside the window 01:00-06:00"
expect "run: still queued" "$(q '[.jobs[] | select(.status == "queued")] | length')" "3"
# The scheduled job that starts after the window (the Mac slept) says so, once a day; a run by hand does not.
expect "by hand: no missed window" "$(q '.missed')" "null"
# env, not `XPC_SERVICE_NAME=x`: the bash 3.2 of a Mac hands on the value macOS set.
late() { env XPC_SERVICE_NAME=app.deploycenter.nightqueue DEPLOYS_TASKS_CLOCK="2026-12-15 $1 2" bash ./deploys night-queue run --yes 2>&1; }
o="$(late 07:10)"
has "missed window: said with the ways out" "$o" "was missed (was the Mac asleep?), 3 run(s) wait. Run them now: deploys night-queue run --yes --now"
hasnt "missed window: once a day" "$(late 09:00)" "was missed"
has "list: the missed window" "$(d list)" "Last ran: never; window missed: 2026-12-15 07:10"

# --- a night: one after the other, the gate off, the journal, a fix order and task ---
o="$(night 01:05)"
has "run: the first passes" "$o" "Mac app tests passed"
has "run: the second fails with its exit code" "$o" "failed (exit 3)"
has "run: a summary" "$o" "Night queue: 3 run(s), 1 failed."
expect "run: statuses" "$(q '[.jobs[] | .status] | join(",")')" "ok,failed,ok"
has "list: when it last ran" "$(d list)" "Last ran: 2026-12-15 01:05"
has "run: the gate is off at night" "$(cat "$(q '.jobs[0].log')")" "gate=0"
expect "journal: one line per run, ok and failed" "$(J '[.[] | select(.platform == "local") | .result] | join(",")')" "ok,failed,ok"
id2="$(q '.jobs[1].id')"
f="$DEPLOYS_CONFIG/night-queue/fixes/$id2.md"
has "fix order: the command and the end of the log" "$(cat "$f")" "error: build failed"
hasnt "fix order: secrets are masked" "$(cat "$f")" "abcdefghijklmnopqrstuv"
has "list: a failed run shows its log" "$(d list)" "$id2 failed: log $(q '.jobs[1].log')"
has "list: ... and its fix order" "$(d list)" "; fix order $f"
hasnt "list: an ok run shows no log line" "$(d list)" "$(q '.jobs[0].id') failed"
has "fix order: the repo" "$(cat "$f")" "repo: acme/mac-app"
t="$DEPLOYS_CONFIG/tasks.json"
expect "fix task: a one-time task now, on, for the repo" "$(jq -c --arg id "nq-$id2" '[.tasks[] | select(.id == $id) | [.repo, .on, .schedule.kind, .schedule.date, .schedule.at]]' "$t")" \
  '[["acme/mac-app",true,"once","2026-12-15","01:05"]]'
expect "fix task: the file passes the tasks check" "$(bash ./deploys tasks list --json >/dev/null 2>&1; DEPLOYS_LIB=1 bash -c '. ./deploys; tasks_problems' < "$t")" ""
has "journal: the failed line names the fix task" "$(J '[.[] | select(.result == "failed") | .detail] | join(" ")')" "fix task nq-$id2"
has "no tasks schedule: the line says it was not sent" "$(J '[.[] | select(.result == "failed") | .detail] | join(" ")')" "written, not sent: deploys tasks schedule on"
has "... and so does the summary" "$o" "1 failed. Fix tasks were not sent: deploys tasks schedule on."
[ ! -d "$DEPLOYS_CONFIG/tasks.lock" ] && ok "fix task: the tasks lock is given back" || fail "tasks lock" "left behind"

# --- the time limit (timeoutSec: seconds, for this test), autofix off, a folder without GitHub ---
d add --dir "$tmp/plain" --timeout 1 --name slow -- bash -c 'exit 0' >/dev/null
DEPLOYS_LIB=1 bash -c '. ./deploys; nq_edit "(.jobs[] | select(.name == \"slow\")) |= (.timeoutSec = 1 | .cmd = [\"sleep\",\"5\"])"'
d autofix off >/dev/null
o="$(night 02:00)"
has "limit: a run over its time is ended" "$o" "slow failed (exit 142)"
expect "autofix off: no new task" "$(jq '[.tasks[] | select(.id | startswith("nq-"))] | length' "$t")" "1"
expect "autofix" "$(d autofix)" "off"
has "autofix on: says tasks are not sent yet" "$(d autofix on)" "deploys tasks schedule on"
d autofix off >/dev/null

# --- window, remove, clear, list ---
has "window: a bad one is refused" "$(d window 07:00-07:00)" "Usage"
d window 00:30-05:00 >/dev/null
expect "window" "$(d window)" "00:30-05:00"
d add --dir "$tmp/plain" --name later -- true >/dev/null
lid="$(q '.jobs[] | select(.name == "later") | .id')"
has "list: a table" "$(d list)" "later"
expect "list --json" "$(d list --json | jq -c '[.window, .autofix, (.jobs | length)]')" '["00:30-05:00",false,5]'
d remove "$lid" >/dev/null
expect "remove" "$(q '[.jobs[] | select(.name == "later")] | length')" "0"
has "remove: unknown id" "$(d remove q1)" "No queued run"
d clear --done >/dev/null
expect "clear --done" "$(q '.jobs | length')" "0"

# --- a long log: the fix order keeps its end, inside one fence (a made-up log) ---
big="$tmp/big.log"; for i in $(seq 1 120); do printf '%0390d\n' "$i"; done > "$big"; printf '```\nTHE REAL ERROR\n' >> "$big"
DEPLOYS_LIB=1 bash -c '. ./deploys; nq_fix_order "{\"id\":\"qbig\",\"dir\":\"/nowhere\",\"name\":\"big\",\"cmd\":[\"a\"],\"rc\":1}" "$1"' _ "$big" >/dev/null
bf="$DEPLOYS_CONFIG/night-queue/fixes/qbig.md"
expect "long log: the error is inside what the task keeps" "$(head -c 19000 "$bf" | grep -c 'THE REAL ERROR')" "1"
expect "long log: a fence in the log does not close the block" "$(grep -c '^```' "$bf")" "2"
echo
[ "$fails" = 0 ] && echo "nightqueue: all passed" || echo "nightqueue: $fails failed"
[ "$fails" = 0 ]
