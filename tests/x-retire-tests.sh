#!/bin/bash
# deploys retire: made-up data in a temporary folder.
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
lib x_retire_main shop >/dev/null
expect "six open steps" "$(lib x_retire_main --json | jq '.projects[0].open')" 6
lib x_retire_main shop check domain >/dev/null
expect "one ticked" "$(lib x_retire_main shop --json | jq -c '.projects[0] | [.open, (.steps[0].done != null)]')" '[5,true]'
lib x_retire_main shop uncheck domain >/dev/null
expect "unticked" "$(lib x_retire_main shop --json | jq '.projects[0].open')" 6
rc=0; lib x_retire_main shop check everything >/dev/null 2>&1 || rc=$?
expect "unknown step" "$rc" 2
exit "$fails"
