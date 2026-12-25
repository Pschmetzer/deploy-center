#!/bin/bash
# Tests for `deploys tasks` (lib/x-tasks.sh): the file check, the schedules (once, hourly, daily, weekly) and their
# slots, the text that goes out, the routine per Claude account, the send through a fake curl (token never an
# argument), needs-setup and its one notice a day, the caps, the schedule job. Fakes only: no network, no launchd,
# no real HOME, no keychain. Run: tests/tasks-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/j.jsonl" DEPLOYS_NOTIFY=0 LANG=C LC_ALL=
export DEPLOYS_ROUTINE_API="http://routines.test" DEPLOYS_TASKS_TOKEN="sk-ant-oat01-SECRET" CALLS="$tmp/calls"
export DEPLOYS_TASKS_LOGINS='{}' CLAUDE_PROFILES_DIR="$tmp/profiles"
export DEPLOYS_TASKS_ACCOUNT="acct-one-0001" DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notices'"
# Tasks of this suite are switched on long before the made-up times of its ticks.
export DEPLOYS_TASKS_CLOCK="2026-11-01 00:00 7"
unset DEPLOYS_TASKS_PER_DAY DEPLOYS_TASKS_PER_TASK DEPLOYS_TASKS_LATE
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/agents"
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
echo "argv $*" >> "$CALLS"; sed 's/^/stdin /' >> "$CALLS"
case "${CODE:-200}" in
  200) printf '%s\n200' '{"type":"routine_fire","claude_code_session_url":"https://claude.ai/code/session_x"}' ;;
  offline) echo "curl: (6) Could not resolve host" >&2; printf '\n000'; exit 6 ;;
  *) printf '%s\n%s' '{"error":{"type":"x"}}' "$CODE" ;;
esac
CURL
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  "repo list --limit 1000 --json nameWithOwner,isArchived") echo '[{"nameWithOwner":"me/app","isArchived":false},{"nameWithOwner":"me/old","isArchived":true}]' ;;
  "api --paginate user/orgs --jq .[].login") printf 'acme\nbad;name\n' ;;
  "repo list acme --limit 1000 --json nameWithOwner,isArchived") echo '[{"nameWithOwner":"acme/web","isArchived":false},{"nameWithOwner":"me/app","isArchived":false}]' ;;
  *) exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/launchctl"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents"
d() { bash ./deploys tasks "$@"; }
st() { jq -r "$1" "$DEPLOYS_CONFIG/tasks-state.json"; }
calls() { grep -c '^argv' "$CALLS" 2>/dev/null || echo 0; }
reset() { rm -f "$CALLS" "$DEPLOYS_CONFIG/tasks-state.json" "$tmp/notices"; }

# --- the defaults, add, the check ---
expect "blocks: four come with it" "$(d blocks --json | jq -c '[.[].id]')" '["ideas","bugs","ui","tests"]'
expect "blocks: German when the system speaks German" "$(LANG=de_DE.UTF-8 d blocks --json | jq -r '.[0].name')" "Ideen & Verbesserungen"
d add acme/web --blocks ideas,bugs --at 01:30 >/dev/null
d add acme/web --blocks ui --every weekly --days 5 --at 01:30 --model opus --on >/dev/null
d add acme/api --blocks bugs --every hourly --minute 15 --on >/dev/null
d add acme/api --blocks tests --every once --date 2026-12-24 --at 09:00 --on >/dev/null
f="$DEPLOYS_CONFIG/tasks.json"
expect "add: ids, switches, models" "$(jq -c '[.tasks[] | [.id, .on, .model, .schedule.kind]]' "$f")" \
  '[["web",false,"sonnet","daily"],["web-2",true,"opus","weekly"],["api",true,"sonnet","hourly"],["api-2",true,"sonnet","once"]]'
