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
exit "$fails"
