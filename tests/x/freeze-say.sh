#!/bin/bash
# deploys freeze-say (lib/x-freeze-say.sh): everyday words to a freeze rule; writes only with --yes.
. "$(dirname "$0")/lib.sh"
set +e
fs() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; fsay_parse "$1"' _ "$1"; }
expect "friday after 15:00" "$(fs "no deploys friday after 15:00")" "fri 15:00 "
expect "German" "$(fs "Freitag nach 15 Uhr nichts")" "fri 15:00 "
expect "a range of hours" "$(fs "samstag ab 9:30 bis 18 Uhr")" "sat 09:30 18:00"
expect "weekend" "$(fs "Wochenende")" "sat,sun 00:00 "
expect "weekdays before 8" "$(fs "weekdays before 8")" "mon,tue,wed,thu,fri 00:00 08:00"
expect "a German date" "$(fs "am 24.12.2026 nichts")" "2026-12-24 00:00 "
expect "an ISO date" "$(fs "2026-12-31")" "2026-12-31 00:00 "
expect "daily" "$(fs "daily after 22")" "daily 22:00 "
expect "a range of days, German" "$(fs "Freitag bis Montag")" "fri,sat,sun,mon 00:00 "
expect "a range of days, English" "$(fs "monday until friday")" "mon,tue,wed,thu,fri 00:00 "
expect "from a day until a day, after a time" "$(fs "from monday until wednesday after 18")" "mon,tue,wed 18:00 "
expect "von ... bis" "$(fs "von Freitag bis Montag")" "fri,sat,sun,mon 00:00 "
expect "from a day and a time until a time" "$(fs "von Freitag 15 bis 18 Uhr")" "fri 15:00 18:00"
expect "time first, then days" "$(fs "nach 15 Uhr Freitag und Samstag")" "fri,sat 15:00 "
for c in "bis 31.12.2026 keine deploys" "ab 24.12.2026 nichts" "24.12.2026 bis 31.12.2026" "bis Montag" "ab Freitag nichts" \
  "Freitag nach 15 Uhr und am Wochenende" "Wochenende und Freitag ab 15 Uhr" "Freitag 18 Uhr bis Montag" "Freitag bis Montag 8 Uhr"; do
  fs "$c" >/dev/null 2>&1; expect "refused, it would close less than it says: $c" "$?" "1"
done
export DEPLOYS_NOW=1798200000   # 2026-12-25
expect "German date without a year: the next one" "$(fs "am 24.12. nichts")" "2027-12-24 00:00 "
expect "today counts" "$(fs "am 25.12.")" "2026-12-25 00:00 "
expect "one-digit day and month" "$(fs "3.1.2027")" "2027-01-03 00:00 "
expect "24.12 is a date, no clock shows it" "$(fs "am 24.12")" "2027-12-24 00:00 "
expect "29 February: the next leap year" "$(fs "29.2.")" "2028-02-29 00:00 "
expect "a date and a time" "$(fs "am 31.12. nach 18 Uhr")" "2026-12-31 18:00 "
expect "24:00 ends a day" "$(fs "friday before 24:00")" "fri 00:00 24:00"
for c in "friday after 24:30" "friday after 24.30" "am 31.2." "am 1.13.2027" "friday after 25"; do
  fs "$c" >/dev/null 2>&1; expect "refused: $c" "$?" "1"
done
unset DEPLOYS_NOW
fs "friday after banana" >/dev/null 2>&1; expect "an unknown word is refused" "$?" "1"
fs "after 15:00" >/dev/null 2>&1; expect "no day is refused" "$?" "1"
fs "friday 2026-12-24" >/dev/null 2>&1; expect "days and dates together are refused" "$?" "1"
o="$(cli freeze-say "Freitag nach 15 Uhr nichts")"
has "preview" "$o" 'Read as: deploys freeze add fri 15:00 --reason "Freitag nach 15 Uhr nichts"'
expect "no window.json without --yes" "$(ls "$DEPLOYS_CONFIG" | grep -c window.json)" "0"
cli freeze-say "friday after 15:00" --yes >/dev/null
expect "--yes writes the rule" "$(jq -c '.deny[0] | [.days, .from]' "$DEPLOYS_CONFIG/window.json")" '[["fri"],"15:00"]'
cli freeze-say "banana" >/dev/null 2>&1; expect "unreadable: exit 2" "$?" "2"
cli freeze-say >/dev/null 2>&1; expect "no sentence: exit 2" "$?" "2"
exit "$fails"
