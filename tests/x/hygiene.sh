#!/bin/bash
# deploys hygiene (lib/x-hygiene.sh): the score.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
expect "nothing looked at: no score, not 100" "$(hygiene_from "" "" "" "" | jq -c .score)" "null"
expect "a tidy section looked at: 100" "$(hygiene_from '{"projects":[]}' "" "" "" | jq -c .score)" "100"
exit "$fails"
