#!/bin/bash
# deploys since-incident: a journal written here; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=Europe/Berlin
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
d() { bash ./deploys "$@"; }

now="$(jq -nr '"2026-12-20T12:00:00Z" | fromdateiso8601')"
expect "local time" "$(lib incident_epoch "2026-12-20 13:00" "$now")" "$now"
expect "a time of today" "$(lib incident_epoch "13:00" "$now")" "$now"
expect "hours ago" "$(lib incident_epoch 2h "$now")" "$((now - 7200))"
expect "nonsense" "$(lib incident_epoch yesterdayish "$now")" ""

printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"vercel","name":"shop","result":"live","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-20T09:00:00Z","platform":"vercel","name":"shop","result":"live","sha":"bbbbbbb2","prs":[{"n":7,"title":"Cart"}]}' \
  '{"at":"2026-12-20T13:00:00Z","platform":"vercel","name":"shop","result":"live","sha":"ccccccc3"}' \
  '{"at":"2026-12-20T09:30:00Z","platform":"render","name":"api","result":"failed","sha":"ddddddd4"}' > "$DEPLOYS_JOURNAL"
out="$(DEPLOYS_NOW="$now" d since-incident 2026-12-20 13:00 --offline --json)"
expect "only what went live before" "$(jq -c '[.deploys[] | [.project, .sha, .prev, .minutesBefore, (.prs | length)]]' <<<"$out")" '[["shop","bbbbbbb2","aaaaaaa1",180,1]]'
expect "no moment" "$(d since-incident >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
