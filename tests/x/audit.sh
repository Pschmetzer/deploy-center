#!/bin/bash
# deploys audit (lib/x-audit.sh): verify and import an iPhone audit log (ios/Tests/fixtures/audit/iphone.jsonl, written by
# ios/App/AuditLog.swift), list it with this Mac's journal and the team journal, filters, CSV, ECS, summary. Made-up names.
. "$(dirname "$0")/lib.sh"
fx=ios/Tests/fixtures/audit/iphone.jsonl
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
jline() {  # jline <at> <name> <result> [by] [detail]: a journal line with its hash chain
  local prev=""; [ ! -s "$DEPLOYS_JOURNAL" ] || prev="$(tail -n 1 "$DEPLOYS_JOURNAL" | sha)"
  jq -nc --arg at "$1" --arg n "$2" --arg r "$3" --arg by "${4:-}" --arg d "${5:-}" --arg h "$prev" \
    '{at:$at, platform:"Vercel", name:$n, result:$r, seconds:null, detail:$d} + (if $by == "" then {} else {by:$by} end) + {prevHash:(if $h == "" then null else $h end)}' >> "$DEPLOYS_JOURNAL"
}

expect "nothing yet" "$(cli audit list --since 2026-01-01)" "Nothing in that time."
has "no imports yet" "$(cli audit imports)" "No audit log imported yet"

# verify: the phone's file holds; a changed line is found.
has "verify: the phone's chain" "$(cli audit verify "$fx")" "No broken link"
sed '3s/shop-api/shop-apx/' "$fx" > "$tmp/changed.jsonl"
cli audit verify "$tmp/changed.jsonl" >/dev/null; expect "verify: a changed line, exit 1" "$?" "1"
expect "verify --json" "$(cli audit verify "$fx" --json | jq -c '[.lines, .linked, .broken]')" '[5,4,[]]'
# IDEEN-74 315, 316: the same chain files as the iPhone app's tests (ios/Tests/audit-tests.swift), the same answers.
chain=ios/Tests/fixtures/audit/chain
expect "verify, shared with the app: cases.json has cases" "$(jq -e 'type == "array" and length > 0' "$chain/cases.json" >/dev/null 2>&1 && echo yes)" "yes"
while IFS= read -r c; do
  f="$(jq -r .file <<<"$c")"
  expect "verify, shared with the app: $f" "$(cli audit verify "$chain/$f" --json 2>/dev/null | jq -c '{lines, linked, unlinked, broken}')" "$(jq -c .want <<<"$c")"
done < <(jq -c '.[]' "$chain/cases.json")

# import: refused when broken, not JSON, or a key in it; then once, again (no copy), grown (replaced).
cli audit import "$tmp/changed.jsonl" >/dev/null 2>&1; expect "import: a broken chain is refused" "$?" "1"
printf 'hello\n' > "$tmp/text.txt"; cli audit import "$tmp/text.txt" >/dev/null 2>&1; expect "import: no log is refused" "$?" "1"
jq -c '.detail = "deploy with VERCEL_TOKEN=abcd1234efgh5678ijkl"' "$fx" | head -n 1 > "$tmp/key.jsonl"
cli audit import "$tmp/key.jsonl" >/dev/null 2>&1; expect "import: a key in a line is refused" "$?" "1"
expect "import: nothing kept after refusals" "$(ls "$DEPLOYS_CONFIG/audit" 2>/dev/null | wc -l | tr -d ' ')" "0"
head -n 3 "$fx" > "$tmp/part.jsonl"
has "import: the first part" "$(cli audit import "$tmp/part.jsonl")" "Imported 3 entries"
has "import: the same again" "$(cli audit import "$tmp/part.jsonl")" "Already imported"
has "import: the grown log replaces it" "$(cli audit import "$fx")" "Updated: 2 new entries, 5 in all"
has "import: a shorter copy later" "$(cli audit import "$tmp/part.jsonl")" "the copy here is longer"
expect "import: one file" "$(ls "$DEPLOYS_CONFIG/audit" | wc -l | tr -d ' ')" "1"
f="$(ls "$DEPLOYS_CONFIG/audit"/*.jsonl)"
expect "import: the folder is private" "$(ls -ld "$DEPLOYS_CONFIG/audit" | cut -c1-10)" "drwx------"
expect "import: the file is private" "$(ls -l "$f" | cut -c1-10)" "-rw-------"
expect "import: the bytes are kept (chain)" "$(cmp -s "$f" "$fx"; echo $?)" "0"
{ head -n 3 "$fx"; jq -c '.detail = "another phone"' <<<"$(sed -n 4p "$fx")"; } > "$tmp/other.jsonl"
cli audit import "$tmp/other.jsonl" >/dev/null 2>&1; expect "import: another log with the same start is refused" "$?" "1"
has "imports: listed" "$(cli audit imports)" "5 entries  2026-12-23T04:26:40Z"

