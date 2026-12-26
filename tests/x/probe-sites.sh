#!/bin/bash
# probe_sites (lib/x-probe.sh): the one place that picks the production addresses of the checks.
. "$(dirname "$0")/lib.sh"
all='[{"platform":"vercel","name":"shop","url":"http://shop.example/","domain":"www.shop.example"},
  {"platform":"render","name":"api","url":"http://api.example//"},{"platform":"render","name":"job"}]'
run() { ( DEPLOYS_LIB=1 . ./deploys; probe_sites "$all" "$@" ) | tr '\037' ' '; }
expect "the domain wins, no address is left out" "$(run 0)" "$(printf 'vercel shop https://www.shop.example\nrender api http://api.example')"
expect "https upgrades, a name narrows" "$(run 1 render:api)" "render api https://api.example"
# x-vitals.sh stays: it needs the live commit next to the address, which probe_sites does not give.
expect "no check keeps its own copy of the address jq" "$(grep -l '\$d // \.url // ""' lib/x-*.sh | grep -v x-vitals)" "lib/x-probe.sh"
exit "$fails"
