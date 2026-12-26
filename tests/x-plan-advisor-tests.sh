#!/bin/bash
# deploys plan-advisor: made-up journal and plans, no network, no account.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
now=1781524800   # 2026-06-15: the months are March, April and May
export DEPLOYS_NOW="$now"
d() { ./deploys "$@" 2>&1; }
line() {  # line <month> <minutes> [platform]
  printf '{"at":"2026-%s-10T10:00:00Z","platform":"%s","name":"shop","result":"live","seconds":%s}\n' "$1" "${3:-vercel}" $(($2 * 60))
}
journal="$DEPLOYS_CONFIG/journal.jsonl"
history() {  # history <minutes a month>: a line before the window, so all three months are covered
  { line 02 1; line 03 "$1"; line 04 "$1"; line 05 "$1"; line 06 999; } > "$journal"
}
get() { d plan-advisor --json | jq -rc ".hosts[0] | $1"; }

expect "no plans: a start" "$(d plan-advisor | cut -c1-33)" "No plans entered. Start with: dep"
d plan-advisor set vercel hobby --usd 0 --minutes 100 >/dev/null
d plan-advisor set vercel pro --usd 20 --minutes 1000 --over 0.05 >/dev/null
d plan-advisor set vercel big --usd 100 >/dev/null
history 50
expect "no current plan" "$(get '[.status,.best]')" '["no-current","hobby"]'
d plan-advisor current vercel pro >/dev/null
expect "smaller is enough" "$(get '[.status,.best,.savesUsdPerMonth]')" '["smaller","hobby",20]'
expect "the running month is left out" "$(get '[.months[].minutes]')" '[50,50,50]'
expect "text" "$(d plan-advisor | sed -n 1p)" 'vercel: hobby is enough: saves about $20 a month against pro.'
history 500
expect "fits: above the hard limit of the small one" "$(get '[.status,.best,.costs.hobby]')" '["fits","pro",null]'
history 4000
expect "bigger saves overage" "$(get '[.status,.best,.savesUsdPerMonth]')" '["bigger","big",70]'
d plan-advisor current vercel hobby >/dev/null
history 500
expect "the plan stops below the use" "$(get '[.status,.best,.savesUsdPerMonth]')" '["too-small","pro",null]'
: > "$journal"
expect "no journal" "$(d plan-advisor | sed -n 1p)" "The journal does not cover a complete month of the last three yet."
{ line 04 50; line 05 50; } > "$journal"
expect "only months covered from their first day" "$(d plan-advisor --json | jq -rc .months)" '["2026-05"]'
{ line 02 1 "Cloudflare Pages"; line 05 30 "Cloudflare Pages"; } > "$journal"
d plan-advisor set cloudflare free --usd 0 >/dev/null
expect "the journal's host name counts" "$(d plan-advisor --json | jq -rc '.hosts[] | select(.host == "cloudflare") | .months[-1].minutes')" 30
d plan-advisor remove cloudflare >/dev/null
d plan-advisor remove vercel hobby >/dev/null
expect "removing the current plan forgets it" "$(jq -rc '.vercel | [.current, (.plans | keys)]' "$DEPLOYS_CONFIG/plans.json")" '[null,["big","pro"]]'
rc=0; d plan-advisor set vercel pro --usd free >/dev/null || rc=$?; expect "bad price" "$rc" 2
rc=0; d plan-advisor set vercel pro >/dev/null || rc=$?; expect "set needs a price" "$rc" 2
rc=0; d plan-advisor current vercel nope >/dev/null || rc=$?; expect "unknown plan" "$rc" 1
[ "$fails" = 0 ] && echo "all plan-advisor tests passed" || { echo "$fails FAIL"; exit 1; }
