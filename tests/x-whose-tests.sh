#!/bin/bash
# deploys whose: made-up data in a temporary folder.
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
printf '{"docs":{"domain":"docs.example.com"}}' > "$DEPLOYS_CONFIG/cards.json"
# shellcheck source=/dev/null
fake() { ( DEPLOYS_LIB=1 . ./deploys; all_json() { echo '[{"platform":"vercel","name":"shop","url":"https://shop.example.com","lastSha":"abc","repo":"acme/shop"},{"platform":"render","name":"docs"}]'; }; x_whose_main "$@" ); }
expect "by the platform's address" "$(fake 'https://WWW.shop.example.com:443/a?b=1' --json | jq -c '[.matches[] | [.project, .live]]')" '[["shop","abc"]]'
expect "by the card's domain" "$(fake docs.example.com --json | jq -r '.matches[0].project')" docs
rc=0; fake other.example.com >/dev/null || rc=$?
expect "nothing found: exit 1" "$rc" 1
exit "$fails"