expect "add: the blocks are written into the file" "$(jq '.blocks | length' "$f")" "4"
before="$(cat "$f")"
rc=0; out="$(d add 'acme/web;rm' --blocks nope 2>&1)" || rc=$?
expect "add: a bad repo and an unknown block are refused" "$rc:$(echo "$out" | grep -cE 'the repo is owner/name|there is no block nope')" "1:2"
expect "add: the file is unchanged after a refusal" "$(cat "$f")" "$before"
rc=0; d add acme/web --blocks ui --every weekly --days 1,2 >/dev/null 2>&1 || rc=$?
expect "add: weekly is one day" "$rc" "1"
rc=0; d add acme/web --blocks ui --every once >/dev/null 2>&1 || rc=$?
expect "add: once needs a date (a usage error)" "$rc" "2"
for bad in '{"blocks":[],"tasks":[{"id":"x","repo":"a/b","blocks":["q"],"schedule":{"kind":"daily","at":"24:00","days":[8]}}]}' 'not json' '[]' \
           '{"blocks":[{"id":"a","name":"A","text":"t"},{"id":"a","name":"B","text":"t"}],"tasks":[]}' \
           '{"blocks":[{"id":"a","name":"A","text":"t"}],"tasks":[{"id":"x","repo":"a/b","blocks":["a"],"schedule":{"kind":"hourly","minute":75,"days":[1]}}]}' \
           '{"blocks":[{"id":"a","name":"A","text":"t"}],"tasks":[{"id":"x","repo":"a/b","blocks":["a"],"schedule":{"kind":"daily","at":"01:00","days":[1]},"account":"x;y"}]}'; do
  rc=0; printf '%s' "$bad" | d save >/dev/null 2>&1 || rc=$?
  expect "save: refused ($(echo "$bad" | cut -c1-40))" "$rc" "1"
done
expect "save: refusals left the file alone" "$(cat "$f")" "$before"
printf '%s' "$before" | jq '.tasks[0].name = "Web nightly"' | d save >/dev/null
expect "save: a good file is written" "$(jq -r '.tasks[0].name' "$f")" "Web nightly"

