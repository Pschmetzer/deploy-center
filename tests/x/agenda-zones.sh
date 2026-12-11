#!/bin/bash
# deploys agenda --zones: each planned time in other time zones too (lib/x-agenda.sh, IDEEN-23-cli-b #8).
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_NOW="fri 10:00 2026-12-11" DEPLOYS_LAUNCH_DIR="$tmp/agents"
# 2026-12-11 18:00 UTC
echo '[{"platform":"vercel","name":"shop","at":1797012000,"sha":"abc1234def","grace":1800}]' > "$DEPLOYS_CONFIG/deploy-at.json"
echo '{"deny":[{"days":["fri"],"from":"17:00","to":"23:59","reason":"Friday evening"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "without --zones: no zones" "$(cli agenda --days 2 --json | jq -c '.runs[0] | has("zones")')" "false"
t="$(cli agenda --days 2 --zones America/New_York,Asia/Tokyo)"
has "the zones on the line" "$t" "(America/New_York Fri 13:00, Asia/Tokyo Sat 03:00)"
has "the window mark stays" "$t" "CLOSED: Friday evening"
expect "--json: zones" "$(cli agenda --days 2 --zones America/New_York,Asia/Tokyo --json | jq -c '.runs[0].zones')" '{"America/New_York":"Fri 13:00","Asia/Tokyo":"Sat 03:00"}'
expect "--json: the window mark stays" "$(cli agenda --days 2 --zones Asia/Tokyo --json | jq -r '.runs[0].windowClosed')" "Friday evening"
cli agenda --zones >/dev/null 2>&1; expect "--zones without zones.json: exit 2" "$?" "2"
echo '{"zones":["Europe/Berlin"]}' > "$DEPLOYS_CONFIG/zones.json"
has "--zones alone: the ones of zones.json" "$(cli agenda --days 2 --zones)" "(Europe/Berlin Fri 19:00)"
has "--zones before --json" "$(cli agenda --zones --days 2)" "Europe/Berlin"
cli agenda --zones Not/AZone >/dev/null 2>&1; expect "an unknown zone: exit 2" "$?" "2"
cli agenda --zones ../etc/passwd >/dev/null 2>&1; expect "a path: exit 2" "$?" "2"
exit "$fails"
