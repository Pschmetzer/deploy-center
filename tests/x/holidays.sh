#!/bin/bash
# deploys holidays (lib/x-holidays.sh): every case of ios/Tests/fixtures/holidays/cases.json (the table the iPhone's
# Holidays.swift is checked with too: DE with several Länder, AT, CH, US, 2026–2030), and the options.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/holidays/cases.json
. lib/x-holidays.sh
while IFS=$'\t' read -r name ok_; do
  expect "holidays: $name" "$ok_" "true"
done < <(jq -r "$HOLIDAYS_JQ"'.[] | ["\(.country)\(if .region then "-" + .region else "" end) \(.year)",
  ((holidays(.year; .country; .region // "") | map([.date, .id])) == .days | tostring)] | @tsv' "$cases")
expect "fixture: 45 cases" "$(jq length "$cases")" "45"
expect "easter 2026" "$(jq -nr "$HOLIDAYS_JQ"'easter(2026) | iso')" "2026-04-05"
expect "easter 2038 (late)" "$(jq -nr "$HOLIDAYS_JQ"'easter(2038) | iso')" "2038-04-25"
expect "easter 2285 (earliest possible)" "$(jq -nr "$HOLIDAYS_JQ"'easter(2285) | iso')" "2285-03-22"
expect "repentance day on 22 November when that is a Wednesday (2028)" "$(jq -nr "$HOLIDAYS_JQ"'holidays(2028; "DE"; "SN") | map(select(.id == "repentance"))[0].date')" "2028-11-22"
expect "every id has a name" "$(jq -nr "$HOLIDAYS_JQ"'[("DE","AT","CH","US") as $c | holidays(2027; $c; "BB"), holidays(2027; "DE"; ("BY","SN","TH","BE")) | .[] | select(.name == null or .de == null)] | length')" "0"

t="$(cli holidays 2027 --region by)"
has "text: the heading" "$t" "Public holidays DE-BY, 2027:"
has "text: a line" "$t" "2027-05-27 Thu  Corpus Christi (Fronleichnam)"
expect "json" "$(cli holidays 2026 --country at --json | jq -c '[.country, .region, (.days | length), .days[0].date]')" '["AT",null,13,"2026-01-01"]'
d="$(cli holidays 2030 --country us --dates)"
expect "--dates: one a line" "$(wc -l <<<"$d" | tr -d ' ')" "11"
expect "--dates: thanksgiving 2030" "$(sed -n 10p <<<"$d")" "2030-11-28"
up="$(cli holidays --upcoming --dates --country ch)"
expect "--upcoming: nothing before today" "$(awk -v t="$(date -u +%Y-%m-%d)" '$0 < t' <<<"$up" | wc -l | tr -d ' ')" "0"
[ "$(wc -l <<<"$up" | tr -d ' ')" -ge 8 ]; expect "--upcoming: this year's rest and next year" "$?" "0"
cli holidays --region by --country us >/dev/null 2>&1; expect "a region outside DE: usage error" "$?" "2"
cli holidays --region XX >/dev/null 2>&1; expect "an unknown Land: usage error" "$?" "2"
cli holidays --country FR >/dev/null 2>&1; expect "an unknown country: usage error" "$?" "2"
cli holidays 1800 >/dev/null 2>&1; expect "a year out of range: usage error" "$?" "2"
has "listed in more" "$(cli more)" "holidays"
exit "$fails"