# --- what is due (pure): slots per kind ---
# shellcheck source=../deploys
DEPLOYS_LIB=1 . ./deploys
set +e
conf="$(jq '.tasks[0].on = true' "$f")"
due() { echo "$conf" | tasks_due "$@" | tr '\t\n' '= '; }
E='{"fires":[]}'
expect "due: Monday 01:00, the hourly one of 00:15 only" "$(due 2026-11-30 01:00 1 360 "$E")" "api=2026-11-30T00 "
expect "due: Monday 01:40, daily and hourly" "$(due 2026-11-30 01:40 1 360 "$E")" "web=2026-11-30 api=2026-11-30T01 "
expect "due: Friday 01:40, the weekly one too" "$(due 2026-12-04 01:40 5 360 "$E")" "web=2026-12-04 web-2=2026-12-04 api=2026-12-04T01 "
expect "due: more than <late> minutes late waits" "$(due 2026-11-30 09:00 1 360 "$E")" "api=2026-11-30T08 "
expect "due: hourly before its first minute of the day, nothing" "$(due 2026-11-30 00:10 1 360 "$E")" ""
expect "due: once on its day after its time" "$(due 2026-12-24 09:30 4 360 "$E")" "api=2026-12-24T09 api-2=2026-12-24T09:00 "
expect "due: once not the day after" "$(due 2026-12-25 09:30 5 360 "$E" | grep -c api-2)" "0"
S='{"fires":[{"task":"web","slot":"2026-11-30","status":"fired"},{"task":"api","slot":"2026-11-30T01","status":"failed"}]}'
expect "due: a slot sent (or failed) is not sent again" "$(due 2026-11-30 01:40 1 360 "$S")" ""
expect "due: the next hour is a new slot" "$(due 2026-11-30 02:20 1 360 "$S")" "api=2026-11-30T02 "
S='{"fires":[{"task":"web","slot":"2026-11-30","status":"needs-setup"},{"task":"api","slot":"2026-11-30T01","status":"ratelimited"}]}'
expect "due: needs-setup and rate limited are tried again" "$(due 2026-11-30 01:40 1 360 "$S")" "web=2026-11-30 api=2026-11-30T01 "
L='{"tasks":[{"id":"late","on":true,"schedule":{"kind":"daily","at":"23:30","days":[1,2,3,4,5,6,7]}},{"id":"eve","on":true,"schedule":{"kind":"once","date":"2026-12-14","at":"23:50"}},{"id":"hr","on":true,"schedule":{"kind":"hourly","minute":40,"days":[1]}}]}'
expect "R37: after midnight, yesterday's evening slots are still due" "$(echo "$L" | tasks_due 2026-12-15 00:20 2 360 "$E" | tr '\t\n' '= ')" "late=2026-12-14 eve=2026-12-14T23:50 hr=2026-12-14T23 "
expect "R37: a slot of yesterday already sent is not sent again" "$(echo "$L" | tasks_due 2026-12-15 00:20 2 360 '{"fires":[{"task":"late","slot":"2026-12-14","status":"fired"}]}' | grep -c '^late')" "0"
expect "R37: more than <late> minutes after yesterday's slot waits" "$(echo "$L" | tasks_due 2026-12-15 06:00 2 360 "$E" | grep -c '2026-12-14')" "0"
# A task switched on (or added) at 12:00 does not send the slot of 09:00 that passed before.
printf '{"blocks":[{"id":"a","name":"A","text":"t"}],"tasks":[{"id":"nine","repo":"a/b","blocks":["a"],"on":false,"schedule":{"kind":"daily","at":"09:00","days":[1,2,3,4,5,6,7]}}]}' > "$tmp/on.json"
on() { DEPLOYS_CONFIG="$tmp/onconf" bash ./deploys tasks "$@"; }
mkdir -p "$tmp/onconf"; on save < "$tmp/on.json" >/dev/null
DEPLOYS_TASKS_CLOCK="2026-12-15 12:00 2" on enable nine >/dev/null
o="$tmp/onconf/tasks.json"
expect "enable: the time is noted" "$(jq -r '.tasks[0].onAt' "$o")" "2026-12-15T12:00"
expect "enable: the slot before it is not sent" "$(tasks_due 2026-12-15 12:05 2 360 "$E" < "$o")" ""
expect "enable: the next day it is" "$(tasks_due 2026-12-16 09:05 3 360 "$E" < "$o" | tr '\t' ' ')" "nine 2026-12-16"
jq 'del(.tasks[0].onAt) | .tasks[0].name = "n"' "$o" | DEPLOYS_TASKS_CLOCK="2026-12-16 10:00 3" on save >/dev/null
expect "save: another edit keeps the time" "$(jq -r '.tasks[0].onAt' "$o")" "2026-12-15T12:00"
jq '.tasks[0].schedule.at = "08:00"' "$o" | DEPLOYS_TASKS_CLOCK="2026-12-16 10:00 3" on save >/dev/null
expect "save: a new time counts from the change" "$(jq -r '.tasks[0].onAt' "$o")" "2026-12-16T10:00"
DEPLOYS_TASKS_CLOCK="2026-12-16 11:00 3" on disable nine >/dev/null
expect "disable: no time left" "$(jq -r '.tasks[0] | has("onAt")' "$o")" "false"
expect "due: yesterday's send does not count" "$(due 2026-11-30 01:40 1 360 '{"fires":[{"task":"web","slot":"2026-11-29","status":"fired"}]}' | grep -c 'web=')" "1"

# --- the text ---
txt="$(echo "$conf" | tasks_payload web 2026-11-30)"
expect "payload: repo, blocks in order, rules" "$(echo "$txt" | grep -cE -e '^repo: acme/web$' -e '^## Ideas & improvements$' -e '^## Fix bugs$' -e '^## Rules \(always\)$' -e 'gh pr list' -e 'never force-push')" "6"
expect "payload: the docs show the routine prompt as it is" "$(tasks_prompt | while IFS= read -r l; do grep -qxF -- "$l" docs/TASKS.md || echo "missing: $l"; done)" ""

