#!/bin/bash
# deploys morning names the open Codex findings of all scans (lib/morning.sh morning_codex, from codex_open_summary).
. "$(dirname "$0")/lib.sh"
m() { cli morning --offline --no-notify --no-file "$@" 2>/dev/null; }
expect "no scan: no line" "$(m | grep -c 'Codex bugs')" "0"
expect "no scan: null in --json" "$(m --json | jq -c .codex)" "null"

mkdir -p "$DEPLOYS_CONFIG/codex"
# An older scan and the newest one, of other repos: both count, the newest may have read one repo only.
echo '{"at":"2026-01-01T06:00:00Z","dryRun":false,"findings":9,"repos":[{"repo":"old","status":"scanned","findings":[{"severity":"high","file":"a","line":1,"title":"t","detail":"d"}]}]}' \
  > "$DEPLOYS_CONFIG/codex/2026-01-01-060000.json"
cat > "$DEPLOYS_CONFIG/codex/2026-01-02-060000.json" <<'JSON'
{"at":"2026-01-02T06:00:00Z","dryRun":false,"findings":3,"repos":[
 {"repo":"shop","status":"scanned","findings":[
   {"severity":"low","file":"a.js","line":3,"title":"off by one","detail":"d"},
   {"severity":"high","file":"b.js","line":9,"title":"null deref","detail":"d"}]},
 {"repo":"blog\u001b[2J","status":"scanned","findings":[{"severity":"medium","file":"c.py","line":1,"title":"t","detail":"d"}]},
 {"repo":"docs","status":"unchanged","findings":[]},
 {"repo":"api","status":"error","error":"codex exited 1"}]}
JSON
o="$(m --json)"
expect "all open findings: counts" "$(jq -c '.codex | [.at, .findings, .high, .medium, .low, .errors]' <<<"$o")" '["2026-01-02T06:00:00Z",4,2,1,1,1]'
expect "the repos with findings" "$(jq -c '[.codex.repos[].findings]' <<<"$o")" '[2,1,1]'
expect "a repo name without control characters" "$(jq -r '.codex.repos[1].repo' <<<"$o" | LC_ALL=C grep -c "$(printf '\033')")" "0"
has "a high finding is a thing to do" "$(jq -c '.todo' <<<"$o")" '"command":"deploys codex open"'
t="$(m)"
has "the line" "$t" "Codex bugs: 4 (2 high) in shop 2, blog"
has "the line: errors" "$t" "1 repo(s) not scanned"
has "the line: when and where to look" "$t" "scan of 2026-01-02 06:00 UTC  ->  deploys codex open"
DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="cat > $tmp/note" cli morning --offline --no-file >/dev/null 2>&1
has "the notification counts them" "$(cat "$tmp/note" 2>/dev/null)" "4 Codex findings"

# Full scans without findings: the line says 0, no thing to do.
rm "$DEPLOYS_CONFIG"/codex/2026-01-0[12]-*.json
echo '{"at":"2026-01-03T06:00:00Z","dryRun":false,"findings":0,"repos":[{"repo":"shop","status":"scanned","findings":[]}]}' > "$DEPLOYS_CONFIG/codex/2026-01-03-060000.json"
t="$(m)"
has "no findings: 0" "$t" "Codex bugs: 0, scan of 2026-01-03"
expect "no findings: no arrow" "$(grep 'Codex bugs' <<<"$t" | grep -c 'deploys codex open')" "0"
expect "no findings: no thing to do" "$(m --json | jq '[.todo[] | select(.command == "deploys codex open")] | length')" "0"
# A broken file: left out, the others still count.
echo 'not json' > "$DEPLOYS_CONFIG/codex/2026-01-04-060000.json"
expect "a broken file: the report all the same" "$(m --json | jq -c '[.codex.findings, (.deployed | type)]')" '[0,"array"]'
exit "$fails"
