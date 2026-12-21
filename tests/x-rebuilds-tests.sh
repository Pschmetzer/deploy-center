#!/bin/bash
# deploys rebuilds: the same commit built more than once by one project (journal fixture, no network).
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
d() { bash ./deploys "$@"; }
rc() { local r=0; "$@" >/dev/null 2>&1 || r=$?; echo "$r"; }

expect "no journal: says so, exit 0" "$(d rebuilds --days 36500 | head -1):$(rc d rebuilds)" "No commit was built 2 times or more by one project in the last 36500 days.:0"
printf '%s\n' \
  '{"at":"2026-12-10T10:00:00Z","platform":"vercel","name":"demo-shop","result":"live","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-10T10:20:00Z","platform":"vercel","name":"demo-shop","result":"failed","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-10T10:30:00Z","platform":"vercel","name":"demo-shop","result":"live","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-10T10:40:00Z","platform":"vercel","name":"demo-shop","result":"live","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-11T09:00:00Z","platform":"vercel","name":"demo-shop","result":"live","sha":"bbbbbbb2"}' \
  '{"at":"2026-12-11T09:10:00Z","platform":"vercel","name":"demo-shop","result":"live","sha":"bbbbbbb2"}' \
  '{"at":"2026-12-12T09:00:00Z","platform":"render","name":"demo-api","result":"live","sha":"ccccccc3"}' \
  '{"at":"2026-12-12T09:05:00Z","platform":"vercel","name":"demo-api","result":"live","sha":"ccccccc3"}' \
  '{"at":"2026-12-12T09:06:00Z","platform":"vercel","name":"demo-docs","result":"live"}' \
  '{"at":"2026-12-12T09:07:00Z","platform":"vercel","name":"demo-docs","result":"live"}' > "$DEPLOYS_JOURNAL"
o="$(d rebuilds --days 36500 --json)"
expect "one project: 3 re-runs over 2 commits, the failed line is no build" "$(jq -c '[.projects[] | [.project, .commits, .extraBuilds, .worst.sha, .worst.builds]]' <<<"$o")" '[["vercel/demo-shop",2,3,"aaaaaaa",3]]'
expect "two platforms are no re-run (that is double-builds)" "$(jq -c '[.projects[].project | select(test("api"))] | length' <<<"$o")" "0"
expect "lines without a commit are left out" "$(jq -c '[.projects[].project | select(test("docs"))] | length' <<<"$o")" "0"
expect "--min 3 keeps only the commit built three times" "$(d rebuilds --days 36500 --min 3 --json | jq -c '[.projects[0].commits, .projects[0].extraBuilds]')" "[1,2]"
expect "--project of another name: nothing" "$(d rebuilds --days 36500 --project demo-api --json | jq -c '.projects | length')" "0"
expect "text names the project and the count" "$(d rebuilds --days 36500 | sed -n 2p | cut -c1-60)" "  vercel/demo-shop: 3 re-run(s) over 2 commit(s); most: aaaa"
expect "a short window sees none (the fixture is old)" "$(d rebuilds --days 1 --json | jq -c '.projects | length')" "0"
expect "--days 0 is a usage error" "$(rc d rebuilds --days 0)" "2"
expect "--min 1 is a usage error" "$(rc d rebuilds --min 1)" "2"
expect "unknown option is a usage error" "$(rc d rebuilds --bogus)" "2"
echo 'not json' > "$DEPLOYS_JOURNAL"
expect "a damaged journal gives no error text and exit 0" "$(d rebuilds --days 36500 2>&1 | head -1 | cut -c1-20):$(rc d rebuilds --days 36500)" "No commit was built :0"
exit "$fails"