S='{"fires":[{"task":"web","slot":"2026-11-30","status":"failed","retry":true}]}'
expect "due: a waiting daily run stays due after the late window" "$(due 2026-11-30 20:00 1 360 "$S" | grep -c '^web=')" "1"
expect "due: a slot that was never noted expires with the window" "$(due 2026-11-30 20:00 1 360 '{"fires":[]}' | grep -c '^web=')" "0"
got=""; for m in "Resolving timed out after 10031 milliseconds" "Operation timed out after 60000 milliseconds with 0 bytes received"; do
  printf '#!/bin/bash\necho "curl: (28) %s" >&2\nexit 28\n' "$m" > "$tmp/curl28"; mkdir -p "$tmp/b28"; cp "$tmp/curl28" "$tmp/b28/curl"; chmod +x "$tmp/b28/curl"
  got="$got$(PATH="$tmp/b28:$PATH"; tasks_fire trig_01Sonnet /dev/null | cut -f1) "
done
expect "fire: a timeout while connecting is offline, one after sending is not" "$got" "offline 000 "

# --- run: needs --yes; no routine for the account: needs-setup, one notice a day ---
rc=0; d run web >/dev/null 2>&1 || rc=$?
expect "run: without --yes nothing goes out" "$rc:$(calls)" "1:0"
rc=0; d run web --yes >/dev/null 2>&1 || rc=$?
expect "run: no routine for the account: nothing sent, needs-setup" "$rc:$(st '.fires[-1].status'):$(calls)" "3:needs-setup:0"
d run web --yes >/dev/null 2>&1
expect "run: needs-setup notifies once a day per account" "$(grep -c 'set up a routine for the Claude account acct-one' "$tmp/notices")" "1"
reset
rc=0; d routine nope >/dev/null 2>&1 || rc=$?; expect "routine: a bad id is refused" "$rc" "1"
d routine trig_01Sonnet --label Main >/dev/null; d routine trig_01Opus --model opus >/dev/null
d routine trig_01Two --account acct-two-0002 >/dev/null
expect "routine: per account and model" "$(jq -c . "$DEPLOYS_CONFIG/tasks-routines")" \
  '{"accounts":{"acct-one-0001":{"sonnet":"trig_01Sonnet","label":"Main","opus":"trig_01Opus"},"acct-two-0002":{"sonnet":"trig_01Two"}}}'
expect "routine_for: haiku falls back to sonnet; another account has its own" \
  "$(tasks_routine_for acct-one-0001 haiku) $(tasks_routine_for acct-one-0001 opus) $(tasks_routine_for acct-two-0002 opus) [$(tasks_routine_for nobody-0000 sonnet)]" \
  "trig_01Sonnet trig_01Opus trig_01Two []"
rc=0; printf 'tok\n' | d set-token >/dev/null 2>&1 || rc=$?
expect "set-token: a routine must be named (no shared token)" "$rc" "1"
d run web --yes >/dev/null 2>&1
expect "run: the signed-in account's sonnet routine" "$(grep -c '^argv .*http://routines.test/trig_01Sonnet/fire' "$CALLS")" "1"
expect "run: curl may only speak the scheme of the routine address" "$(grep -c '^argv .*--proto =http .*/trig_01Sonnet/fire' "$CALLS")" "1"
expect "run: the token is never an argument" "$(grep '^argv' "$CALLS" | grep -c SECRET)" "0"
expect "run: the token goes on stdin" "$(grep -c '^stdin header = "Authorization: Bearer sk-ant-oat01-SECRET"' "$CALLS")" "1"
expect "run: noted as fired with the session" "$(st '.fires[-1] | "\(.status) \(.session) \(.model) \(.account)"')" "fired https://claude.ai/code/session_x sonnet acct-one-0001"
expect "run: a journal line, not counted as a deploy" "$(jq -r 'select(.platform == "claude") | "\(.name) \(.result)"' "$DEPLOYS_JOURNAL")" "acme/web other"
expect "run: the journal line does not start with Started" "$(jq -r 'select(.platform == "claude") | .detail' "$DEPLOYS_JOURNAL" | grep -c '^Started')" "0"
DEPLOYS_TASKS_ACCOUNT=acct-two-0002 d run web --yes >/dev/null 2>&1
expect "run: after switching account, that account's routine" "$(grep -c 'trig_01Two/fire' "$CALLS")" "1"
expect "run --dry-run: sends nothing" "$(d run web --dry-run | grep -c '^## Rules (always)$'):$(calls)" "1:2"

