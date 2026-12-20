#!/bin/bash
# deploys on-this-day: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
export DEPLOYS_JOURNAL="$DEPLOYS_CONFIG/journal.jsonl"
{ echo '{"at":"2020-03-05T10:00:00Z","platform":"Vercel","name":"shop","result":"live","prs":[{"n":1,"title":"Add cart"}]}'
  echo '{"at":"2021-03-05T10:00:00Z","platform":"Vercel","name":"docs","result":"failed"}'
  echo '{"at":"2020-04-05T10:00:00Z","platform":"Vercel","name":"other","result":"live"}'; } > "$DEPLOYS_CONFIG/journal.jsonl"
expect "that day, only what went live" "$(lib x_on_this_day_main 03-05 --json | jq -c '[.deploys[] | [.project, .titles]]')" '[["shop",["Add cart"]]]'
rc=0; lib x_on_this_day_main March >/dev/null 2>&1 || rc=$?
expect "a day is MM-DD" "$rc" 2
exit "$fails"
