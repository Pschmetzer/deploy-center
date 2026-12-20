#!/bin/bash
# deploys cache-cost: a made-up transcript.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/projects/p"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

line() { jq -nc --argjson ago "$1" --arg id "$2" --argjson w "$3" --argjson r "$4" '{type:"assistant", cwd:"/x/demo-shop", timestamp:(now - $ago | todate),
  message:{id:$id, usage:{cache_creation_input_tokens:$w, cache_read_input_tokens:$r}}}'; }
{ line 20000 a 90000 0; line 19990 b 500 90000; line 1000 c 91000 0; line 999 c 91000 0; line 900 d 400 91000; echo 'not json'; } > "$tmp/projects/p/s1.jsonl"
r="$(lib x_cache_cost_main --json)"
expect "only the answer after the pause, counted once" "$(jq -c '[.coldStarts, .tokens, .sessions[0].folder]' <<<"$r")" '[1,91000,"demo-shop"]'
expect "a longer pause limit finds nothing" "$(lib x_cache_cost_main --minutes 600 --json | jq .coldStarts)" 0
exit "$fails"
