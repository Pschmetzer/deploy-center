#!/bin/bash
# deploys freeze-breaches (lib/x-freeze-breaches.sh): every case of ios/Tests/fixtures/freeze-breaches/cases.json (the
# table the iPhone's FreezeBreach.swift is checked with too), the text, the exit code and that it writes nothing.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/freeze-breaches/cases.json
expect "fixture: 14 cases" "$(jq length "$cases")" "14"
while IFS= read -r c; do
  name="$(jq -r .case <<<"$c")"
  jq -c .file <<<"$c" > "$tmp/deploy-center.json"
  jq -c '.journal[]' <<<"$c" > "$DEPLOYS_JOURNAL"
  have="$(DEPLOYS_FREEZE_BREACHES_NOW="$(jq -r .now <<<"$c")" cli freeze-breaches --file "$tmp/deploy-center.json" --days "$(jq -r .days <<<"$c")" --json --exit-zero \
    | jq -c '[[.breaches[] | [.at, .name, .result, .freeze]], [.breakGlass[] | [.at, .name]]]')"
  expect "freeze breaches: $name" "$have" "$(jq -c '[.breaches, .breakGlass]' <<<"$c")"
done < <(jq -c '.[]' "$cases")

jq -c '.[] | select(.case == "break glass of another project does not") | .file' "$cases" > "$tmp/deploy-center.json"
jq -c '.[] | select(.case == "break glass of another project does not") | .journal[]' "$cases" > "$DEPLOYS_JOURNAL"
export DEPLOYS_FREEZE_BREACHES_NOW=1799582400   # 2027-01-10 12:00 UTC
before="$(cksum < "$DEPLOYS_JOURNAL")"
t="$(cli freeze-breaches --file "$tmp/deploy-center.json")"; rc=$?
has "text: the heading" "$t" "Freeze breaches, last 90 days (1 freeze(s) in the file):"
has "text: the breach" "$t" "2026-12-22T10:05:00Z vercel shop-web live in the freeze: Year end"
has "text: the break glass apart" "$t" "Break glass (--force), not counted: 1"
expect "a breach is exit 1" "$rc" "1"
expect "--exit-zero" "$(cli freeze-breaches --file "$tmp/deploy-center.json" --exit-zero >/dev/null; echo $?)" "0"
expect "the journal is only read" "$(cksum < "$DEPLOYS_JOURNAL")" "$before"
printf 'not json\n{"at":"2026-12-22T11:00:00Z","platform":"vercel","name":"shop-web","result":"live"}\n' >> "$DEPLOYS_JOURNAL"
expect "a broken line is skipped" "$(cli freeze-breaches --file "$tmp/deploy-center.json" --json --exit-zero | jq '.breaches | length')" "2"
: > "$DEPLOYS_JOURNAL"
has "an empty journal" "$(cli freeze-breaches --file "$tmp/deploy-center.json")" "  none"
expect "an empty journal is exit 0" "$(cli freeze-breaches --file "$tmp/deploy-center.json" >/dev/null; echo $?)" "0"
expect "--days 0 is refused" "$(cli freeze-breaches --file "$tmp/deploy-center.json" --days 0 >/dev/null 2>&1; echo $?)" "2"
echo '{"freeze": {"from": "2026-12-20"}}' > "$tmp/bad.json"
has "a file with problems is refused" "$(cli freeze-breaches --file "$tmp/bad.json" 2>&1)" "has problems"
echo '{"freeze": {"from": "2026-12-20", "to": "2026-12-21", "tz": "Mars/Olympus"}}' > "$tmp/zone.json"
has "an unknown zone is refused" "$(cli freeze-breaches --file "$tmp/zone.json" 2>&1)" "unknown time zone"
# the holidays are those of the report's clock, not of DEPLOYS_NOW
echo '{"freeze": {"holidays": "DE"}}' > "$tmp/holidays.json"
echo '{"at":"2026-12-25T10:00:00Z","platform":"vercel","name":"shop-web","result":"live"}' > "$DEPLOYS_JOURNAL"
expect "holidays follow the report's clock" \
  "$(DEPLOYS_NOW="thu 10:00 2031-05-01" cli freeze-breaches --file "$tmp/holidays.json" --json --exit-zero | jq '.breaches | length')" "1"
exit "$fails"
