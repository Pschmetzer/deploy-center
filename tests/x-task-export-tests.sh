#!/bin/bash
# deploys task-export: printed forms for each target; nothing is created.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
expect "text" "$(lib x_task_export_main "demo-shop: build failed" --link https://example.invalid/r/1)" "- [ ] demo-shop: build failed (https://example.invalid/r/1)"
expect "things" "$(lib x_task_export_main "a & b" --to things)" "things:///add?title=a%20%26%20b"
expect "linear with link" "$(lib x_task_export_main "x" --to linear --link https://example.invalid/r)" "https://linear.app/new?title=x&description=Back%20to%20it%3A%20https%3A%2F%2Fexample.invalid%2Fr"
expect "reminders quote" "$(lib x_task_export_main "it's \"red\"" --to reminders)" "osascript -e 'tell application \"Reminders\" to make new reminder with properties {name:\"it'\\''s \\\"red\\\"\", body:\"\"}'"
expect "json says nothing was created" "$(lib x_task_export_main x --json | jq -c .created)" "false"
expect "link must be https" "$(lib x_task_export_main x --link http://x >/dev/null 2>&1; echo $?)" "2"
expect "unknown block id is named and refused" "$(lib taskshare_export '{"blocks":[{"id":"a","name":"A","text":"t"}],"tasks":[]}' "" '["a","tpyo"]' 0 2>&1 | grep -c 'No such block: tpyo')" "1"
expect "known block ids still export" "$(lib taskshare_export '{"blocks":[{"id":"a","name":"A","text":"t"}],"tasks":[]}' "" '["a"]' 0 2>&1 | jq -c '.blocks | length')" "1"
exit "$fails"