# The Mac's journal and the team journal next to it.
jline 2026-12-22T10:00:00Z shop-web live dev-two
jline 2026-12-22T11:00:00Z shop-api skipped "" "outside the window"
printf '{"at":%s,"kind":"forced","project":"shop-api","platform":"render","sha":"9b1d2e4","by":"dev-two","need":1,"approvals":[],"reason":"hotfix for the checkout"}\n' "$(jq -nr '"2026-12-22T12:00:00Z" | fromdateiso8601')" > "$DEPLOYS_CONFIG/team-journal.jsonl"
j="$(cli audit list --since 2026-12-01 --json)"
expect "list: every source" "$(jq -c 'map(.source) | unique' <<<"$j")" '["iphone","mac","team"]'
expect "list: oldest first" "$(jq -r '.[0].at' <<<"$j")" "2026-12-22T10:00:00Z"
expect "list: actions" "$(jq -c 'map(.action)' <<<"$j")" '["deploy","refused","force","key","deploy","refused","rollback","cancel"]'
expect "list: the iPhone's event code" "$(jq -r '.[4].event' <<<"$j")" "deploy.started"
expect "list --by" "$(cli audit list --since 2026-12-01 --by dev-one --json | jq -c 'map(.action)')" '["deploy","rollback"]'
expect "list --project and --action" "$(cli audit list --since 2026-12-01 --project shop-api --action refused,force --json | jq -c 'map(.source)')" '["mac","team","iphone"]'
expect "list --source" "$(cli audit list --since 2026-12-01 --source iphone --json | jq length)" "5"
expect "list --until" "$(cli audit list --since 2026-12-01 --until 2026-12-22 --json | jq length)" "3"
expect "list --days: the fixture is not in the last 30 days of a run before it" "$(cli audit list --days 0 --json | jq 'map(select(.at < "2026-12-01")) | length')" "0"
t="$(cli audit list --since 2026-12-01)"
has "text: a line" "$t" "2026-12-22T12:00:00Z  team  force    shop-api  by dev-two  hotfix for the checkout"
has "text: the count" "$t" "8 entries."
c="$(cli audit list --since 2026-12-01 --csv)"
expect "csv: a header and a line each" "$(wc -l <<<"$c" | tr -d ' ')" "9"
has "csv: header" "$c" "at,source,by,project,platform,action,outcome,event,detail,origin"
printf '{"at":%s,"kind":"forced","project":"shop-web","by":"dev-two","reason":"=HYPERLINK(\\"x\\")"}\n' "$(jq -nr '"2026-12-22T13:00:00Z" | fromdateiso8601')" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
has "csv: a formula is defused" "$(cli audit list --since 2026-12-01 --csv)" "\"'=HYPERLINK(\"\"x\"\")\""
e="$(cli audit list --since 2026-12-01 --ecs | head -n 1)"
expect "ecs: field names" "$(jq -c '[."@timestamp", .event.action, .event.dataset, .user.name, .service.name, .labels.source]' <<<"$e")" '["2026-12-22T10:00:00Z","deploy","deploycenter.audit","dev-two","shop-web","mac"]'
expect "ecs: no null fields" "$(cli audit list --since 2026-12-01 --ecs | grep -c null)" "0"

s="$(cli audit summary --month 2026-12 --json)"
expect "summary: counts" "$(jq -c '[.entries, .refused, .forced, (.people | length)]' <<<"$s")" '[9,2,2,2]'
expect "summary: by source" "$(jq -c '.bySource' <<<"$s")" '{"iphone":5,"mac":2,"team":2}'
has "summary: text" "$(cli audit summary --month 2026-12)" "Audit 2026-12: 9 entries"
expect "summary: another month" "$(cli audit summary --month 2026-11 --json | jq .entries)" "0"
cli audit summary --month 12-2026 >/dev/null 2>&1; expect "summary: bad month, usage error" "$?" "2"
cli audit list --since yesterday >/dev/null 2>&1; expect "list: bad date, usage error" "$?" "2"
cli audit nonsense >/dev/null 2>&1; expect "unknown subcommand: usage error" "$?" "2"
expect "the journal was not changed" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "2"
has "listed in more" "$(cli more)" "audit"

