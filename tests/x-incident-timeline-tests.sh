#!/bin/bash
# deploys incident: the timeline from the journal and the end note; memo_hint: the sticky note as a hint.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG/incidents"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; old="2020-01-01T00:00:00Z"
{ printf '{"at":"%s","platform":"vercel","name":"demo-shop","result":"live","detail":"deploy | bad\\nline","sha":"abcdef1234567","by":"sam"}\n' "$now"
  printf '{"at":"%s","platform":"vercel","name":"demo-shop","result":"live","detail":"too old"}\n' "$old"
  printf '{"at":"%s","platform":"vercel","name":"other","result":"live","detail":"other project"}\n' "$now"; } > "$DEPLOYS_JOURNAL"
tl="$(lib incident_timeline demo-shop)"
expect "one row, the last 24 hours of that project" "$(printf '%s\n' "$tl" | grep -c .)" 1
expect "commit and who" "$(printf '%s' "$tl" | grep -c '| abcdef1 | sam |')" 1
expect "no pipe or newline from the detail" "$(printf '%s' "$tl" | tr -cd '|' | wc -c | tr -d ' ')" 5
# the end note
printf '# Postmortem: x\n\n- Started: 2020-01-01T00:00:00Z\n' > "$DEPLOYS_CONFIG/incidents/a.md"
lib incident_end_note >/dev/null
expect "end and duration appended" "$(grep -c '^- Ended: \|^- Duration: ' "$DEPLOYS_CONFIG/incidents/a.md")" 2
lib incident_end_note >/dev/null
expect "only once" "$(grep -c '^- Ended: ' "$DEPLOYS_CONFIG/incidents/a.md")" 1
# memo hint
lib x_memo_main demo-shop "wait for the client" >/dev/null
expect "hint on stderr only" "$(lib memo_hint demo-shop 2>&1 >/dev/null | grep -c 'Note on demo-shop: wait for the client')" 1
expect "nothing on stdout" "$(lib memo_hint demo-shop 2>/dev/null | wc -c | tr -d ' ')" 0
expect "other project: silent" "$(lib memo_hint other 2>&1 | wc -c | tr -d ' ')" 0
expect "list form" "$(lib memo_hint_list '[{"name":"demo-shop"}]' 2>&1 | grep -c 'wait for the client')" 1
echo broken > "$DEPLOYS_CONFIG/memos.json"
expect "damaged file: silent, no failure" "$(lib memo_hint demo-shop 2>&1; echo $?)" "0"
exit "$fails"
