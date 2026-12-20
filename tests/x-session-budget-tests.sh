#!/bin/bash
# deploys session-budget: made-up transcripts; nothing online.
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
{ user "Big task"; say "one"; say "two"; } > "$tmp/projects/p/aaa.jsonl"
{ user "Small task"; say "one"; } > "$tmp/projects/p/bbb.jsonl"
run x_session_budget_main set 150 >/dev/null
expect "over the mark" "$(run x_session_budget_main --json | jq -c '[.limit, (.sessions|map([.session,.tokens]))]')" '[150,[["aaa",240]]]'
run x_session_budget_main set 2k >/dev/null
expect "k" "$(cat "$DEPLOYS_CONFIG/session-budget")" 2000
expect "no nudge without yes" "$(run x_session_budget_main --nudge)" "Nothing is sent without --yes; list: deploys session-budget"
exit "$fails"
