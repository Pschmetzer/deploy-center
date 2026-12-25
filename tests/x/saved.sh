#!/bin/bash
# deploys saved (lib/x-saved.sh): coffees, domains, CO2 and the ranking of repos from a made-up ledger; no network.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'SH'
#!/bin/bash
case "$1" in ledger) cat "$LEDGER" ;; list) echo '[{"platform":"vercel","name":"web","repo":"acme/shop"},{"platform":"render","name":"api","repo":"acme/shop"},{"platform":"vercel","name":"blog","repo":"acme/blog"}]' ;; esac
SH
chmod +x "$tmp/self"; export LEDGER="$tmp/ledger.json"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json="$2"; shift 2; x_saved_main "$@"' _ "$tmp/self" "$@"; }
echo '{"since":"2026-11-01","minutesComplete":true,"projects":[{"platform":"vercel","name":"web","skipped":10,"pushes":12,"savedUsd":20},{"platform":"render","name":"api","skipped":5,"pushes":6,"savedUsd":38},{"platform":"vercel","name":"blog","skipped":20,"pushes":21,"savedUsd":null}],"total":{"skipped":35,"usd":58,"vercelMinutes":100,"renderMinutes":20,"usdComplete":false}}' > "$LEDGER"
o="$(run 0)"
has "coffees and domains" "$o" "that is ≈ 14 coffees, or 3 years of a domain"
has "a part of the dollars is said as such" "$o" "at least ≈ \$58"
has "CO2 with its method: 2 h x 50 W x 400 g" "$o" "CO2: ≈ 40 g (120 build minutes x 50 W x 400 g per kWh"
expect "your own prices" "$(run 1 --coffee 2.5 --domain 58 | jq -c '[.coffees, .domainYears]')" '[23,1]'
expect "per repo: most skipped first, unknown dollars stay unknown" "$(run 1 --by-repo | jq -c '[.repos[] | [.repo, .skipped, .usd]]')" '[["acme/blog",20,null],["acme/shop",15,58]]'
has "per repo: printed" "$(run 0 --by-repo)" "2. acme/shop: 15 of 18 pushes, ≈ \$58"
jq '.minutesComplete = false' "$LEDGER" > "$tmp/l2"; LEDGER="$tmp/l2"; has "unknown minutes: CO2 unknown, not 0" "$(run 0)" "CO2: unknown"
echo '{"since":null,"projects":[],"total":{"skipped":0,"usd":0}}' > "$LEDGER"; has "nothing yet" "$(run 0)" "nothing saved so far"
echo oops > "$LEDGER"; run 0 >/dev/null 2>&1; expect "an unreadable ledger is an error" "$?" 1
run 0 --coffee 0 >/dev/null 2>&1; expect "a free coffee is a wrong call" "$?" 2
[ "$fails" = 0 ]
