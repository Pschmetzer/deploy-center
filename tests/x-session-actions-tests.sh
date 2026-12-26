#!/bin/bash
# deploys session-actions: made-up transcripts; nothing online.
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
{ user "Task"; bashc a "git push -u origin x"; result a ok; bashc b "git push --force origin x"; result b "Permission denied by user" true
  bashc c "cd /tmp && rm -rf build"; result c "boom" true; bashc d "echo git push"; result d ok; bashc e "gh pr merge 3 --squash"; result e ok; } > "$tmp/projects/p/aaa.jsonl"
out="$(run x_session_actions_main --json)"
expect "kinds and results" "$(jq -c '.actions | map(.kind + ":" + .result) | sort' <<<"$out")" '["delete:failed","force:denied","merge:ran","push:ran"]'
expect "one kind" "$(run x_session_actions_main --kind merge --json | jq -c '.counts')" '{"merge":1}'
# -y is --yes (deploys takes both): a short yes is still a deploy, a word that ends in -y is not
{ user "Task"; bashc a "deploys deploy-changed -y"; result a ok; bashc b "deploys deploy-changed --yes"; result b ok; bashc c "deploys deploy-changed --only web-y"; result c ok; } > "$tmp/projects/p/aaa.jsonl"
expect "deploy-changed -y is a deploy, too" "$(run x_session_actions_main --json | jq -c .counts)" '{"deploy":2}'
exit "$fails"
