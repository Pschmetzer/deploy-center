#!/bin/bash
# deploys card: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
lib x_card_main toy set level playground >/dev/null
lib x_card_main shop set purpose "Sells socks" >/dev/null
lib x_card_main shop set level critical >/dev/null
lib x_card_main shop set domain "https://Shop.Example.com/x" >/dev/null
lib x_card_main shop set goal 2000-01-01 >/dev/null
lib x_card_main shop todo "imprint" >/dev/null
lib x_card_main shop todo "payment" >/dev/null
lib x_card_main shop drop 1 >/dev/null
r="$(lib x_card_main --json)"
expect "critical first" "$(jq -c '[.cards[].project]' <<<"$r")" '["shop","toy"]'
expect "domain is a host" "$(jq -r '.cards[0].domain' <<<"$r")" 'shop.example.com'
expect "goal over, one left" "$(jq -c '.cards[0] | [.inDays < 0, .todo]' <<<"$r")" '[true,["payment"]]'
rc=0; lib x_card_main shop set level huge >/dev/null 2>&1 || rc=$?
expect "unknown level" "$rc" 2
lib x_card_main shop set goal "" >/dev/null
expect "cleared" "$(lib x_card_main shop --json | jq '.cards[0].goal')" null
exit "$fails"
