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
ics="$(calendar_from "$now" 5 "" "$r" </dev/null | tr -d '\r' | awk 'NR>1 && !/^ / {print l; l=$0; next} NR==1 {l=$0; next} {l=l substr($0,2)} END {print l}')"
expect "ics: a run, a skipped day left out" "$(grep -c '^SUMMARY:Deploy Center: daily' <<<"$ics")" "1"
has "ics: the run in UTC, 15 minutes" "$(grep -E '^DT(START|END):2026' <<<"$ics" | paste -sd, -)" "DTSTART:20260921T141320Z,DTEND:20260921T142820Z"
has "ics: a run the window would refuse says so" "$ics" "the deploy window would refuse it: Friday"
printf '[{"platform":"vercel","name":"shop","at":%s,"sha":"abc1234def","grace":1800}]' "$(( $(date +%s) + 3600 ))" > "$DEPLOYS_CONFIG/deploy-at.json"
has "cli: the deploy-at plan is in the calendar" "$(cli calendar --days 3 | tr -d '\r')" "SUMMARY:Deploy Center: deploy-at"
case "$(cli calendar --days 3 --freezes-only)" in *"Deploy Center:"*) fail "cli: --freezes-only leaves the runs out" "shown" ;; *) ok "cli: --freezes-only leaves the runs out" ;; esac
has "cli: --out says the runs are in it" "$(cli calendar --days 3 --out "$tmp/r.ics")" "and the planned runs"
rm -f "$DEPLOYS_CONFIG/deploy-at.json"
printf 'not json' > "$DEPLOYS_CONFIG/window.json"; cli calendar >/dev/null 2>&1; expect "cli: a broken window.json is named" "$?" "1"
# summer time ends on 2026-10-25 at 03:00 in Berlin: 00:00 is still +2, 04:00 is +1
off="$(calendar_offsets 1792800000 5 Europe/Berlin)"
dst="$(calendar_from 1792800000 5 Europe/Berlin "[]" "$off" "$(calendar_switches Europe/Berlin "$off")" <<<'{"deny":[{"dates":["2026-10-25"],"from":"00:00","to":"04:00"}]}' | tr -d '\r' | grep -E '^DT(START|END)' | paste -sd, -)"
expect "ics: the night of the change" "$dst" "DTSTART:20261024T220000Z,DTEND:20261025T030000Z"
long="$(calendar_from "$now" 14 "" <<<'{"deny":[{"days":["fri"],"reason":"ää ääää ääää ääää ääää ääää ääää ääää ääää ääää ääää ääää ääää"}]}' | tr -d '\r')"
expect "ics: no line over 75 bytes" "$(LC_ALL=C awk 'length($0) > 75' <<<"$long" | wc -l | tr -d ' ')" "0"
uid() { calendar_from "$now" 5 "" <<<"$1" | grep '^UID' | head -1; }
a='{"days":["fri"],"from":"15:00"}'; b='{"days":["mon"]}'
ab="{\"deny\":[$a,$b]}"; ba="{\"deny\":[$b,$a]}"; one="{\"deny\":[$a]}"
u1="$(uid "$one" | tr -d '\r')"; u2="$(calendar_from "$now" 5 "" <<<"$ba" | tr -d '\r' | grep -Fx "$u1")"
expect "ics: the uid does not depend on the place of the rule" "$u1" "$u2"
printf '%s' "$w" > "$DEPLOYS_CONFIG/window.json"
o="$(cli calendar --days 60 --out "$tmp/l.ics" 2>&1)"
has "cli: more than 31 days says so" "$o" "of the next 60 days"

# --month: freezes of deploy-center.json, window.json, shared windows and deploy-at plans, one month on the terminal
export DEPLOYS_NO_GITHUB=1 DEPLOYS_NOW="thu 10:00 2027-05-06" TZ=UTC
mkdir -p "$DEPLOYS_CONFIG/team-cache"; chmod 700 "$DEPLOYS_CONFIG/team-cache"
echo 'acme/shop' > "$DEPLOYS_CONFIG/team-repos"
jq -nc '{repo:"acme/shop", path:"deploy-center.json", fetchedAt:4000000000, config:{freeze:{from:"2027-05-13", to:"2027-05-14", reason:"launch"},
  window:{days:["mon","tue","wed","thu"]}, projects:{"shop-web":{}, "shop-api":{window:{days:["mon","tue","wed","thu","fri","sat","sun"]}}}}}' > "$DEPLOYS_CONFIG/team-cache/acme_shop.json"
