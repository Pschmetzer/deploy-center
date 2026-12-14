#!/bin/bash
# deploys purge (lib/x-purge.sh), with a stand-in vercel_run.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; set +e
  vercel_run() { echo "vercel $*"; }
  x_purge_main "$@"' _ "$@" 2>&1; }
o="$(run shop)"; expect "no terminal, no --yes: refused" "$?" "1"
case "$o" in *"vercel cache"*) fail "nothing run without a yes" ;; *) ok "nothing run without a yes" ;; esac
expect "--yes purges all caches" "$(run shop --yes)" "vercel cache purge --project shop --yes --scope team_x"
expect "--type cdn" "$(run shop --type cdn --yes)" "vercel cache purge --project shop --yes --type cdn --scope team_x"
run shop --type x >/dev/null; expect "a bad type" "$?" "2"
expect "observer: refused" "$(DEPLOYS_READONLY=1 run shop --yes | grep -c 'Observer mode')" "1"
exit "$fails"
