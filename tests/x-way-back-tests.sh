#!/bin/bash
# deploys way-back: the fixed rules, and that the codes the app words match the reasons. Made-up data; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# facts <newest result> <view or null> <hours live>: the suggestion and the codes with their counts, then the number of reasons
facts() {
  ( DEPLOYS_LIB=1 . ./deploys; . lib/x-way-back.sh; way_back_from web "{\"result\":\"$1\"}" "$2" "$3" ) |
    jq -r '"\(.suggestion) \([.facts[] | .code + (if .n then ":\(.n)" else "" end)] | join(",")) \(.reasons | length)"'
}
view() { printf '{"commits":%s,"migrations":%s,"files":["a"],"lockfiles":%s,"a":{"sha":"aaaaaaaaaa"},"b":{"sha":"bbbbbbbbbb"}}' "$1" "$2" "$3"; }

expect "a failed build" "$(facts failed null null)" "fix build-failed 1"
expect "no earlier deploy" "$(facts live null null)" "fix no-earlier 1"
expect "files unread" "$(facts live "$(view null '[]' '[]')" 1)" "check files-unread 1"
expect "migrations" "$(facts live "$(view '[1]' '["m1","m2"]' '[]')" 1)" "fix migrations:2 1"
expect "small change, long live, dependencies" "$(facts live "$(view '[1]' '[]' '["package-lock.json"]')" 30)" "rollback no-migration,small:1,long-live:30,lockfiles 4"
exit "$fails"