# Review fixes: empty input, the right line number, a last line without a newline, --days 08, ECS outcome, masking.
printf '\n\n' > "$tmp/blank.jsonl"; o="$(cli audit import "$tmp/blank.jsonl" 2>&1)"; expect "import: only empty lines, refused" "$?" "1"
has "import: says it holds no entries" "$o" "holds no entries"
{ head -n 2 "$fx"; echo 'not json'; } > "$tmp/third.jsonl"
has "import: the bad line's number" "$(cli audit import "$tmp/third.jsonl" 2>&1)" "line 3 is no entry"
expect "imports: a last line without a newline counts" "$(printf '%s' "$(cat "$f")" > "$f.x"; . lib/x-audit.sh; audit_lines "$f.x"; rm -f "$f.x")" "5"
expect "list --days 08: eight days, no octal error" "$(cli audit list --days 08 --json 2>&1 | jq -r type)" "array"
expect "ecs: outcome success or failure, raw result in labels" "$(cli audit list --since 2026-12-01 --ecs | jq -sc '[.[0].event.outcome, .[0].labels.result, (map(.event.outcome // empty) | unique)]')" '["success","live",["success"]]'
printf '{"at":%s,"kind":"forced","project":"shop-web","by":"dev-two","reason":"used ghp_abcdefghijklmnop1234 to fix"}\n' "$(jq -nr '"2026-12-22T14:00:00Z" | fromdateiso8601')" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
l="$(cli audit list --since 2026-12-01 --json)"
expect "list: a key in a --force reason is masked" "$(jq -r 'map(select(.detail | startswith("used"))) | .[0].detail' <<<"$l")" "used [masked] to fix"
has "csv: masked too" "$(cli audit list --since 2026-12-01 --csv)" "used [masked] to fix"
printf '{"at":%s,"kind":"forced","project":"shop-web","by":"ci@example.invalid","reason":"password: my secret phrase\\nthen ghp_abcdefghijklmnop5678 too"}\n' "$(jq -nr '"2026-12-22T15:00:00Z" | fromdateiso8601')" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
printf '{"at":%s,"kind":"forced","project":"%s","by":"dev-two","reason":"-----BEGIN RSA PRIVATE KEY----- abc"}\n' "$(jq -nr '"2026-12-22T16:00:00Z" | fromdateiso8601')" "$(printf 'p%.0s' $(seq 5000))" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
l="$(cli audit list --since 2026-12-01 --json)"
expect "list: still whole JSON after a password, a newline and a long name" "$(jq length <<<"$l")" "12"
expect "list: no key after a newline or a password" "$(jq -r 'map(.detail) | join("|")' <<<"$l" | grep -c 'ghp_\|secret phrase')" "0"
expect "list: who did it is not masked" "$(jq -r 'map(select(.at == "2026-12-22T15:00:00Z")) | .[0].by' <<<"$l")" "ci@example.invalid"
expect "list: a private key block" "$(jq -r 'map(select(.at == "2026-12-22T16:00:00Z")) | .[0].detail' <<<"$l")" "[masked private key]"
# Retention of the imports: by the age of their newest entry.
has "retention: lists the import" "$(cli audit retention --days 36500)" "entries  newest"
expect "retention: pure, an old one" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; audit_retention_from "$1" 1798761600 30' _ '[{"file":"a.jsonl","entries":2,"from":"2026-01-01T00:00:00Z","to":"2026-01-02T00:00:00.5Z"},{"file":"b.jsonl","entries":1,"from":"","to":""}]' | jq -c 'map([.ageDays,.old])')" '[[364,true],[null,false]]'
cli audit retention --prune >/dev/null 2>&1; expect "retention: --prune without --yes: exit 2" "$?" "2"
has "retention: a long period keeps it" "$(cli audit retention --days 36500 --prune --yes)" "Deleted 0"
# "young" counted from today: the fixture's dates are fixed, so a fixed --days would turn it old.
young="$(jq -rs 'map(.at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) | max as $t | [((now - $t) / 86400 | floor) + 1, 1] | max' "$fx")"
has "retention: --prune keeps a log whose newest entry is young" "$(cli audit retention --days "$young" --prune --yes; cli audit imports)" ".jsonl  5 entries"
# IDEEN-74 287: an export for an auditor, with a head that names the period.
o="$(cli audit export --from 2026-12-01 --to 2026-12-31)"
expect "export: three # lines, then the CSV header" "$(printf '%s\n' "$o" | sed -n 4p)" "at,source,by,project,platform,action,outcome,event,detail,origin"
has "export: the head names the period" "$(printf '%s\n' "$o" | head -n 1)" "2026-12-01 to 2026-12-31"
expect "export: the count in the head is the number of rows" "$(printf '%s\n' "$o" | sed -n 2p | cut -d' ' -f2)" "$(( $(printf '%s\n' "$o" | grep -c '') - 4 ))"
expect "export: --project narrows it" "$(cli audit export --from 2026-12-01 --to 2026-12-31 --project nothing-here | sed -n 2p | cut -d' ' -f2)" "0"
cli audit export --from 2026-12-31 --to 2026-12-01 >/dev/null 2>&1; expect "export: from after to is a usage error" "$?" "2"
cli audit export --from 2026-12-01 >/dev/null 2>&1; expect "export: both dates are needed" "$?" "2"
cli audit export --from 2026-02-30 --to 2026-03-01 >/dev/null 2>&1; expect "export: a day that is no calendar day is a usage error" "$?" "2"
cli audit export --from 2026-12-01 --to >/dev/null 2>&1; expect "export: an option without its value is a usage error" "$?" "2"
exit "$fails"
