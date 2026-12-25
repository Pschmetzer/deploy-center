#!/bin/bash
# deploys oncall at <date>: who is on call on a given day, a swap counted (lib/x-oncall.sh, IDEEN-23-cli-b #3).
. "$(dirname "$0")/lib.sh"
# A fixed day: a swap for a day that is over is refused.
export DEPLOYS_NOW="tue 10:00 2026-12-01"
has "nobody" "$(cli oncall at 2026-12-24 2>&1)" "Nobody is on call on 2026-12-24."
cli oncall set Alex --from 2026-12-01 >/dev/null 2>&1
cli oncall set Kim --from 2026-12-20 >/dev/null 2>&1
cli oncall swap 2026-12-24 Sam >/dev/null 2>&1
has "before the change" "$(cli oncall at 2026-12-19)" "On call on 2026-12-19: Alex (since 2026-12-01)"
has "after the change" "$(cli oncall at 2026-12-21)" "On call on 2026-12-21: Kim (since 2026-12-20)"
has "a swap" "$(cli oncall at 2026-12-24)" "On call on 2026-12-24: Sam (that day only, instead of Kim)"
has "before the first entry" "$(cli oncall at 2026-11-30)" "Nobody is on call on 2026-11-30."
expect "--json" "$(cli --json oncall at 2026-12-24 | jq -c '[.date, .name, .swap, .instead]')" '["2026-12-24","Sam",true,"Kim"]'
cli oncall at 2026-02-30 >/dev/null 2>&1; expect "a day that does not exist: exit 2" "$?" "2"
cli oncall at >/dev/null 2>&1; expect "no date: exit 2" "$?" "2"
cli oncall at 2026-12-24 extra >/dev/null 2>&1; expect "an extra word: exit 2" "$?" "2"
expect "now still says today" "$(cli --json oncall now | jq -r 'has("today")')" "true"
exit "$fails"
