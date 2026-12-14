#!/bin/bash
# deploys crons (lib/x-crons.sh), with a stand-in vercel_projects.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  vercel_projects() { echo "[{\"name\":\"shop\",\"crons\":{\"disabledAt\":null,\"definitions\":[{\"host\":\"h\",\"path\":\"/api/a\",\"schedule\":\"0 5 * * *\"}]}},{\"name\":\"old\",\"crons\":{\"disabledAt\":5,\"definitions\":[{\"path\":\"/b\",\"schedule\":\"@daily\"}]}},{\"name\":\"none\"}]"; }
  json="$1"; shift; x_crons_main "$@"' _ "$@" 2>&1; }
expect "json" "$(run 1 | jq -c 'map([.project, .enabled, .crons[0].path])')" '[["old",false,"/b"],["shop",true,"/api/a"]]'
o="$(run 0)"
has "text" "$o" "0 5 * * *  /api/a"
has "switched off is said" "$o" "old (switched off):"
expect "a named project" "$(run 1 shop | jq length)" "1"
exit "$fails"
