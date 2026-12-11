#!/bin/bash
# deploys slowbuilds (lib/x-slowbuilds.sh): recent builds against the usual build time, from the journal.
. "$(dirname "$0")/lib.sh"
h() { date -u -d "@$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ; }
L() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"live","seconds":%s,"detail":""}\n' "$(h "$1")" "$2" "$3"; }
{ for i in 1 2 3 4 5 6; do L $((100 - i)) web 60; done; L 5 web 100; L 4 web 110; L 3 web 90
  for i in 1 2 3 4 5 6; do L $((100 - i)) api 50; done; L 5 api 55; L 4 api 52; L 3 api 58
  L 50 young 30; L 4 young 300
  printf '{"at":"%s","platform":"Vercel","name":"web","result":"failed","seconds":900}\nnot json\n' "$(h 2)"; } > "$DEPLOYS_JOURNAL"
out="$(cli slowbuilds)"; rc=$?
expect "a slower project exits 1" "$rc" "1"
has "names the slower project" "$out" "SLOWER  web (Vercel): 100s against usually 60s (+67%)"
has "a steady project is ok" "$out" "ok      api (Vercel)"
has "a young project is not compared" "$out" "young (Vercel): too few builds"
expect "json counts one slower project" "$(cli slowbuilds --json | jq -c '[.slower, (.projects|map(.project))]')" '[1,["web","api","young"]]'
expect "failed builds are ignored" "$(cli slowbuilds --json | jq '.projects[]|select(.project=="web").recentSeconds')" "100"
cli slowbuilds --threshold 100 >/dev/null; expect "a higher threshold passes" "$?" "0"
expect "--project narrows" "$(cli slowbuilds --project api --json | jq '.projects|length')" "1"
expect "an empty journal is fine" "$(DEPLOYS_JOURNAL="$tmp/none" cli slowbuilds | head -n 2 | tail -n 1)" "  No timed builds in the journal for this time."
cli slowbuilds --days x >/dev/null 2>&1; expect "bad option exits 2" "$?" "2"
{ for i in 1 2 3 4 5 6 7 8; do L $((60 - i)) one 60; done; L 2 one 600; } > "$DEPLOYS_JOURNAL"
cli slowbuilds --recent 1 --project one >/dev/null; expect "--recent 1 can find a slow build" "$?" "1"
{ for i in 1 2 3 4 5 6 7 8; do L $((60 - i)) few 60; done; } > "$DEPLOYS_JOURNAL"
expect "--recent above the build count compares nothing" "$(cli slowbuilds --recent 10 --json | jq '.projects[0].percent')" "null"
cli slowbuilds --recent 00 >/dev/null 2>&1; expect "--recent 00 is refused" "$?" "2"
cli slowbuilds --days 000 >/dev/null 2>&1; expect "--days 000 is refused" "$?" "2"
expect "007 is seven" "$(cli slowbuilds --days 007 --json | jq .days)" "7"
{ for i in 1 2 3 4; do L $((60 - i)) eq 90; done; for i in 1 2 3; do L $((10 - i)) eq 126; done; } > "$DEPLOYS_JOURNAL"
cli slowbuilds --project eq >/dev/null; expect "exactly at the threshold is not slower" "$?" "0"
has "listed in more" "$(cli more)" "slowbuilds"
exit "$fails"
