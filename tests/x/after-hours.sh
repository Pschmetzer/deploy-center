#!/bin/bash
# deploys after-hours (lib/x-after-hours.sh): made-up journal, fixed clock, fixed time zones.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600; day=86400
mon=$(( (now / day) * day ))   # Monday 2026-09-21 00:00 UTC
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3" "$4"; }
j="$(
  ln $((mon - 7*day + 10*h)) vercel web live      # Mon 10:00: inside
  ln $((mon - 7*day + 11*h)) vercel web live      # Mon 11:00: inside
  ln $((mon - 7*day + 17*h)) vercel web live      # Mon 17:00 UTC: inside in UTC, 19:00 in Berlin (summer)
  ln $((mon - 7*day + 21*h)) render api live      # Mon 21:00: outside
  ln $((mon - 7*day + 21*h + 60)) render api failed
  ln $((mon - 7*day + 22*h)) render api failed
  ln $((mon - 2*day + 12*h)) vercel web live      # Sat 12:00: weekend
  ln $((mon - 7*day + 12*h)) vercel web failed    # Mon 12:00: a failure inside
)"
o="$(TZ=UTC after_hours_from "$now" 30 8 18 <<<"$j")"
expect "inside: three deploys and one failure" "$(jq -c '.inside | [.deploys, .failures, .failureRate]' <<<"$o")" "[3,1,25]"
expect "outside: two deploys, one at the weekend, two failures" "$(jq -c '.outside | [.deploys, .weekend, .failures, .failureRate]' <<<"$o")" "[2,1,2,50]"
expect "per project" "$(jq -c '[.projects[] | [.project, .deploys, .weekend]]' <<<"$o")" '[["render/api",1,0],["vercel/web",1,1]]'
o2="$(TZ=Europe/Berlin after_hours_from "$now" 30 8 18 <<<"$j")"
expect "in Berlin 17:00 UTC is after hours" "$(jq -c '[.inside.deploys, .outside.deploys]' <<<"$o2")" "[2,3]"
expect "--hours 08-22 takes the evening in" "$(TZ=UTC after_hours_from "$now" 30 8 22 <<<"$j" | jq -c '[.inside.deploys, .outside.deploys]')" "[4,1]"
txt="$(after_hours_print <<<"$o")"
has "text: inside" "$txt" "inside:  3 deploys, 1 failures (25% failed)"
has "text: outside" "$txt" "outside: 2 deploys (1 at weekends), 2 failures (50% failed)"
has "text: the hint" "$txt" "fail more often here"
has "text: empty" "$(after_hours_from "$now" 30 8 18 </dev/null | after_hours_print)" "(- failed)"
cli after-hours --hours 18-08 >/dev/null 2>&1; expect "cli: --hours backwards refused" "$?" "1"
cli after-hours --hours 8 >/dev/null 2>&1; expect "cli: --hours one number refused" "$?" "1"
cli after-hours --hours 08-25 >/dev/null 2>&1; expect "cli: --hours past 24 refused" "$?" "1"
cli after-hours --tz ../etc >/dev/null 2>&1; expect "cli: --tz with .. refused" "$?" "1"
cli after-hours --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
expect "cli: --hours 09-17 --json" "$(cli after-hours --hours 09-17 --json | jq -c '.hours')" '{"from":9,"to":17}'
echo "$j" > "$DEPLOYS_JOURNAL"
expect "cli: --tz is used" "$(cli after-hours --days 3650 --tz UTC --json | jq -c '[.inside.deploys, .outside.deploys]')" "[3,2]"
has "more lists it" "$(cli more)" "after-hours"
exit "$fails"
