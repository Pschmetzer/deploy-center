#!/bin/bash
# deploys hygiene (lib/x-hygiene.sh): the score.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
expect "nothing looked at: no score, not 100" "$(hygiene_from "" "" "" "" | jq -c .score)" "null"
expect "a tidy section looked at: 100" "$(hygiene_from '{"projects":[]}' "" "" "" | jq -c .score)" "100"
k="$(keys_review_from 2000000000 90 90 '[{"platform":"vercel","ageDays":100},{"platform":"render","ageDays":1}]' null)"
expect "an old key from the real review is reported" "$(hygiene_from "" "$k" "" "" | jq -r '.sections[1].items[1]')" "vercel key older than 90 days"
exit "$fails"