# --- tick: only what is due, once a slot, caps, 429, failures, switches ---
reset; d enable web >/dev/null
rc=0; d tick >/dev/null 2>&1 || rc=$?; expect "tick: without --yes nothing goes out" "$rc:$(calls)" "1:0"
DEPLOYS_TASKS_CLOCK="2026-12-04 01:40 5" d tick --yes >/dev/null 2>&1
expect "tick: three due, opus to its routine" "$(calls):$(grep -c 'trig_01Opus/fire' "$CALLS")" "3:1"
DEPLOYS_TASKS_CLOCK="2026-12-04 01:50 5" d tick --yes >/dev/null 2>&1
expect "tick: not twice in one slot" "$(calls)" "3"
DEPLOYS_TASKS_CLOCK="2026-12-04 02:20 5" d tick --yes >/dev/null 2>&1
expect "tick: the hourly one again in the next hour" "$(calls)" "4"
reset
DEPLOYS_TASKS_PER_DAY=1 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
expect "tick: the cap a day holds" "$(calls)" "1"
reset
DEPLOYS_TASKS_PER_TASK=1 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
DEPLOYS_TASKS_PER_TASK=1 DEPLOYS_TASKS_CLOCK="2026-11-30 02:20 1" d tick --yes >/dev/null 2>&1
expect "tick: the cap of one task holds" "$(calls)" "2"
reset
CODE=429 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
expect "tick: a 429 is noted as rate limited" "$(st '[.fires[].status] | join(",")')" "ratelimited,ratelimited"
DEPLOYS_TASKS_CLOCK="2026-11-30 01:50 1" d tick --yes >/dev/null 2>&1
expect "tick: tried again on the next run, one entry each" "$(st '[.fires[].status] | join(",")')" "fired,fired"
reset
rc=0; CODE=500 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1 || rc=$?
DEPLOYS_TASKS_CLOCK="2026-11-30 01:50 1" d tick --yes >/dev/null 2>&1
expect "tick: an error is noted and not retried in that slot" "$rc:$(calls):$(st '.fires[0].status')" "1:2:failed"
expect "tick: a failed send is not a failed deploy for the morning report" \
  "$(morning_from "$(date +%s)" 24 '{}' '{"fires":[]}' null < "$DEPLOYS_JOURNAL" | jq -c '[(.failed | length), (.deployed | length)]')" "[0,0]"
