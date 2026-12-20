#!/bin/bash
# deploys answers: made-up transcripts; nothing online.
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
for s in aaa bbb; do { user "Task"; say "Work.

Should I merge the pull request now?"; user "yes, merge"; } > "$tmp/projects/p/$s.jsonl"; done
out="$(run x_answers_main --json)"
expect "asked twice" "$(jq -c '.questions | map([.count, .suggested])' <<<"$out")" '[[2,"yes, merge"]]'
run x_answers_main add "merge pull" "merge it" >/dev/null
expect "saved" "$(run x_answers_main --json | jq -c .saved)" '[{"words":"merge pull","answer":"merge it"}]'
{ user "Task"; say "Shall I merge this pull request now?"; } > "$tmp/projects/p/ccc.jsonl"
sug() { ( DEPLOYS_LIB=1 . ./deploys; dsess_snapshot() { echo '{"accounts":[{"sessions":[{"id":"local_1","title":"Cart","state":"open","cli":["ccc"]}]}]}'; }; x_answers_main suggest --json ); }
expect "suggestion, your own first" "$(sug | jq -c '.suggestions | map([.id, .answer, .from])')" '[["local_1","merge it","saved"]]'
run x_answers_main remove "merge pull" >/dev/null
expect "suggestion from before" "$(sug | jq -c '.suggestions | map([.answer, .from])')" '[["yes, merge","2x before"]]'
exit "$fails"
