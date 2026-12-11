#!/bin/bash
# deploys flaky (lib/x-flaky.sh): made-up journal, fixed clock through the functions.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"x"%s}\n' "$(at "$1")" "$2" "$3" "$4" "${5:+,\"sha\":\"$5\"}"; }
f="$(
  ln 1000 vercel web failed; ln 1600 vercel web live
  ln 5000 vercel web failed abc1234; ln 5300 vercel web live abc1234def
  ln 9000 vercel web failed; ln 20000 vercel web live
  ln 2000 render api failed; ln 2100 render api live
  ln 30000 render shop failed aaaaaaa; ln 30100 render shop live bbbbbbb
  ln 40000 render shop failed ccccccc; ln 40100 render shop live ddddddd
)"
r="$(flaky_from 100000 1 1800 2 <<<"$f")"
expect "a window too short sees nothing" "$(jq -c '.rows' <<<"$r")" "[]"
r="$(flaky_from 100000 2 1800 2 <<<"$f")"
expect "web has two quick retries, one at the same commit; api only one" "$(jq -c '.rows' <<<"$r")" '[{"project":"vercel/web","failures":3,"retries":2,"sameCommit":1}]'
r="$(flaky_from 100000 2 1800 1 <<<"$f")"
expect "--min 1 lists both, most first; a new commit in between is no retry" "$(jq -c '[.rows[].project]' <<<"$r")" '["vercel/web","render/api"]'
txt="$(flaky_print <<<"$r")"
has "text: the counts" "$txt" "vercel/web  2 quick retries of 3 failures (1 at the same commit)"
has "text: a hint, not a verdict" "$txt" "not a verdict"
r="$(flaky_from 100000 2 36000 2 <<<"$f")"
expect "a longer --within takes the slow one too" "$(jq -c '.rows[0].retries' <<<"$r")" "3"
cli flaky --within 5x >/dev/null 2>&1; expect "cli: bad --within refused" "$?" "1"
cli flaky --within 25h >/dev/null 2>&1; expect "cli: --within over 24h refused" "$?" "1"
cli flaky --within 99999999999999999999m >/dev/null 2>&1; expect "cli: a huge --within refused" "$?" "1"
cli flaky --days 0 >/dev/null 2>&1; expect "cli: --days 0 refused" "$?" "1"
cli flaky --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
has "cli: an empty journal" "$(cli flaky)" "none"
expect "cli: json, 2h" "$(cli flaky --within 2h --json | jq -c '[.withinSeconds, .rows]')" "[7200,[]]"
has "more lists it" "$(cli more)" "flaky"
exit "$fails"
