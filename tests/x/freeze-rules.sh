#!/bin/bash
# deploys freeze (lib/freeze.sh): the days a rule can name, and what `freeze add` takes and refuses.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="wed 10:00 2026-12-09"
win="$DEPLOYS_CONFIG/window.json"

days() { ( . lib/freeze.sh; freeze_days "$1" 2>/dev/null ) || echo no; }
while read -r spec want; do
  expect "days: $spec" "$(days "$spec")" "$want"
done <<'DAYS'
fri-mon ["mon","fri","sat","sun"]
sun-sun ["sun"]
FRI ["fri"]
Saturday,sun ["sat","sun"]
weekend ["sat","sun"]
mon, ["mon"]
mon- no
-mon no
weekend,fri no
, no
DAYS

cli freeze add fri 24:00 >/dev/null 2>"$tmp/e"; expect "from 24:00 is refused" "$?" "1"
has "and says why" "$(cat "$tmp/e")" "24:00 is the end of a day"
expect "nothing written" "$([ -f "$win" ] && echo wrote || echo none)" "none"
has "to 24:00 is fine" "$(cli freeze add fri 15:00 24:00 --reason weekend)" "Closed: fri 15:00-24:00 (weekend)"
out="$(cli freeze add friday 15)"; rc=$?
has "the same rule again is named" "$out" "Already closed: fri 15:00-24:00 is rule 1"
expect "and is no error" "$rc" "0"
expect "and not added" "$(jq '.deny | length' "$win")" "1"
cli freeze add sat,sun 0 >/dev/null
cli freeze add sun,sat 0:00 >/dev/null
expect "the order of the days does not matter" "$(jq '.deny | length' "$win")" "2"
cli freeze add fri 16:00 >/dev/null
expect "other times are another rule" "$(jq '.deny | length' "$win")" "3"
long="$(printf 'ü%.0s' $(seq 1 130))"
LC_ALL=C cli freeze add mon 9 10 --reason "$long" >/dev/null
expect "a long reason is cut between characters" "$(jq -r '.deny[-1].reason | [length, (explode | unique)] | tostring' "$win")" "[120,[252]]"
cli freeze remove 9 >/dev/null 2>&1; expect "no such rule: exit 1" "$?" "1"
expect "the lock is given back after a failure" "$([ -e "$win.lock" ] && echo locked || echo free)" "free"

# one date, and removing by what a rule says
rm -f "$win"
has "a date closes the whole day" "$(cli freeze add 2026-12-24 --reason holiday)" "Closed: 2026-12-24 00:00-24:00 (holiday)"
expect "stored as dates" "$(jq -c '.deny[0] | [.dates, has("days")]' "$win")" '[["2026-12-24"],false]'
has "the same date again" "$(cli freeze add 2026-12-24 --all-day)" "is rule 1"
cli freeze add 2026-02-30 >/dev/null 2>&1; expect "no such date: exit 1" "$?" "1"
cli freeze add fri >/dev/null 2>&1; expect "weekdays still need a time (a usage error)" "$?" "2"
cli freeze add 2026-12-24 10 --all-day >/dev/null 2>&1; expect "--all-day with a time is refused" "$?" "1"
cli window test "2026-12-24 09:00" >/dev/null; expect "closed on the date" "$?" "1"
cli freeze add fri 9 10 >/dev/null; cli freeze add fri 15 >/dev/null
cli freeze remove --match fri >/dev/null 2>"$tmp/e"; expect "two rules match: exit 1" "$?" "1"
has "and says which" "$(cat "$tmp/e")" "numbers 2, 3"
cli freeze remove --match "fri 15:00" >/dev/null; cli freeze remove --match 2026-12-24 >/dev/null
expect "the matching ones are gone" "$(jq -c '.deny | map(.from)' "$win")" '["09:00"]'
cli freeze remove --match sun >/dev/null 2>&1; expect "nothing matches: exit 1" "$?" "1"
# wed 2026-12-09 is today
has "today 16:00" "$(cli window test "today 16:00")" "wed 2026-12-09 16:00"
has "tomorrow" "$(cli window test "tomorrow 16:00")" "thu 2026-12-10 16:00"
has "next wed leaves today out" "$(cli window test "next wed 16:00")" "wed 2026-12-16 16:00"
# a rule for one project does not close the others: the same time for all is a new rule, and the lists say whose it is
echo '{"deny":[{"days":["fri"],"from":"15:00","projects":["shop-web"]}]}' > "$win"
has "a project rule is not the rule for all" "$(cli freeze add fri 15:00)" "Closed: fri 15:00-24:00"
expect "so there are two" "$(jq -c '[.deny[] | .projects]' "$win")" '[["shop-web"],null]'
has "the list names the project" "$(cli freeze)" "1. fri 15:00-24:00  only shop-web"
expect "the JSON names it" "$(cli freeze --json | jq -c '[.rules[] | .projects]')" '[["shop-web"],null]'
has "the calendar names it" "$(cli freeze ics | tr -d '\r')" "SUMMARY:Deploys closed (shop-web)"
exit "$fails"
