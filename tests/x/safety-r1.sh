#!/bin/bash
# deploy-at +2h: a time from now. No network. Run: bash tests/x/safety-r1.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; '"$1"; }

# --- deploy-at +2h ---
expect "deploy-at: +2h and +30m are from now" "$(lib 'deployat_parse +2h 1000; deployat_parse +30m 1000; deployat_parse +2x 1000 || echo no')" "8200
2800
no"
expect "deploy-at: a time too far off is refused, not wrapped into another one" "$(lib 'deployat_parse +5124095576030431h 1000 || echo no; duration_s 5124095576030431h || echo no; duration_s 08m')" "no
no
480"

echo
[ "$fails" = 0 ] && echo "All safety tests passed." || { echo "$fails failed."; exit 1; }
