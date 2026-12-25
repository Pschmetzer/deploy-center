#!/bin/bash
# A price set for any host counts in fail-cost and cost-per-pr, also when the journal writes the host's long name. No network.
# Run: bash tests/x/price-per-host.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
line() { printf '{"at":"%s","platform":"%s","name":"%s","result":"failed","seconds":600}\n' "$now" "$1" "$2" >> "$DEPLOYS_JOURNAL"; }
line Netlify shop; line "Cloudflare Pages" docs; line Render api
cli price set netlify 0.02 >/dev/null; cli price set cloudflare 0.01 >/dev/null
expect "each host at its own price, none for the one without" "$(cli fail-cost --json | jq -c '[.list[] | [.project, .usd]] | sort')" '[["cloudflare pages/docs",0.1],["netlify/shop",0.2],["render/api",null]]'
expect "the variable wins" "$(DEPLOYS_NETLIFY_USD_PER_MIN=0.05 cli fail-cost --project shop --json | jq -c '[.priced, .usd]')" '[true,0.5]'
expect "cost-per-pr reads the same prices" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; load_savings; sv_rates_by_host' | jq -c '[.netlify, ."cloudflare pages", .render]'),$(grep -c 'rates="$(sv_rates_by_host)"' lib/x-cost-per-pr.sh)" '[0.02,0.01,null],1'
echo
[ "$fails" = 0 ] && echo "All tests of prices per host passed." || { echo "$fails failed."; exit 1; }