reset; : > "$tmp/notices"
CODE=offline DEPLOYS_TASKS_PER_DAY=1 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
CODE=offline DEPLOYS_TASKS_PER_DAY=1 DEPLOYS_TASKS_CLOCK="2026-11-30 01:50 1" d tick --yes >/dev/null 2>&1
expect "tick: no connection does not use up the cap and is tried again" "$(calls):$(st '[.fires[] | select(.retry)] | length')" "2:2"
expect "tick: one try a run, one notice a day" "$(grep -c 'no connection' "$tmp/notices")" "1"
DEPLOYS_TASKS_CLOCK="2026-11-30 02:00 1" d tick --yes >/dev/null 2>&1
expect "tick: sent once the connection is back" "$(st '[.fires[].status] | unique | join(",")')" "fired"
jq '.fires[-1] |= (.status = "pending" | .at = 1)' "$DEPLOYS_CONFIG/tasks-state.json" > "$tmp/s" && cp "$tmp/s" "$DEPLOYS_CONFIG/tasks-state.json"
expect "list: an old pending send is called unclear" "$(d list 2>/dev/null | grep -c 'unclear, sent or not')" "1"
jq '.fires = [range(1;13) | {task:"web", slot:"s\(.)", at:., status:(if . == 5 then "failed" else "fired" end)}]' "$DEPLOYS_CONFIG/tasks-state.json" > "$tmp/s" && cp "$tmp/s" "$DEPLOYS_CONFIG/tasks-state.json"
expect "status: recent lists the last 10 sends of a task, newest first, failures included" "$(d status --json | jq -r '.tasks[] | select(.id == "web") | "\(.recent | length) \(.recent[0].slot) \(.recent[-1].slot) \([.recent[].status] | index("failed"))"')" "10 s12 s3 7"
expect "fire: a routine id that is none goes nowhere" "$(tasks_fire '../../x' /dev/null | cut -f1)" "000"
reset
DEPLOYS_TASKS_ACCOUNT=nobody-0000 DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
DEPLOYS_TASKS_ACCOUNT=nobody-0000 DEPLOYS_TASKS_CLOCK="2026-11-30 01:50 1" d tick --yes >/dev/null 2>&1
expect "tick: an account without routine takes a set-up account's routine" "$(calls):$(grep -sc 'Claude account' "$tmp/notices" || true):$(st '.fires[-1].account')" "2:1:acct-one-0001"
reset
rc=0; DEPLOYS_TASKS_TOKEN="" DEPLOYS_TASKS_ACCOUNT=nobody-0000 d run web --yes >/dev/null 2>&1 || rc=$?
expect "run: a routine without token is needs-setup, not failed" "$rc:$(calls):$(st '.fires[-1].status')" "3:0:needs-setup"
expect "run: a routine without token says so" "$(st '.fires[-1].reason')" "no-token"
reset
DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
expect "tick: no cap a day by default" "$(calls)" "2"
reset
jq '.tasks |= map(if .id == "web" then .account = "nobody-0000" else . end)' "$DEPLOYS_CONFIG/tasks.json" > "$tmp/t" && cp "$tmp/t" "$DEPLOYS_CONFIG/tasks.json"
rc=0; d run web --yes >/dev/null 2>&1 || rc=$?
expect "run: a task with its own account never takes another's routine" "$rc:$(calls)" "3:0"
jq '.tasks |= map(del(.account))' "$DEPLOYS_CONFIG/tasks.json" > "$tmp/t" && cp "$tmp/t" "$DEPLOYS_CONFIG/tasks.json"
d disable web >/dev/null; d disable api >/dev/null; reset
DEPLOYS_TASKS_CLOCK="2026-11-30 01:40 1" d tick --yes >/dev/null 2>&1
expect "tick: tasks that are off are never sent" "$(calls)" "0"

