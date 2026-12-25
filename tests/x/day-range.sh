#!/bin/bash
# --since and --until of digest, timeline and export, and doctor's line about a newer release. No network.
# Run: bash tests/x/day-range.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
row() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"live","seconds":null,"detail":"","prevHash":null}\n' "$1" "$2"; }
{ row 2026-03-01T23:59:58Z before; row 2026-03-02T00:00:00Z first; row 2026-03-04T23:59:59Z last; row 2026-03-05T00:00:00Z midnight; row 2026-03-05T09:00:00Z after; } > "$DEPLOYS_JOURNAL"
R=(--since 2026-03-02 --until 2026-03-04)
expect "export: both days are included, the ones around are not" "$(cli export --format json "${R[@]}" | jq -r '[.journal[].name] | join(",")')" "first,last"
expect "timeline: the same" "$(cli timeline "${R[@]}" --json | jq -r '[.. | objects | .name? // empty] | unique | join(",")')" "first,last"
d="$(cli digest "${R[@]}" --json)"
expect "digest: the days, the deploys" "$(jq -c '[.days, .deploys, .since, .until]' <<<"$d")" '[3,2,"2026-03-02T00:00:00Z","2026-03-05T00:00:00Z"]'
expect "digest: nothing about now for days in the past" "$(jq -c '[.savings, .onCall, .claude]' <<<"$d")" "[null,null,null]"
expect "--since with a number of days counts back from --until" "$(cli export --format json --since 2d --until 2026-03-05 | jq -r '[.journal[].name] | join(",")')" "last,midnight,after"
expect "--since alone goes up to today" "$(cli export --format json --since 2026-03-04 | jq -r '[.journal[].name] | join(",")')" "last,midnight,after"
expect "a day that does not exist is refused" "$(cli export --since 2026-02-30 >/dev/null 2>&1; echo $?)" 2
expect "the wrong way round is refused" "$(cli timeline --since 2026-03-05 --until 2026-03-01 2>&1 | grep -c 'is after --until')" 1
expect "costs have no --since" "$(cli export --what costs --since 2026-03-01 >/dev/null 2>&1; echo $?)" 2
expect "--by-owner has no --since" "$(cli digest --by-owner --since 2026-03-01 >/dev/null 2>&1; echo $?)" 2
pj="$( { printf '{"at":"%s","platform":"Vercel","name":"web","result":"live","prs":[{"n":%s,"title":"%s"}]}\n' 2026-03-02T00:00:00Z 1 in 2026-03-05T00:00:00Z 2 out; } )"
expect "digest: the highlights end with the last day, too" "$(J="$pj" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; day_range_v 2026-03-02 2026-03-04; digest_highlights "$now" "$days" <<<"$J"' | jq -c '[.[].titles[]]')" '["in"]'
# --cost: this month's spend is not shared out in a report that ended before now.
tc() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; budget_spent() { echo "{\"spentUsd\":10}"; }; json=1; timeline_main --cost "$@"' _ "$@" | jq -c .costShareUsd; }
printf '{"at":"%s","platform":"Vercel","name":"web","result":"live"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DEPLOYS_JOURNAL"
expect "timeline --cost: the share of this month, up to now" "$(tc),$(tc --since 3d)" "10,10"
expect "timeline --cost: no share for days in the past" "$(tc --since 2026-03-02 --until 2026-03-04)" null

# --- doctor: a newer release that the last check found ---
upd() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; deploys_version() { echo 0.18.0; }; selfupdate_how() { echo update-me; }; selfupdate_doctor' ; }
expect "doctor: never checked, no line" "$(upd)" ""
jq -n '{latest:"0.19.0", at:(now - 2 * 86400 - 60 | floor)}' > "$DEPLOYS_CONFIG/latest.json"
expect "doctor: a newer release" "$(upd)" "off  deploys 0.19.0 is out, this is 0.18.0 (checked 2 days ago)   -> update-me"
jq -n '{latest:"0.18.0", at:(now | floor)}' > "$DEPLOYS_CONFIG/latest.json"
expect "doctor: up to date, no line" "$(upd)" ""
echo broken > "$DEPLOYS_CONFIG/latest.json"
expect "doctor: a damaged file is no line" "$(upd)" ""

echo
[ "$fails" = 0 ] && echo "All day range tests passed." || { echo "$fails failed."; exit 1; }
