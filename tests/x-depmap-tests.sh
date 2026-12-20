#!/bin/bash
# deploys depmap: made-up data in a temporary folder.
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
for n in shop api; do mkdir -p "$tmp/$n"; git -C "$tmp/$n" init -q; done
printf 'fetch("https://api.example.com/x")\n// myshop.vercel.app\n' > "$tmp/shop/a.ts"; git -C "$tmp/shop" add -A
printf 'WEB=https://shop.vercel.app\n' > "$tmp/api/.env.local"
printf '{"api":{"domain":"api.example.com"}}' > "$DEPLOYS_CONFIG/cards.json"
r="$(lib x_depmap_main "$tmp/shop" "$tmp/api" --json)"
expect "both ways, file names only" "$(jq -c '[.edges[] | [.from, .to, .files]] | sort' <<<"$r")" '[["api","shop",[".env.local"]],["shop","api",["a.ts"]]]'
exit "$fails"
