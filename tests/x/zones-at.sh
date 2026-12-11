#!/bin/bash
# deploys zones --at <HH:MM>: one time in every zone, and whether the window is open then (lib/x-zones.sh, IDEEN-23-cli-b #9).
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_NOW="fri 10:00 2026-12-11"
Z=America/New_York,Asia/Tokyo
t="$(cli zones --at 18:00 --zones "$Z")"
has "the time here" "$t" "2026-12-11 18:00 here (UTC):"
has "New York" "$t" "America/New_York         Fri 2026-12-11 13:00"
has "Tokyo, the next day" "$t" "Asia/Tokyo               Sat 2026-12-12 03:00"
has "no window" "$t" "Deploy window: none set"
echo '{"deny":[{"days":["fri"],"from":"17:00","to":"23:59","reason":"Friday evening"}]}' > "$DEPLOYS_CONFIG/window.json"
has "closed then" "$(cli zones --at 18:00 --zones "$Z")" "Deploy window: CLOSED then (Friday evening)"
has "open then" "$(cli zones --at 09:00 --zones "$Z")" "Deploy window: open then"
has "--date" "$(cli zones --at 18:00 --date 2026-12-14 --zones "$Z")" "Deploy window: open then"
j="$(cli zones --at 18:00 --zones "$Z" --json)"
expect "--json: zones" "$(jq -c .zones <<<"$j")" '{"America/New_York":"Fri 2026-12-11 13:00","Asia/Tokyo":"Sat 2026-12-12 03:00"}'
expect "--json: window" "$(jq -c .window <<<"$j")" '{"configured":true,"closed":true,"reason":"Friday evening"}'
expect "--json: at" "$(jq -r .at <<<"$j")" "1797012000"
cli zones --at 25:00 >/dev/null 2>&1; expect "a bad time: exit 2" "$?" "2"
cli zones --at 18:00 --date 2026-02-30 >/dev/null 2>&1; expect "no such day: exit 2" "$?" "2"
cli zones --date 2026-12-14 >/dev/null 2>&1; expect "--date alone: exit 2" "$?" "2"
expect "without --at the table is unchanged" "$(cli zones --zones "$Z" --json | jq -r 'has("closed")')" "true"
exit "$fails"