# --- missed: a slot past its window is noted and said once a day, never sent afterwards ---
M='{"tasks":[{"id":"d","on":true,"schedule":{"kind":"daily","at":"02:00","days":[1,2,3,4,5,6,7]}},{"id":"w","on":true,"schedule":{"kind":"weekly","at":"02:00","days":[1]}},{"id":"o","on":true,"schedule":{"kind":"once","date":"2026-11-29","at":"10:00"}},{"id":"h","on":true,"schedule":{"kind":"hourly","minute":0,"days":[1,2,3,4,5,6,7]}},{"id":"x","on":false,"schedule":{"kind":"daily","at":"02:00","days":[1,2,3,4,5,6,7]}}]}'
miss() { echo "$M" | tasks_missed "$1" "$2" "$3" 360 "$4" "${5:-$E}" | cut -f1,2 | tr '\t\n' '= '; }
expect "missed: nothing within the window" "$(miss 2026-11-30 07:00 1 2026-11-30T00:00)" ""
expect "missed: past it, daily and weekly; no hourly, none that is off" "$(miss 2026-11-30 09:00 1 2026-11-30T00:00)" "d=2026-11-30 w=2026-11-30 "
expect "missed: days asleep, and a one-time slot" "$(miss 2026-11-30 09:00 1 2026-11-28T00:00)" "d=2026-11-28 d=2026-11-29 d=2026-11-30 w=2026-11-30 o=2026-11-29T10:00 "
expect "missed: a sent slot and a send by hand afterwards are none" "$(miss 2026-11-30 09:00 1 2026-11-30T00:00 '{"fires":[{"task":"d","slot":"2026-11-30","status":"fired"},{"task":"w","slot":"2026-11-30T08:00-now","status":"fired"}]}')" ""
reset; : > "$tmp/notices"; d enable web >/dev/null
DEPLOYS_TASKS_CLOCK="2026-11-30 01:00 1" d tick --yes >/dev/null 2>&1
jq '.tasks |= map(.onAt = "2026-11-01T00:00")' "$DEPLOYS_CONFIG/tasks.json" > "$tmp/t" && cp "$tmp/t" "$DEPLOYS_CONFIG/tasks.json"
: > "$CALLS"
DEPLOYS_TASKS_CLOCK="2026-11-30 09:00 1" d tick --yes >/dev/null 2>&1
expect "tick: the missed slot is noted, not sent" "$(st '[.fires[] | select(.task == "web") | .status] | join(",")'):$(grep -c 'acme/web' "$CALLS")" "missed:0"
expect "tick: said once, with the command" "$(grep -c 'missed, the Mac was asleep or off: web (2026-11-30).*deploys tasks run web --yes' "$tmp/notices")" "1"
DEPLOYS_TASKS_CLOCK="2026-11-30 09:10 1" d tick --yes >/dev/null 2>&1
expect "tick: not noted or said twice" "$(st '[.fires[] | select(.task == "web")] | length'):$(grep -c 'missed, the Mac' "$tmp/notices")" "1:1"
o="$(d list 2>/dev/null)"
expect "list: names the missed one and how to send it" "$(echo "$o" | grep -c 'deploys tasks run web --yes')" "1"
mkdir -p "$tmp/unl"; printf '#!/bin/bash\n[ "$1" != print ]\n' > "$tmp/unl/launchctl"; chmod +x "$tmp/unl/launchctl"
PATH="$tmp/unl:$PATH" d schedule off >/dev/null 2>&1; expect "schedule off: nothing is counted as missed any more" "$(st 'has("missedFrom")')" "false"
DEPLOYS_TASKS_CLOCK="2026-12-01 12:00 2" d schedule on >/dev/null 2>&1; expect "schedule on: counted from now" "$(st .missedFrom)" "2026-12-01T12:00"
PATH="$tmp/unl:$PATH" d schedule off >/dev/null 2>&1; rm -f "$tmp/agents/app.deploycenter.tasks.plist"; d disable web >/dev/null; reset

# --- list, status, accounts, repos, schedule, observers ---
expect "status: tasks, accounts, no token values" "$(d status | jq -c '[(.tasks | length), .active, (.accounts | length), (.accounts[0].tokens), (tostring | test("SECRET"))]')" \
  '[4,"acct-one-0001",2,["sonnet","opus"],false]'
expect "list: one line per task" "$(d list | grep -c 'acme/')" "4"
expect "repos: yours and your organisations', not archived, no odd names" "$(d repos --json)" '["acme/web","me/app"]'
d schedule on >/dev/null 2>&1
plist="$tmp/agents/app.deploycenter.tasks.plist"
expect "schedule: every 10 minutes, tick --yes" "$(grep -c '<integer>600</integer>' "$plist"):$(grep -c '<string>tick</string><string>--yes</string>' "$plist")" "1:1"
expect "schedule: the daily deploy's job is not touched" "$([ -e "$tmp/agents/app.deploycenter.daily.plist" ] && echo touched || echo apart)" "apart"
rc=0; DEPLOYS_READONLY=1 d run web-2 --yes >/dev/null 2>&1 || rc=$?
expect "observers cannot send" "$rc" "1"
expect "the extra command is listed" "$(bash ./deploys more --json | jq -r '.[] | select(.name == "tasks") | .name')" "tasks"

echo
if [ "$fails" = 0 ]; then echo "all tasks tests passed"; else echo "$fails tasks test(s) failed"; exit 1; fi
