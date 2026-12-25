#!/bin/bash
# deploys explain-error (lib/x-explain-error.sh): by code, by the word of --json, by the whole message.
. "$(dirname "$0")/lib.sh"
code() { cli explain-error "$@" --json 2>/dev/null | jq -r '[.[].code] | join(",")'; }
expect "by HTTP code" "$(code 429)" "limit"
expect "as E-RATE-429" "$(code E-RATE-429)" "limit"
expect "by the word of --json" "$(code auth)" "auth,auth"
expect "the whole message" "$(code 'Error: Render GET /services -> HTTP 503 (Render had a problem: try again later): x')" "error"
expect "a code of the 500s that is not listed" "$(code 520)" "error"
expect "GitHub's 403 for its limit is a limit" "$(code 'GitHub GET /user -> HTTP 403 (rate limit: try again later)')" "limit"
expect "no answer without a code" "$(code 'no answer from glab')" "network"
has "says what to do" "$(cli explain-error 401)" "What to do: Look with"
has "the list" "$(cli explain-error)" "rate limit"
cli explain-error "all is well" >/dev/null 2>&1; expect "nothing fits: exit 1" "$?" "1"
cli explain-error --nope >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" "2"
expect "every row has six fields and a known word" "$(DEPLOYS_LIB=1 bash -c '. ./lib/x-explain-error.sh; explain_error_rows' | awk -F'|' 'NF != 6 || $3 !~ /^(yes|no|wait)$/' | wc -l | tr -d ' ')" "0"
exit "$fails"
