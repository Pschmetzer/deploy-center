#!/bin/bash
# deploys journal-tail (lib/x-journal-tail.sh): the journal as one line per entry, filtered; --no-follow ends.
. "$(dirname "$0")/lib.sh"
{ echo '{"at":"2026-12-12T10:00:01Z","platform":"vercel","name":"web","result":"live","detail":"ok"}'
  echo '{"at":"2026-12-12T10:05:02Z","platform":"vercel","name":"api","result":"failed","detail":"boom\u001b[31m"}'
  echo 'not json'
  echo '{"at":"2026-12-12T10:09:03Z","platform":"render","name":"web","result":"rollback","detail":""}'; } > "$DEPLOYS_JOURNAL"
o="$(cli journal-tail --no-follow)"
expect "three lines, the broken one skipped" "$(wc -l <<<"$o" | tr -d ' ')" "3"
has "time, result and project" "$o" "10:05:02  failed  vercel/api  boom"
expect "no escape codes from the detail" "$(grep -c $'\x1b' <<<"$o")" "0"
expect "--project" "$(cli journal-tail --no-follow --project web | wc -l | tr -d ' ')" "2"
expect "--result" "$(cli journal-tail --no-follow --result failed | wc -l | tr -d ' ')" "1"
expect "--lines" "$(cli journal-tail --no-follow --lines 1)" "10:09:03  rollback  render/web  "
expect "no journal" "$(DEPLOYS_JOURNAL="$tmp/none" cli journal-tail --no-follow)" "No journal yet."
cli journal-tail --lines x >/dev/null 2>&1; expect "bad --lines exits 2" "$?" "2"
exit "$fails"
