#!/bin/bash
# deploys recall: made-up transcripts; nothing online.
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
{ user "Fix the stripe webhook"; say "Solved: the Stripe webhook needs the raw body. token: abcdefgh12345678"; } > "$tmp/projects/p/aaa.jsonl"
{ user "Other task"; say "Nothing here"; } > "$tmp/projects/p/bbb.jsonl"
out="$(run x_recall_main stripe RAW --json)"
expect "one hit" "$(jq -c '[(.sessions|length), .sessions[0].session, .sessions[0].project, .sessions[0].title]' <<<"$out")" '[1,"aaa","shop","Fix the stripe webhook"]'
expect "masked" "$(jq -r '.sessions[0].snippet | test("abcdefgh12345678")' <<<"$out")" false
expect "nothing found" "$(run x_recall_main zebra)" "No session says that."
expect "masks each string" "$(echo '{"a":"one","b":["password=hunter2hunter2"],"c":""}' | run tx_mask)" '{"a":"one","b":["password=[masked]"],"c":""}'
exit "$fails"
