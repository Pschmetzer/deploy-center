#!/bin/bash
# deploys emergency: made-up data in a temporary folder.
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
printf '{"shop":{"contact":"Sam 555","purpose":"Sells socks"}}' > "$DEPLOYS_CONFIG/cards.json"
# shellcheck source=/dev/null
r="$( (DEPLOYS_LIB=1 . ./deploys; project_row() { echo '{"platform":"vercel","repo":"acme/shop","lastSha":"abc","domain":"shop.example.com"}'; }; x_emergency_main shop) )"
expect "contact and rollback" "$(grep -c -e 'Call: Sam 555' -e 'deploys rollback shop --dry-run' <<<"$r")" 2
rc=0; lib x_emergency_main >/dev/null 2>&1 || rc=$?
expect "needs a project" "$rc" 2
exit "$fails"
