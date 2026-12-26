#!/bin/bash
# A set currency (deploys currency) in the text of the cost commands (lib/x-currency.sh): made-up rate, no network.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_CONFIG="$tmp/fx"; mkdir -p "$DEPLOYS_CONFIG"
o="$(DEPLOYS_PAGED=1 cli budget set 50)"
hasnt_eur() { case "$2" in *EUR*) expect "$1" "$2" "no EUR" ;; *) expect "$1" ok ok ;; esac; }
hasnt_eur "no currency set: dollars only" "$o"
printf '{"code":"EUR","rate":0.5,"day":"2026-12-24","fetched":%s}\n' "$(date +%s)" > "$DEPLOYS_CONFIG/currency.json"
o="$(DEPLOYS_PAGED=1 cli budget set 50)"
has "the converted amount behind the line" "$o" 'stops before going over it.  (≈ 25.00 EUR)'
has "the rate and its day" "$o" '≈ at $1 = 0.5 EUR (ECB, 2026-12-24)'
hasnt_eur "a pipe stays in dollars" "$(cli budget set 50)"
hasnt_eur "--json stays as it is" "$(DEPLOYS_PAGED=1 cli budget --json)"
DEPLOYS_PAGED=1 cli budget set x >/dev/null 2>&1; expect "the command keeps its exit status" "$?" "2"
text="$(printf 'A  $2.5  $1\nnone\n' | bash -c '. lib/x-currency.sh; currency_suffix "{\"code\":\"EUR\",\"rate\":2,\"day\":\"d\"}"')"
has "several amounts of a line, in order" "$text" 'A  $2.5  $1  (≈ 5.00 EUR, 2.00 EUR)'
text="$(printf '$2\nThe amounts are in EUR, as Vercel bills them; the $ stands for that.\n' | bash -c '. lib/x-currency.sh; currency_suffix "{\"code\":\"CHF\",\"rate\":2,\"day\":\"d\"}"')"
case "$text" in *CHF*) expect "amounts billed in another currency are not converted" "$text" "no CHF" ;; *) expect "amounts billed in another currency are not converted" ok ok ;; esac
exit "$fails"
