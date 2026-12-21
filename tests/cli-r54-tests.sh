#!/bin/bash
# CLI hardening, part 11 (Dauermodus): wrong switches and broken files fail with the right exit code. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
rc() { "$@" >/dev/null 2>&1; echo $?; }

# sim: an unknown switch or subcommand is a usage error (2) before Xcode is looked for
expect "sim --bogus-flag exits 2" "$(rc ./deploys sim --bogus-flag)" 2
expect "sim status --bogus exits 2" "$(rc ./deploys sim status --bogus)" 2
expect "sim bogus exits 2" "$(rc ./deploys sim bogus)" 2

echo; [ "$fails" = 0 ] && echo "cli r54 tests: all ok" || { echo "cli r54 tests: $fails failed"; exit 1; }
