#!/bin/bash
# deploys prs-usage (lib/x-prsusage.sh) and speed deploy-now / the speed summary (lib/x-speed.sh).
. "$(dirname "$0")/lib.sh"
export LC_ALL=en_US.UTF-8
lib() { DEPLOYS_LIB=1 bash -c 'SELF="$PWD/deploys"; . ./deploys; '"$1"; }
ans='{"usage":{"input_tokens":10,"cache_read_input_tokens":5,"output_tokens":3},"total_cost_usd":0.5,"result":"secret text"}'
A="$ans" lib 'PRS_USAGE_REPO=acme/shop prs_usage_record <<<"$A"; prs_usage_record <<<"$A"'
expect "one run noted (none without a repo)" "$(wc -l < "$DEPLOYS_CONFIG/prs-usage.jsonl" | tr -d ' ')" 1
expect "no text is kept" "$(grep -c 'secret' "$DEPLOYS_CONFIG/prs-usage.jsonl")" 0
expect "--json" "$(cli prs-usage --json | jq -c '[.repos[0].repo, .repos[0].runs, .repos[0].inTokens, .repos[0].outTokens, .repos[0].usd]')" '["acme/shop",1,15,3,0.5]'
has "the table" "$(cli prs-usage)" "acme/shop"

export DEPLOYS_NOTIFY=0
lib 'speed_put ".tally = {merged: 4, deploys: 2}"; speed_summary "switched off" 7; speed_summary again 7'
log="$(cli speed log 2>&1)"
has "summary: merged, started, left" "$log" "4 merged, 2 deploys started, 7 still open"
expect "said once" "$(grep -c 'still open' <<<"$log")" 1
exit "$fails"
