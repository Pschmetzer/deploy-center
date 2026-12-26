#!/bin/bash
# deploys limit-plan (lib/x-limit-plan.sh): the forecast and the model suggestion per Claude account.
. "$(dirname "$0")/lib.sh"
set +e
export CP_NOW=1790000000
# source the pure parts
. lib/x-limit-plan.sh
day=86400
acc() { # acc <name> <week> <days to reset> [loggedIn]
  jq -cn --arg n "$1" --argjson w "$2" --argjson r "$((CP_NOW + $3 * day))" --argjson li "${4:-true}" \
    '{name: $n, email: "\($n)@example.com", active: ($n == "default"), loggedIn: $li, usage: (if $w == null then null else {week: $w, resetsAt: $r, at: 1790000000} end)}'
}
list="$( { acc default 0.6 4; acc low 0.2 3; acc full 1 2; acc late 0.1 0; acc new null 3; acc out 0.1 3 false; acc fast 0.3 6; } | jq -sc .)"
list="$(jq -c --argjson r "$((CP_NOW + 3600))" 'map(if .name == "late" then .usage.resetsAt = $r else . end)' <<<"$list")"
j="$(limitplan_from "$CP_NOW" "$list")"
of() { jq -r --arg n "$1" --arg k "$2" '.accounts[] | select(.name == $n) | .[$k]' <<<"$j"; }
expect "ahead of the week: Sonnet" "$(of default suggest)" sonnet
expect "its projection: 60 % after 3 of 7 days" "$(of default projectedPct)" 140
expect "full before the reset" "$(of default fullAt)" "$((CP_NOW + 2 * day))"
expect "on schedule" "$(of low suggest)" ok
expect "used up" "$(of full suggest)" full
expect "much left, reset in an hour: spend it" "$(of late suggest)" spend
expect "not measured" "$(of new suggest)" unknown
expect "signed out" "$(of out suggest)" signed-out
expect "30 % after one day: Sonnet, full before the reset" "$(of fast suggest)" sonnet
expect "next: the one whose rest expires" "$(jq -r .next <<<"$j")" late
expect "free over the accounts that are signed in and measured" "$(jq -r .freePct <<<"$j")" "$((40 + 80 + 0 + 90 + 70))"
o="$(limitplan_print "$CP_NOW" <<<"$j")"
has "text: a line per account" "$o" "default (in use): use Sonnet instead of Opus"
has "text: the next one" "$o" "Start new sessions with: late"
expect "no account with room" "$(limitplan_from "$CP_NOW" "$(acc default 1 2 | jq -sc .)" | jq -c .next)" null
# through deploys: one account, signed out (no claude program in this HOME)
expect "the command answers" "$(cli limit-plan --json 2>/dev/null | jq -r '.accounts[0].name')" default
cli limit-plan --bogus >/dev/null 2>&1; expect "unknown option" "$?" 2
has "more lists it" "$(cli more)" "limit-plan"
[ "$fails" = 0 ] && echo "limit-plan: all ok"; exit "$fails"
