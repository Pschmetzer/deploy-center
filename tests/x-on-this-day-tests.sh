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
# The day is the one on this computer: 00:30 in a zone east of UTC is still the day before in UTC.
export TZ=CET-1
echo '{"at":"2020-06-09T23:30:00Z","platform":"Vercel","name":"night","result":"live"}' > "$DEPLOYS_JOURNAL"
expect "a deploy just after local midnight counts for the local day" "$(lib x_on_this_day_main 06-10 --json | jq -c '[.deploys[] | [.project, .date]]')" '[["night","2020-06-10"]]'
expect "and not for the day before" "$(lib x_on_this_day_main 06-09 --json | jq '.deploys | length')" 0
has_line="$(lib x_on_this_day_main 06-10 | head -n 1)"
expect "the text shows the local date" "$has_line" "2020-06-10  night (Vercel)"
export TZ=EAST-14
today="$(date +%m-%d)"
jq -nc --arg d "2020-$today" '{at: (("\($d)T00:30:00Z" | fromdateiso8601) - 14 * 3600 | todate), platform: "Vercel", name: "early", result: "live"}' > "$DEPLOYS_JOURNAL"
expect "without a day it is the local today" "$(lib x_on_this_day_main --json | jq -r '.day + " " + (.deploys | map(.project) | join(","))')" "$today early"
exit "$fails"