echo '{"deny":[{"days":["fri"],"from":"15:00","reason":"weekend"},{"dates":["2027-05-03"],"projects":["shop-api"]}]}' > "$DEPLOYS_CONFIG/window.json"
printf '[{"at":%s,"platform":"vercel","name":"shop-web","sha":null,"grace":1800}]' "$(jq -n '"2027-05-20T14:30:00Z" | fromdateiso8601')" > "$DEPLOYS_CONFIG/deploy-at.json"
m="$(cli calendar --month 2027-05 --json)"
d() { jq -c --arg d "$1" ".days[] | select(.date == \$d) | $2" <<<"$m"; }
expect "month: every day of May" "$(jq '.days | length' <<<"$m")" "31"
expect "month: the freeze, both ends, with its projects" "$(d 2027-05-14 '[.freeze[] | .reason, .projects]')" '["launch",["shop-api","shop-web"]]'
expect "month: no freeze the day after" "$(d 2027-05-15 '.freeze')" "[]"
expect "month: window.json closes Friday afternoon" "$(d 2027-05-07 '.closed[0] | [.from, .to, .reason]')" '["15:00","24:00","weekend"]'
expect "month: no shared window on a Friday for shop-web only" "$(d 2027-05-07 '.noWindow')" '["shop-web"]'
expect "month: the planned deploy" "$(d 2027-05-20 '.planned')" '[{"time":"14:30","what":"deploy vercel:shop-web"}]'
m="$(cli calendar --month 2027-05 --project shop-api --json)"
expect "month --project: its own rule, window and no other's plan" "$(d 2027-05-03 '.closed | length'):$(d 2027-05-07 '.noWindow'):$(d 2027-05-20 '.planned')" '1:[]:[]'
t="$(cli calendar --month 2027-05)"
has "month: the heading and the weekdays" "$t" "Mon     Tue     Wed"
has "month: a marked cell" "$t" "13 F"
has "month: the line of a day" "$t" "2027-05-20 Thu  14:30 deploy vercel:shop-web"
has "month: without YYYY-MM it is this month" "$(cli calendar --month | head -n 1)" "2027-05"
# a daily job with --only and --exclude (deploy-at plans carry neither): both count
job="$(jq -nc '[{at:("2027-05-20T14:30:00Z" | fromdateiso8601), what:"deploy-changed", only:["shop-api","shop-web"], exclude:["shop-api"]}]')"
for p in shop-api:0 shop-web:1; do
  expect "month --project: --only and --exclude both count, ${p%:*}" "$(. ./lib/x-calendar.sh
    calendar_month_json 2027-05 "${p%:*}" '[]' '[]' '[]' "$job" | jq '[.days[].planned[]] | length')" "${p#*:}"
done
# names without case, a rule over midnight, a window that never opens
echo '{"deny":[{"days":["fri"],"from":"22:00","to":"06:00","projects":["SHOP"]}]}' > "$DEPLOYS_CONFIG/window.json"
n="$(cli calendar --month 2027-05 --project shop --json)"
expect "month: the morning after a rule over midnight" "$(jq -c '.days[7].closed | map([.from,.to])' <<<"$n")" '[["00:00","06:00"]]'
expect "month: its evening, the name in another case" "$(jq -c '.days[6].closed | map([.from,.to])' <<<"$n")" '[["22:00","24:00"]]'
rm -f "$DEPLOYS_CONFIG/window.json" "$DEPLOYS_CONFIG/deploy-at.json" "$DEPLOYS_CONFIG/team-repos"; rm -rf "$DEPLOYS_CONFIG/team-cache"
has "month: an empty month says so" "$(cli calendar --month 2027-02)" "Nothing closed or planned in this month."
expect "month: February has 28 days" "$(cli calendar --month 2027-02 --json | jq '.days | length')" "28"
for bad in "--month 2027-13" "--month may" "--month --days 3" "--project shop-web"; do
  cli calendar $bad >/dev/null 2>&1; expect "month: usage error for $bad" "$?" "2"
done
exit "$fails"
