#!/bin/bash
# deploys session-proof: made-up transcripts; nothing online.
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
{ user "Add a cart"; tool e1 Edit '{"file_path":"/made/up/shop/a.js"}'; result e1 ok; say "Done, all tests pass."; } > "$tmp/projects/p/aaa.jsonl"
{ user "Add a list"; tool e2 Edit '{"file_path":"/made/up/shop/b.js"}'; result e2 ok; bashc t2 "npm test"; result t2 ok; bashc g2 "git commit -m x"; result g2 ok; say "Done, tests pass."; } > "$tmp/projects/p/bbb.jsonl"
rc=0; out="$(run x_session_proof_main --json)" || rc=$?
expect "claimed only" "$(jq -c '.sessions | map([.session, .files, .commits, (.unproven|length)])' <<<"$out")" '[["aaa",1,0,1],["bbb",1,1,0]]'
expect "exit 1" "$rc" 1
expect "one session" "$(run x_session_proof_main bbb --json | jq -c '[.sessions[].checks[].ok]')" '[true]'
# a check in the background or behind a pipe proves nothing
proof() {  # proof <command> [<background>]: the ok of that check and the number of claims left unproven
  { user "Try"; tool e3 Edit '{"file_path":"/made/up/shop/c.js"}'; result e3 ok
    tool t3 Bash "$(jq -nc --arg c "$1" --argjson bg "${2:-false}" '{command:$c, run_in_background:$bg}')"; result t3 ok; say "Done, tests pass."; } > "$tmp/projects/p/ccc.jsonl"
  run x_session_proof_main ccc --json | jq -c '.sessions[0] | [.checks[0].ok, (.unproven | length)]'
}
expect "in the background" "$(proof "npm test" true)" '[null,1]'
expect "behind a pipe" "$(proof "npm test 2>&1 | tail -5")" '[null,1]'
expect "behind a pipe with pipefail" "$(proof "set -o pipefail; npm test | tail -5")" '[true,0]'
expect "|| and quoted bars are no pipe" "$(proof "npx vitest run -t 'a|b' 2>&1 || exit 1")" '[true,0]'
expect "a pipe before the check does not matter" "$(proof "printf y | cat; npm test")" '[true,0]'
proof "npm test | tail -5" >/dev/null
expect "the text says unknown" "$(run x_session_proof_main ccc | grep -c 'check unknown npm test')" "1"
exit "$fails"
