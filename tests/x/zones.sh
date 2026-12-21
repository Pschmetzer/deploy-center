#!/bin/bash
# deploys zones (lib/x-zones.sh): the closed times of window.json in several time zones side by side.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_NOW="fri 10:00 2026-12-11"
has "no window: said so" "$(cli zones)" "No deploy window set"
expect "no window: json" "$(cli zones --json | jq -c '[.configured, .closed]')" '[false,[]]'
echo '{"tz":"Europe/Berlin","deny":[{"days":["fri"],"from":"15:00"},{"from":"22:00","to":"06:00","reason":"night"},{"dates":["2026-12-24"]}]}' > "$DEPLOYS_CONFIG/window.json"
out="$(cli zones --zones Europe/Berlin,America/New_York,Asia/Tokyo --days 1)"
has "read in the window's zone" "$out" "read in Europe/Berlin"
has "Berlin: Friday from 15:00 to midnight" "$out" "Fri 12-11 15:00 - 24:00"
has "New York: 09:00 to 18:00" "$out" "Fri 12-11 09:00 - 18:00"
has "Tokyo: into Saturday" "$out" "Fri 12-11 23:00 - Sat 08:00"
has "over midnight in Berlin" "$out" "Fri 12-11 22:00 - Sat 06:00"
has "the reason" "$out" "night"
j="$(cli zones --zones Europe/Berlin,America/New_York --days 1 --json)"
expect "json: day one, and the night that began the evening before" "$(jq '.closed | length' <<<"$j")" "3"
expect "json: that night, Thursday 22:00 to Friday 06:00 in Berlin" "$(jq -c '.closed[0] | [.start, .end]' <<<"$j")" '[1796936400,1796965200]'
expect "json: New York of the first" "$(jq -c '.closed[1].local["America/New_York"]' <<<"$j")" '{"from":"2026-12-11T09:00","to":"2026-12-11T18:00"}'
expect "json: the epochs" "$(jq -c '.closed[1] | [.start, .end]' <<<"$j")" '[1796997600,1797030000]'
expect "a date rule only on its day" "$(cli zones --zones UTC --days 14 --json | jq '[.closed[] | select(.reason | test("2026-12-24"))] | length')" "1"
# zones.json names the team's zones
echo '{"zones":["Asia/Kolkata","UTC"]}' > "$DEPLOYS_CONFIG/zones.json"
has "zones.json is read" "$(cli zones --days 1)" "Asia/Kolkata"
has "a half-hour zone" "$(cli zones --days 1)" "Fri 12-11 19:30 - Sat 04:30"
# summer time: a window in Berlin reads one hour closer to UTC in July
export DEPLOYS_NOW="fri 10:00 2027-07-02"
expect "summer time is kept" "$(cli zones --zones UTC --days 1 --json | jq -r '.closed[1].local.UTC.from')" "2027-07-02T13:00"
cli zones --zones ../etc/passwd >/dev/null 2>&1; expect "a path is no zone: exit 2" "$?" "2"
cli zones --zones Mars/Olympus >/dev/null 2>&1; expect "an unknown zone: exit 2" "$?" "2"
cli zones --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" "2"
cli zones --zones a,b,c,d,e,f,g >/dev/null 2>&1; expect "more than 6 zones: exit 2" "$?" "2"
echo '[]' > "$DEPLOYS_CONFIG/window.json"; o="$(cli zones 2>&1)"; rc=$?
expect "a window.json that is a list: a clear error, exit 1" "$rc" "1"; has "a window.json that is a list: named" "$o" "could not be read"
has "listed in more" "$(cli more)" "zones"
exit "$fails"
