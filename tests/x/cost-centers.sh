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
has "printed" "$(costc_print <<<"$r")" "marketing: \$3.5, 49 % (shop-web)"
expect "the shares" "$(jq -c '[.centers[].share]' <<<"$r")" '[49,45.5,5.6]'
expect "csv" "$(costc_csv <<<"$r" | sed -n 1,2p | tr '\n' '|')" 'center,usd,share,projects|"marketing",3.5,49,"shop-web"|'
# --by deploys: the journal's deploys per center (IDEEN-74 M 966)
{ echo '{"at":"2026-12-18T09:00:00Z","platform":"Render","name":"shop-web","result":"live"}'
  echo '{"at":"2026-12-18T10:00:00Z","platform":"Render","name":"shop-web","result":"failed"}'
  echo '{"at":"2026-12-17T10:00:00Z","platform":"Render","name":"api","result":"forced"}'
  echo '{"at":"2026-12-17T11:00:00Z","platform":"Render","name":"blog","result":"preview"}'
  echo '{"at":"2026-10-01T10:00:00Z","platform":"Render","name":"api","result":"live"}'
  echo 'not json'; } > "$tmp/j.jsonl"
d="$(costc_deploys_from '{"shop-*":"marketing","api":"platform"}' 30 1797606000 < "$tmp/j.jsonl")"
expect "by deploys: counts and shares, previews and old lines left out" "$(jq -c '[.total, [.centers[] | [.center, .deploys, .share]]]' <<<"$d")" '[3,[["marketing",2,66.7],["platform",1,33.3]]]'
has "by deploys: printed" "$(costc_print <<<"$d")" "marketing: 2 deploy(s), 66.7 % (shop-web)"
expect "by deploys: csv" "$(costc_csv <<<"$d" | sed -n 1,2p | tr '\n' '|')" 'center,deploys,share,projects|"marketing",2,66.7,"shop-web"|'
expect "by deploys: nothing" "$(costc_deploys_from '{}' 7 1797606000 < /dev/null | costc_print | sed -n 2p)" "  No deploys in this time."
expect "a center that looks like a formula is defused" "$(costc_from '{"blog":"=SUM(A1)"}' 7 <<<"$costs" | costc_csv | grep -c "\"'=SUM")" 1
expect "no charges" "$(costc_from '{}' 7 <<<'{"projects":[]}' | costc_print | sed -n 2p)" "  No charges in this time."
expect "--month: that month's deploys instead of the last days" "$(costc_deploys_from '{}' 30 1797606000 2026-10 < "$tmp/j.jsonl" | jq -c '[.month, .total]')" '["2026-10",1]'
has "--month: printed" "$(costc_from '{}' 30 2026-11 <<<"$costs" | costc_print)" "per cost center, in 2026-11"
cli cost-centers --month 2026-13 >/dev/null 2>&1; expect "--month 2026-13: exit 2" "$?" 2
cli cost-centers set 'shop-*' marketing >/dev/null; cli cost-centers set api platform >/dev/null
expect "set and list" "$(cli --json cost-centers list | jq -c .)" '{"shop-*":"marketing","api":"platform"}'
cli cost-centers remove api >/dev/null
expect "remove" "$(cli --json cost-centers list | jq -c 'keys')" '["shop-*"]'
cli cost-centers remove api >/dev/null 2>&1; expect "remove a project without one: exit 1" "$?" 1
cli cost-centers set "" x >/dev/null 2>&1; expect "an empty name: exit 2" "$?" 2
cli cost-centers --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" 2
cli cost-centers >/dev/null 2>&1; expect "without Vercel: exit 1, says so" "$?" 1
printf '{"at":"%s","platform":"Render","name":"api","result":"live"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$DEPLOYS_JOURNAL"
has "--by deploys needs no Vercel" "$(cli cost-centers --by deploys 2>&1)" "  (none): 1 deploy(s), 100 % (api)"
cli cost-centers --by price >/dev/null 2>&1; expect "--by price: exit 2" "$?" 2
exit "$fails"
