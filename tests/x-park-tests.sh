#!/bin/bash
# deploys park: made-up data in a temporary folder.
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
lib x_park_main shop aaaaaaa1 "client says no" >/dev/null
lib x_park_main shop bbbbbbb2 >/dev/null
fake() { (
  # shellcheck source=/dev/null
  DEPLOYS_LIB=1 . ./deploys
  twin_side() { printf 'shop\tacme/shop\tccccccc3\tmain\n'; }
  gh() {
    case "$*" in
      *compare/ccccccc3...main*) echo '{"total_commits":1,"commits":[{"sha":"aaaaaaa1ffff"}]}' ;;
      *) echo ahead ;;
    esac
  }
  x_park_main "$@"
); }
rc=0; r="$(fake check --json)" || rc=$?
expect "one waits, one is live" "$(jq -c '[.parked[].state]' <<<"$r")" '["waiting","live"]'
expect "exit 1 while one waits" "$rc" 1
lib x_park_main remove shop aaaaaaa1 >/dev/null
rc=0; fake check >/dev/null || rc=$?
expect "none waiting" "$rc" 0
rc=0; lib x_park_main shop nothex >/dev/null 2>&1 || rc=$?
expect "a commit is hex" "$rc" 2
exit "$fails"
