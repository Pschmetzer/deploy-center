#!/bin/bash
# deploys window test (lib/freeze.sh): would the deploy window be open at a given time, and which rule closes it.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="wed 10:00 2026-12-09"
has "no window: open" "$(cli window test "fri 16:00")" "no deploy window set"
echo '{"deny":[{"days":["fri"],"from":"15:00"},{"dates":["2026-12-24"],"reason":"Christmas Eve"},{"from":"22:00","to":"06:00","reason":"night"}]}' > "$DEPLOYS_CONFIG/window.json"
out="$(cli window test "fri 16:00")"; rc=$?
has "the next Friday" "$out" "Closed at fri 2026-12-11 16:00"
has "the rule" "$out" "fri 15:00–24:00"
expect "closed: exit 1" "$rc" "1"
out="$(cli window test "Friday 14:00")"; rc=$?
has "a full day name, before the rule" "$out" "Open at fri 2026-12-11 14:00"
expect "open: exit 0" "$rc" "0"
has "a date" "$(cli window test "2026-12-24 11:00")" "Christmas Eve"
has "today" "$(cli window test "23:30")" "Closed at wed 2026-12-09 23:30: night"
has "after midnight, the night of the day before" "$(cli window test "thu 05:00")" "night"
has "today counts as the next Wednesday" "$(cli window test "wed 12:00")" "2026-12-09"
expect "--json" "$(cli window test "fri 16:00" --json | jq -c '[.denied, .at, .reason]')" '[true,"2026-12-11 16:00","fri 15:00–24:00"]'
cli window test "fri 16:00" --json >/dev/null; expect "--json exits 0 when closed" "$?" "0"
# the window's own zone: the time is read there
jq '. + {tz:"Asia/Tokyo"}' "$DEPLOYS_CONFIG/window.json" > "$tmp/w" && mv "$tmp/w" "$DEPLOYS_CONFIG/window.json"
has "the zone is named" "$(cli window test "fri 16:00")" "(Asia/Tokyo)"
cli window test "fri 25:00" >/dev/null 2>&1; expect "no time: exit 2" "$?" "2"
cli window test "fry 16:00" >/dev/null 2>&1; expect "no day: exit 2" "$?" "2"
cli window test "2026-13-40 10:00" >/dev/null 2>&1; expect "no date: exit 2" "$?" "2"
cli window test >/dev/null 2>&1; expect "no time at all: exit 2" "$?" "2"
has "plain window still answers for now" "$(cli window)" "Open"
exit "$fails"
