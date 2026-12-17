#!/bin/bash
# deploys cost-centers (lib/x-cost-centers.sh): charges per cost center from a stand-in costs answer. No account.
. "$(dirname "$0")/lib.sh"
set +e
. lib/x-cost-centers.sh
costs='{"currency":"USD","projects":[{"name":"shop-web","build":3.5},{"name":"shop-api","build":1.25},{"name":"api","build":2},{"name":"blog","build":0.4}]}'
r="$(costc_from '{"shop-*":"marketing","api":"platform","shop-api":"platform"}' 30 <<<"$costs")"
expect "by center, the dearest first" "$(jq -c '[.centers[] | [.center, .usd]]' <<<"$r")" '[["marketing",3.5],["platform",3.25],["(none)",0.4]]'
expect "the exact name beats the prefix" "$(jq -c '.centers[] | select(.center == "platform") | .projects' <<<"$r")" '["api","shop-api"]'
expect "the total" "$(jq -r .totalUsd <<<"$r")" "7.15"
has "printed" "$(costc_print <<<"$r")" "marketing: \$3.5 (shop-web)"
expect "csv" "$(costc_csv <<<"$r" | sed -n 2p)" '"marketing",3.5,"shop-web"'
expect "a center that looks like a formula is defused" "$(costc_from '{"blog":"=SUM(A1)"}' 7 <<<"$costs" | costc_csv | grep -c "\"'=SUM")" 1
expect "no charges" "$(costc_from '{}' 7 <<<'{"projects":[]}' | costc_print | sed -n 2p)" "  No charges in this time."
cli cost-centers set 'shop-*' marketing >/dev/null; cli cost-centers set api platform >/dev/null
expect "set and list" "$(cli --json cost-centers list | jq -c .)" '{"shop-*":"marketing","api":"platform"}'
cli cost-centers remove api >/dev/null
expect "remove" "$(cli --json cost-centers list | jq -c 'keys')" '["shop-*"]'
cli cost-centers remove api >/dev/null 2>&1; expect "remove a project without one: exit 1" "$?" 1
cli cost-centers set "" x >/dev/null 2>&1; expect "an empty name: exit 2" "$?" 2
cli cost-centers --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" 2
cli cost-centers >/dev/null 2>&1; expect "without Vercel: exit 1, says so" "$?" 1
exit "$fails"
