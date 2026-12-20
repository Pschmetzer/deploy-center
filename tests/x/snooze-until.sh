#!/bin/bash
# deploys snooze <p> --until <YYYY-MM-DD[THH:MM]>: a fixed end instead of a length (lib/x-snooze.sh, IDEEN-23-cli-b #7).
. "$(dirname "$0")/lib.sh"
unset DEPLOYS_NOW
day() { date -v+"$1"d +%Y-%m-%d 2>/dev/null || date -d "+$1 day" +%Y-%m-%d; }
d="$(day 3)"
out="$(cli snooze shop --until "${d}T07:30" 2>&1)"; rc=$?
expect "exit 0" "$rc" "0"
has "until that time" "$out" "until $d 07:30"
e="$(date -j -f '%Y-%m-%d %H:%M:%S' "$d 07:30:00" +%s 2>/dev/null || date -d "$d 07:30:00" +%s)"
expect "stored as that epoch" "$(jq -r .shop "$DEPLOYS_CONFIG/snoozed.json")" "$e"
has "a day alone is 00:00" "$(cli snooze api --until "$d" 2>&1)" "until $d 00:00"
has "listed" "$(cli snooze --list)" "shop"
cli snooze web --until 2020-01-01 >/dev/null 2>&1; expect "in the past: exit 2" "$?" "2"
cli snooze web --until "$(day 40)" >/dev/null 2>&1; expect "over 30 days: exit 2" "$?" "2"
cli snooze web --until 2027-02-30 >/dev/null 2>&1; expect "no such day: exit 2" "$?" "2"
cli snooze web --until "${d}T25:00" >/dev/null 2>&1; expect "no such hour: exit 2" "$?" "2"
cli snooze web 2d --until "$d" >/dev/null 2>&1; expect "both: exit 2" "$?" "2"
cli snooze web --until >/dev/null 2>&1; expect "no time: exit 2" "$?" "2"
expect "web was never snoozed" "$(jq -r '.web // "none"' "$DEPLOYS_CONFIG/snoozed.json")" "none"
has "a past time says so" "$(cli snooze web --until 2020-01-01 2>&1)" "is in the past"
exit "$fails"
