#!/bin/bash
# deploys calendar (lib/x-calendar.sh): the closed times of window.json as .ics.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000   # Monday 2026-09-21 14:13 UTC
w='{"deny":[{"days":["fri"],"from":"15:00"},{"from":"22:00","to":"06:00","reason":"night, nobody; \"awake\""},{"dates":["2026-12-24"]}],"tz":"Europe/Berlin"}'
ics="$(calendar_from "$now" 14 Europe/Berlin "[]" "$(calendar_offsets "$now" 15 Europe/Berlin)" <<<"$w")"
expect "ics: starts and ends the calendar" "$(printf '%s' "$ics" | tr -d '\r' | sed -n '1p;$p' | paste -sd, -)" "BEGIN:VCALENDAR,END:VCALENDAR"
expect "ics: CRLF line ends" "$(printf '%s' "$ics" | head -n 1 | od -An -c | grep -c '\\r')" "1"
n="$(printf '%s' "$ics" | tr -d '\r' | grep -c '^BEGIN:VEVENT')"
expect "ics: two Fridays, fourteen nights and the one that began the evening before" "$n" "17"
expect "ics: no TZID without a VTIMEZONE" "$(printf '%s' "$ics" | grep -c 'TZID')" "0"
has "ics: Friday 15:00 in Berlin (summer time) is 13:00 UTC" "$ics" "DTSTART:20260925T130000Z"
has "ics: the night rule runs over midnight, in UTC" "$(printf '%s' "$ics" | tr -d '\r' | grep -A1 -m1 'T200000Z$' | tail -n 1)" "DTEND:20260922T040000Z"
expect "ics: offsets per day follow the change to winter time" "$(calendar_offsets 1792800000 5 Europe/Berlin | jq -c '[.[]] | unique')" "[60,120]"
expect "ics: an unknown zone gives no offsets, floating times" "$(calendar_from "$now" 3 Nowhere/Zone "[]" '{}' <<<"$w" | tr -d '\r' | grep -c '^DTSTART:2026[0-9]*T[0-9]*$')" "4"
has "ics: reason is escaped" "$ics" 'night\, nobody\; "awake"'
expect "ics: a date rule outside the range makes no event" "$(printf '%s' "$ics" | grep -c '1224')" "0"
long="$(calendar_from "$now" 120 "" <<<"$w" | tr -d '\r' | grep -c '^DTSTART:20261224T000000$')"
expect "ics: a date rule inside the range, floating time" "$long" "1"
expect "ics: no window, no events" "$(calendar_from "$now" 5 "" </dev/null | tr -d '\r' | grep -c VEVENT)" "0"
expect "ics: the Friday event starts 15:00 and ends 24:00 (next day 00:00)" "$(calendar_from "$now" 14 "" <<<'{"deny":[{"days":["fri"],"from":"15:00"}]}' | tr -d '\r' | grep -E '^DT(START|END)' | head -2 | paste -sd, -)" "DTSTART:20260925T150000,DTEND:20260926T000000"
cli calendar --days 0 >/dev/null 2>&1; expect "cli: --days 0 refused" "$?" "2"
printf '%s' "$w" > "$DEPLOYS_CONFIG/window.json"
has "cli: writes a file" "$(cli calendar --days 7 --out "$tmp/c.ics")" "Wrote $tmp/c.ics"
has "cli: the file is a calendar" "$(head -c 15 "$tmp/c.ics")" "BEGIN:VCALENDAR"
expect "cli: with a zone every time is UTC, the night that began yesterday too" "$(cli calendar --days 3 --freezes-only | tr -d '\r' | grep '^DT' | grep -vc 'Z$')" "0"
# the planned runs of deploys agenda are events too (a deploy-at plan in an hour), unless --freezes-only
r='[{"at":1790000000,"kind":"daily","what":"deploy-changed --yes","deploys":true,"skipped":false,"windowClosed":"Friday"},{"at":1790086400,"kind":"daily","skipped":true}]'
ics="$(calendar_from "$now" 5 "" "$r" </dev/null | tr -d '\r')"
expect "ics: a run, a skipped day left out" "$(grep -c '^SUMMARY:Deploy Center: daily' <<<"$ics")" "1"
has "ics: the run in UTC, 15 minutes" "$(grep -E '^DT(START|END):2026' <<<"$ics" | paste -sd, -)" "DTSTART:20260921T141320Z,DTEND:20260921T142820Z"
has "ics: a run the window would refuse says so" "$ics" "the deploy window would refuse it: Friday"
printf '[{"platform":"vercel","name":"shop","at":%s,"sha":"abc1234def","grace":1800}]' "$(( $(date +%s) + 3600 ))" > "$DEPLOYS_CONFIG/deploy-at.json"
has "cli: the deploy-at plan is in the calendar" "$(cli calendar --days 3 | tr -d '\r')" "SUMMARY:Deploy Center: deploy-at"
case "$(cli calendar --days 3 --freezes-only)" in *"Deploy Center:"*) fail "cli: --freezes-only leaves the runs out" "shown" ;; *) ok "cli: --freezes-only leaves the runs out" ;; esac
has "cli: --out says the runs are in it" "$(cli calendar --days 3 --out "$tmp/r.ics")" "and the planned runs"
rm -f "$DEPLOYS_CONFIG/deploy-at.json"
printf 'not json' > "$DEPLOYS_CONFIG/window.json"; cli calendar >/dev/null 2>&1; expect "cli: a broken window.json is named" "$?" "1"
exit "$fails"
