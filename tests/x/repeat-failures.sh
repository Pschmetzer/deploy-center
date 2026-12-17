#!/bin/bash
# deploys repeat-failures (lib/x-repeat-failures.sh): the same failure text in a row, no success between.
. "$(dirname "$0")/lib.sh"
h() { date -u -d "@$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date +%s) - $1 * 3600 ))" +%Y-%m-%dT%H:%M:%SZ; }
J() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"%s","detail":"%s"}\n' "$(h "$1")" "$2" "$3" "$4"; }
{ J 40 web live ok; J 30 web failed "Build 101 failed: Cannot find module x"; J 20 web failed "Build 102 failed: Cannot find module x"
  J 10 web failed "Build 103 failed: Cannot find module x"
  J 30 api failed "timeout"; J 20 api failed "other error"; J 10 api failed "timeout"
  J 30 blog failed "oops"; J 20 blog failed "oops"; J 10 blog failed "oops"; J 5 blog live ok; echo 'not json'; } > "$DEPLOYS_JOURNAL"
o="$(cli repeat-failures --json)"; rc=$?
expect "exit 1 when one is at the limit" "$rc" "1"
expect "only web: digits are ignored, api changes text, blog went live" "$(jq -c '[.projects[] | [.project, .times]]' <<<"$o")" '[["Vercel/web",3]]'
has "text" "$(cli repeat-failures)" "Vercel/web  3 times"
expect "--times 4: none, exit 0" "$(cli repeat-failures --times 4 >/dev/null; echo $?)" "0"
expect "--times 2 adds none that broke the row" "$(cli repeat-failures --times 2 --json | jq -c '[.projects[].project]')" '["Vercel/web"]'
expect "empty journal exits 0" "$(DEPLOYS_JOURNAL="$tmp/none" cli repeat-failures >/dev/null; echo $?)" "0"
cli repeat-failures --times 1 >/dev/null 2>&1; expect "--times 1 exits 2" "$?" "2"
exit "$fails"
