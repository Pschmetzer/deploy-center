#!/bin/bash
# deploys retention (lib/x-retention.sh), with a stand-in vercel_projects.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  vercel_projects() { echo "[{\"name\":\"shop\",\"deploymentExpiration\":{\"expirationDaysProduction\":365,\"expirationDays\":180,\"deploymentsToKeep\":10}},{\"name\":\"blog\"}]"; }
  json="$1"; shift; x_retention_main "$@"' _ "$@" 2>&1; }
expect "json" "$(run 1 shop | jq -c '.[0] | [.project, .production, .preview, .errored, .keep]')" '["shop",365,180,null,10]'
o="$(run 0)"
has "text" "$o" "shop: production 365 d, preview 180 d, errored -, canceled -, keep 10"
has "unset shows dashes" "$o" "blog: production -"
run 0 --x >/dev/null; expect "unknown option" "$?" "2"
o="$(run 0 shpo)"; expect "a typo: exit 1" "$?" "1"
has "a typo is named" "$o" "No Vercel project named shpo"
exit "$fails"
