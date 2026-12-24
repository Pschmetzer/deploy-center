#!/bin/bash
# deploys vercel-deployments (lib/x-vercel-deployments.sh), with a stand-in vercel_call.
. "$(dirname "$0")/lib.sh"
set +e
run() { PLAN="$PLAN" DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; set +e
  vercel_call() {
    case "$1" in
      /v2/teams/*) echo "{\"billing\":{\"plan\":\"$PLAN\"}}" ;;
      *"&until=2") echo "{\"deployments\":[{}],\"pagination\":{\"next\":null}}" ;;
      /v6/deployments*"&since="*) echo "{\"deployments\":[{},{}],\"pagination\":{\"next\":2}}" ;;
      *) return 1 ;;
    esac
  }
  x_vercel_deployments_main "$@"' _ "$@" 2>&1; }
PLAN=pro; expect "all pages, next to the Pro limit" "$(run)" "About 3 Vercel deployments in the last 24 hours; the documented limit of the pro plan is 6000 a day."
PLAN=hobby; has "Hobby limit" "$(run)" "limit of the hobby plan is 100 a day"
PLAN=enterprise; expect "no documented number: the count alone" "$(run)" "About 3 Vercel deployments in the last 24 hours."
PLAN=; expect "unknown plan in JSON" "$(run --json)" '{"last24h":3,"plan":null,"limitPerDay":null,"approximate":true}'
o="$(DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; vercel_call() { echo "{\"error\":{}}"; }; x_vercel_deployments_main' 2>&1)"
has "no list is an error, not 0" "$o" "no deployment list"
exit "$fails"
