#!/bin/bash
# Days with 23 and 25 hours (docs/IDEEN-72.md #423): snooze_epoch and deployat_parse around the clock changes of
# Europe/Berlin and America/New_York. Fakes only; needs the system time zone data, skips without it.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

if [ "$(TZ=Europe/Berlin date -d '2027-07-01 12:00' '+%z' 2>/dev/null || TZ=Europe/Berlin date -j -f '%Y-%m-%d %H:%M' '2027-07-01 12:00' '+%z' 2>/dev/null)" != "+0200" ]; then
  echo "skip no time zone data"; echo; echo "cli dst tests: all ok (skipped)"; exit 0
fi
# tzrun <tz> <function call>: runs it with the libs loaded
tzrun() { ( export TZ="$1"; . lib/x-snooze.sh; . lib/x-deploy-at.sh; eval "$2" ); }
at() { tzrun "$1" "date -d @$2 '+%Y-%m-%d %H:%M' 2>/dev/null || date -r $2 '+%Y-%m-%d %H:%M'"; }

B=Europe/Berlin
# Autumn change 2027-10-31 (25 hours): 00:00 to 24:00 is 90000 s long.
a="$(tzrun $B 'snooze_epoch 2027-10-31')"; b="$(tzrun $B 'snooze_epoch 2027-11-01')"
expect "autumn: the day is 25 hours" "$((b - a))" 90000
expect "autumn: 02:30 reads back as 02:30" "$(at $B "$(tzrun $B 'snooze_epoch 2027-10-31T02:30')")" "2027-10-31 02:30"
# Spring change 2027-03-28 (23 hours).
a="$(tzrun $B 'snooze_epoch 2027-03-28')"; b="$(tzrun $B 'snooze_epoch 2027-03-29')"
expect "spring: the day is 23 hours" "$((b - a))" 82800
# The hour that does not exist is no time (GNU date) or reads back the same (BSD date): never a wrong day.
x="$(tzrun $B 'snooze_epoch 2027-03-28T02:30' || echo none)"
case "$x" in none) ok "spring: 02:30 does not exist" ;; *) expect "spring: a rolled 02:30 stays on the day" "$(at $B "$x" | cut -c1-10)" 2027-03-28 ;; esac

# deployat_parse "18:00": today before 18:00, tomorrow after it, also on the long and the short day.
n="$(tzrun $B 'snooze_epoch 2027-10-31T00:30')"
expect "autumn: 18:00 at 00:30 is today" "$(at $B "$(tzrun $B "deployat_parse 18:00 $n")")" "2027-10-31 18:00"
n="$(tzrun $B 'snooze_epoch 2027-10-31T19:00')"
expect "autumn: 18:00 at 19:00 is tomorrow" "$(at $B "$(tzrun $B "deployat_parse 18:00 $n")")" "2027-11-01 18:00"
n="$(tzrun $B 'snooze_epoch 2027-03-28T19:00')"
expect "spring: 18:00 at 19:00 is tomorrow" "$(at $B "$(tzrun $B "deployat_parse 18:00 $n")")" "2027-03-29 18:00"
n="$(tzrun $B 'snooze_epoch 2027-03-27T19:00')"
expect "spring: 18:00 the evening before is the change day" "$(at $B "$(tzrun $B "deployat_parse 18:00 $n")")" "2027-03-28 18:00"

N=America/New_York
n="$(tzrun $N 'snooze_epoch 2027-11-07T23:30')"
expect "new york autumn: 18:00 at 23:30 is the next day" "$(at $N "$(tzrun $N "deployat_parse 18:00 $n")")" "2027-11-08 18:00"
n="$(tzrun $N 'snooze_epoch 2027-03-14T19:00')"
expect "new york spring: 18:00 at 19:00 is the next day" "$(at $N "$(tzrun $N "deployat_parse 18:00 $n")")" "2027-03-15 18:00"

echo; [ "$fails" = 0 ] && echo "cli dst tests: all ok" || { echo "cli dst tests: $fails failed"; exit 1; }
