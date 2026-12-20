#!/bin/bash
# deploys besttime (lib/x-besttime.sh): made-up journal and deploy window, fixed clock through the functions.
export TZ=UTC   # the text names the local time too; keep it the same on every machine
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000   # a Monday, 14:13 UTC
day=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4"; }
mon10=$(( (now / day) * day + 10*3600 - 7*day ))   # last Monday 10:00 UTC
j="$( for i in 1 2 3 4 5; do ln $((mon10 - (i-1)*7*day)) vercel web live; done
      for i in 1 2 3 4 5; do ln $((mon10 + 2*day + 3600 - (i-1)*7*day)) vercel web live; done
      for i in 1 2 3 4 5 6; do ln $((mon10 + 4*day - (i-1)*7*day)) vercel web live; done
      ln $((mon10 + 4*day + 60)) vercel web failed; ln $((mon10 + 4*day + 120)) vercel web failed )"
b="$(besttime_from "$now" 90 5 <<<"$j")"
expect "Monday 10:00 and Wednesday 11:00 never failed" "$(jq -c '[.best[].label]' <<<"$b")" '["Mon 10:00","Wed 11:00"]'
expect "Friday 10:00 failed most" "$(jq -c '.worst[0] | [.label,.failures,.deploys]' <<<"$b")" '["Fri 10:00",2,7]'
expect "Monday 10:00 is past at 14:13, so the next good slot is Wednesday 11:00" "$(jq -c '[.next.label, .next.at, .closedSkipped, .window]' <<<"$b")" '["Wed 11:00","2026-09-23T11:00:00Z",0,false]'
txt="$(besttime_print <<<"$b")"
has "text: best" "$txt" "Mon 10:00  5 deploys, none failed"
has "text: no window" "$txt" "No deploy window is set"
expect "--min 99 leaves no slot" "$(besttime_from "$now" 90 99 <<<"$j" | jq -c '[.best,.worst,.next]')" "[[],[],null]"
# the deploy window closes Wednesday: the next good slot is next Monday
w='{"deny":[{"days":["wed"],"reason":"release day"}]}'
b="$(besttime_from "$now" 90 5 "$w" "mon 14:13 2026-09-21" <<<"$j")"
expect "a closed Wednesday is skipped" "$(jq -c '[.next.label, .next.at, .closedSkipped, .window]' <<<"$b")" '["Mon 10:00","2026-09-28T10:00:00Z",1,true]'
has "text: the skipped slot is named" "$(besttime_print <<<"$b")" "1 earlier one(s) closed by the deploy window"
# the window in its own clock, two hours ahead of UTC: Wed 13:00-14:00 there is Wed 11:00 UTC
w='{"deny":[{"days":["wed"],"from":"13:00","to":"14:00"}]}'
expect "the window is read in its own clock" "$(besttime_from "$now" 90 5 "$w" "mon 16:13 2026-09-21" <<<"$j" | jq -r '.next.label')" "Mon 10:00"
expect "the same hours in UTC leave Wednesday open" "$(besttime_from "$now" 90 5 "$w" "mon 14:13 2026-09-21" <<<"$j" | jq -r '.next.label')" "Wed 11:00"
w='{"deny":[{}]}'
b="$(besttime_from "$now" 90 5 "$w" "mon 14:13 2026-09-21" <<<"$j")"
expect "a window closed all the time leaves no slot" "$(jq -c '[.next, .closedSkipped > 0]' <<<"$b")" "[null,true]"
has "text: all closed" "$(besttime_print <<<"$b")" "the deploy window closes them all"
# the command
has "cli: --next on an empty journal" "$(cli besttime --next)" "no good slot yet"
cli besttime --min 0 >/dev/null 2>&1; expect "cli: --min 0 refused" "$?" "2"
cli besttime --days 99999999999999999999 >/dev/null 2>&1; expect "cli: a huge --days refused" "$?" "2"
cli besttime --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
echo "$j" > "$DEPLOYS_JOURNAL"
expect "cli: --json from the journal" "$(cli besttime --days 3650 --json | jq -c '[(.best | length), .window]')" "[2,false]"
printf '%s' '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "cli: the window file is read" "$(cli besttime --days 3650 --json | jq -c .window)" "true"
printf 'not json' > "$DEPLOYS_CONFIG/window.json"
has "cli: a broken window file is named" "$(cli besttime --days 3650 2>&1)" "could not be read"
has "more lists it" "$(cli more)" "besttime"
exit "$fails"
