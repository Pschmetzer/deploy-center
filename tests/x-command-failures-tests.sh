#!/bin/bash
# deploys command-failures: made-up transcripts; nothing online.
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
for s in aaa bbb; do { user "Task"; bashc "t$s" "make  build-7"; result "t$s" "Exit code 2
no rule to make target" true; bashc "d$s" "rm x"; result "d$s" "The user doesn't want to proceed with this tool use" true; } > "$tmp/projects/p/$s.jsonl"; done
out="$(run x_command_failures_main --json)"
expect "one command in two sessions" "$(jq -c '.commands | map([.command, .sessions, .failures, .error])' <<<"$out")" '[["make build-7",2,2,"no rule to make target"]]'
expect "--new once" "$(run x_command_failures_main --new --json | jq '.commands|length')" 1
expect "--new then quiet" "$(run x_command_failures_main --new --json | jq '.commands|length')" 0
for s in ccc ddd; do { user "Task"; bashc "p$s" "login password=hunter2hunter2"; result "p$s" "nope" true; } > "$tmp/projects/p/$s.jsonl"; done
expect "a masked command is new once" "$(run x_command_failures_main --new --json | jq -c '.commands|map(.command)')" '["login password=[masked]"]'
expect "and then remembered" "$(run x_command_failures_main --new --json | jq '.commands|length')" 0
exit "$fails"
