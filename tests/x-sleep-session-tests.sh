#!/bin/bash
# deploys sleep-session: made-up transcripts; nothing online.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/projects/p"
run() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
line() { jq -nc --arg t "$now" "$@"; }
user() { line --arg x "$1" '{type:"user", timestamp:$t, cwd:"/made/up/shop", gitBranch:"feature", message:{role:"user", content:$x}}'; }
say() { line --arg x "$1" --arg i "m$RANDOM$RANDOM" '{type:"assistant", timestamp:$t, cwd:"/made/up/shop", message:{id:$i, usage:{input_tokens:100, output_tokens:20}, content:[{type:"text", text:$x}]}}'; }
tool() { line --arg i "$1" --arg n "$2" --argjson in "$3" '{type:"assistant", timestamp:$t, cwd:"/made/up/shop", message:{id:$i, content:[{type:"tool_use", id:$i, name:$n, input:$in}]}}'; }
bashc() { tool "$1" Bash "$(jq -nc --arg c "$2" '{command:$c}')"; }
result() { line --arg i "$1" --arg x "$2" --argjson e "${3:-false}" '{type:"user", timestamp:$t, message:{role:"user", content:[{type:"tool_result", tool_use_id:$i, content:$x, is_error:$e}]}}'; }
run x_sleep_session_main local_1 --for 2h >/dev/null
expect "sleeps" "$(run x_sleep_session_main --json | jq -c '.sleeping|map(.id)')" '["local_1"]'
{ user "Task"; say "Should I go on?"; } > "$tmp/projects/p/aaa.jsonl"
q() { ( DEPLOYS_LIB=1 . ./deploys; dsess_snapshot() { echo '{"accounts":[{"sessions":[{"id":"local_1","title":"Cart","folder":"shop","state":"open","idleMin":3,"cli":["aaa"]}]}]}'; }; x_questions_main --json ); }
expect "not asked while asleep" "$(q | jq '.questions|length')" 0
run x_sleep_session_main --wake local_1 >/dev/null
expect "asked after waking" "$(q | jq '.questions|length')" 1
n="$(date +%s)"; t="$(run sleep_session_epoch 09:00)"
expect "a time of day is the next one" "$([ "$t" -gt "$n" ] && [ $((t - n)) -le 90000 ] && echo yes)" yes
expect "a date" "$(run sleep_session_epoch 2030-01-02T07:30 | perl -ne '@t=localtime($_); printf "%d-%02d:%02d", $t[3], $t[2], $t[1]')" "2-07:30"
# a damaged list is left as it is, not replaced by the one new entry
f="$DEPLOYS_CONFIG/session-sleep.json"
echo '{"local_2": 99' > "$f"
rc=0; bash ./deploys sleep-session local_3 --for 2h >/dev/null 2>&1 || rc=$?
expect "a damaged list: nothing is changed" "$rc:$(cat "$f")" '1:{"local_2": 99'
rc=0; bash ./deploys sleep-session --wake local_2 >/dev/null 2>&1 || rc=$?
expect "nor by --wake" "$rc:$(cat "$f")" '1:{"local_2": 99'
rm -f "$f"; bash ./deploys sleep-session local_3 --for 2h >/dev/null
expect "written whole, for this user only" "$(jq -r 'keys | join(",")' "$f") $(ls -l "$f" | cut -c1-10)" "local_3 -rw-------"
exit "$fails"
