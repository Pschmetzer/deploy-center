#!/bin/bash
# deploys snippets: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
d() { bash ./deploys "$@" 2>/dev/null; }

expect "empty list" "$(d snippets list --json)" "[]"
d snippets add "  Yes, open a pull request.  " >/dev/null
printf 'Show me the test first.\n' | bash ./deploys snippets add --stdin >/dev/null 2>&1
expect "add trims; --stdin adds" "$(d snippets --json)" '["Yes, open a pull request.","Show me the test first."]'
expect "stored as a plain JSON list" "$(jq -c . "$DEPLOYS_CONFIG/reply-snippets.json")" '["Yes, open a pull request.","Show me the test first."]'
expect "no double" "$(d snippets add "Show me the test first." >/dev/null; echo $?)" "1"
expect "one line only" "$(d snippets add "$(printf 'a\nb')" >/dev/null; echo $?)" "1"
expect "not too long" "$(d snippets add "$(printf 'x%.0s' $(seq 201))" >/dev/null; echo $?)" "1"
expect "no key" "$(d snippets add "use token ghp_abcdefghijklmnopqrstuvwxyz0123456789" >/dev/null; echo $?)" "1"
expect "the list is unchanged after the refusals" "$(d snippets --json | jq length)" "2"
expect "remove: a number that is not there" "$(d snippets remove 9 >/dev/null; echo $?)" "1"
d snippets remove 1 >/dev/null
expect "remove" "$(d snippets --json)" '["Show me the test first."]'
for i in 1 2 3 4 5 6 7 8 9; do d snippets add "reply $i" >/dev/null; done
expect "at most ten" "$(d snippets add "one more" >/dev/null; echo $?) $(d snippets --json | jq length)" "1 10"
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
