#!/bin/bash
# deploys why-expensive (lib/x-why-expensive.sh): the biggest causes of a period, from the journal.
. "$(dirname "$0")/lib.sh"
d() { date -u -d "@$(( $(date +%s) - $1 * 86400 + 3600 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date +%s) - $1 * 86400 + 3600 ))" +%Y-%m-%dT%H:%M:%SZ; }
J() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"%s","seconds":%s}\n' "$(d "$1")" "$2" "$3" "$4"; }
{ J 1 web live 600; J 1 web failed 600; J 1 web failed 600; J 1 web live 600; J 2 api live 300; J 3 api live 300; J 4 api live 300; J 9 web live 3000; } > "$DEPLOYS_JOURNAL"
j="$(cli why-expensive --json)"
expect "total and the week before" "$(jq -c '[.minutes, .before]' <<<"$j")" "[55,50]"
expect "the biggest project" "$(jq -c '.causes[0] | [.kind, .project, .share]' <<<"$j")" '["project","Vercel/web",73]'
expect "failed builds" "$(jq -c '.causes[1] | [.kind, .builds, .minutes, .share]' <<<"$j")" '["failed",2,20,36]'
expect "a busy day" "$(jq -c '.causes[2] | [.kind, .builds, .usual]' <<<"$j")" '["busyDay",4,1]'
has "text" "$(cli why-expensive)" "failed builds burned 20 minutes, 36% of all."
expect "empty journal" "$(TZ=UTC DEPLOYS_JOURNAL="$tmp/none" cli why-expensive)" "No timed builds in the journal for the last 7 days (UTC)."
cli why-expensive --days 0 >/dev/null 2>&1; expect "--days 0 exits 2" "$?" "2"
exit "$fails"
