#!/bin/bash
# deploys price-radar: made-up facts (builds and charges), no network, no account.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
unset DEPLOYS_VERCEL_USD_PER_MIN DEPLOYS_RENDER_USD_PER_MIN
lib() { ( DEPLOYS_LIB=1 . ./deploys; load_savings; "$@" ); }
# 2 projects, 10 and 20 builds of 2 minutes each: 60 build minutes, billed 0.48 USD -> 0.008 a minute.
facts() {  # facts <set rate or null> <billed total>
  jq -nc --argjson s "$1" --argjson b "$2" '{costs:{buildsComplete:true, projects:[{name:"app-one",build:($b/3),builds:10},{name:"app-two",build:($b*2/3),builds:20}]},
    projects:[{platform:"vercel",name:"app-one",builds:{minutes:[2,2]}},{platform:"vercel",name:"app-two",builds:{minutes:[2,2]}}],
    rates:{vercelUsdPerMinute:$s, renderUsdPerMinute:null}}'
}
radar() { lib price_radar_from <<<"$(facts "$1" "$2")"; }
expect "same price" "$(radar 0.008 0.48 | jq -r '.status')" same
expect "billed rate" "$(radar 0.008 0.48 | jq -r '.billed')" 0.008
expect "within 5 percent" "$(radar 0.0078 0.48 | jq -r '.status')" same
expect "host raised the price" "$(radar 0.008 0.72 | jq -rc '[.status,.changePct]')" '["changed",50]'
expect "host lowered the price" "$(radar 0.008 0.24 | jq -rc '[.status,.changePct]')" '["changed",-50]'
expect "no price set" "$(radar null 0.48 | jq -r '.status')" no-price
expect "no billing" "$(lib price_radar_from <<<'{"costs":null,"projects":[],"rates":{"vercelUsdPerMinute":0.008}}' | jq -r '.status')" no-billing
# The command: sv_facts is replaced by a fixture; exit code and text.
run() { local rc=0 o; o="$( ( DEPLOYS_LIB=1 . ./deploys; load_savings; sv_facts() { facts "$S" "$B"; }; facts() { jq -nc --argjson s "$S" --argjson b "$B" '{costs:{buildsComplete:true,projects:[{name:"a",build:$b,builds:30}]},projects:[{platform:"vercel",name:"a",builds:{minutes:[2]}}],rates:{vercelUsdPerMinute:$s}}'; }; x_price_radar_main "$@" ) 2>&1)" || rc=$?; printf '%s\nrc=%s\n' "$o" "$rc"; }
S=0.008 B=0.48; r="$(run)"
expect "same: text" "$(sed -n 1p <<<"$r")" "vercel: billed 0.008 USD a minute, as you set it (0.008)."
expect "same: exit 0" "$(tail -1 <<<"$r")" rc=0
S=0.008 B=0.72; r="$(run)"
case "$(sed -n 1p <<<"$r")" in "vercel: CHANGED: billed 0.012 USD a minute, you set 0.008 (+50 %)."*) echo "ok   changed: text";; *) echo "FAIL changed: text: $r"; fails=$((fails+1));; esac
expect "changed: exit 1" "$(tail -1 <<<"$r")" rc=1
S=0.008 B=0.72; expect "changed: json" "$(run --json | sed -n 1p | jq -r .status)" changed
S=null B=0.48; expect "no price: hint" "$(run | sed -n 1p | cut -c1-56)" "vercel: billed 0.008 USD a minute; you have set no price"
S=0.008 B=0.48; expect "bad option" "$(run --bogus | tail -1)" rc=2
[ "$fails" = 0 ] && echo "all price-radar tests passed" || { echo "$fails FAIL"; exit 1; }
