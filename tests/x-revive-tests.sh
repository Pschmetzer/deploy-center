#!/bin/bash
# deploys revive: made-up transcripts; nothing online.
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
{ user "Build the cart"; tool e1 Edit '{"file_path":"/made/up/shop/a.js"}'; result e1 ok
  tool w TodoWrite '{"todos":[{"content":"add tests","status":"pending"},{"content":"cart","status":"completed"}]}'; result w ok
  line '{type:"assistant", timestamp:$t, isApiErrorMessage:true, message:{content:[{type:"text", text:"You have hit your weekly limit"}]}}'; } > "$tmp/projects/p/aaa.jsonl"
{ user "Fine task"; say "Done."; } > "$tmp/projects/p/bbb.jsonl"
expect "only the stopped one" "$(run x_revive_main --json | jq -c '.sessions | map([.session, .stopped, .branch])')" '[["aaa","usage limit","feature"]]'
note="$(run x_revive_main aaa)"
expect "note has task, todo and file" "$(grep -c -e '^Build the cart' -e '^- add tests' -e '^- /made/up/shop/a.js' <<<"$note")" 3
expect "done todo left out" "$(grep -c '^- cart' <<<"$note")" 0
# TaskCreate / TaskUpdate: what was not completed or deleted is still open; the number comes from the result
{ user "Newer task"
  tool t1 TaskCreate '{"subject":"write docs","description":"d"}'; result t1 'Task #1 created successfully: write docs'
  tool t2 TaskCreate '{"subject":"ship it","description":"d"}'; result t2 'Task #2 created successfully: ship it'
  tool t3 TaskCreate '{"subject":"dropped","description":"d"}'; result t3 'Task #3 created successfully: dropped'
  tool t4 TaskCreate '{"subject":"refused","description":"d"}'; result t4 'bad input' true
  tool u1 TaskUpdate '{"taskId":"1","status":"completed"}'; result u1 ok
  tool u2 TaskUpdate '{"taskId":"2","status":"in_progress"}'; result u2 ok
  tool u3 TaskUpdate '{"taskId":"3","status":"deleted"}'; result u3 ok; } > "$tmp/projects/p/ccc.jsonl"
expect "open tasks of TaskCreate and TaskUpdate" "$(run x_revive_main ccc --json | jq -c .todos)" '["ship it"]'
exit "$fails"
