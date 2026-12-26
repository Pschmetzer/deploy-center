#!/bin/bash
# deploys apple: saves team, key and issuer, copies the key with mode 600, says what is missing. Made-up values only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -u
cd "$(dirname "$0")/.." || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export DEPLOYS_CONFIG="$T/cfg" APPLE_KEY_DIR="$T/keys"
fail=0; expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=$((fail+1)); fi; }
d() { ./deploys apple "$@"; }
expect "empty: not ready" "$(d status --json | jq -r .ready)" false
d set team SHORT >/dev/null 2>&1; expect "bad team is a usage error" "$?" 2
d set issuer nope >/dev/null 2>&1; expect "bad issuer is a usage error" "$?" 2
d set team ABCDE12345 >/dev/null
k="$T/AuthKey_TESTKEY123.p8"; printf -- '-----BEGIN PRIVATE KEY-----\nx\n-----END PRIVATE KEY-----\n' > "$k"
d import-key "$k" >/dev/null
expect "key copied with mode 600" "$(stat -c %a "$APPLE_KEY_DIR/AuthKey_TESTKEY123.p8" 2>/dev/null || stat -f %Lp "$APPLE_KEY_DIR/AuthKey_TESTKEY123.p8")" 600
expect "original kept" "$([ -f "$k" ] && echo yes)" yes
expect "key id from the name" "$(d status --json | jq -r .keyId)" TESTKEY123
expect "not ready without issuer" "$(d status --json | jq -r .ready)" false
d set issuer 11111111-2222-3333-4444-555555555555 >/dev/null
expect "ready" "$(d status --json | jq -r .ready)" true
expect "flags" "$(d flags | sed -n 4p)" TESTKEY123
printf 'x\n' > "$T/AuthKey_BAD.p8"; d import-key "$T/AuthKey_BAD.p8" >/dev/null 2>&1; expect "not a key is refused" "$?" 2
[ "$fail" = 0 ] && echo "all passed" || { echo "$fail failed"; exit 1; }
