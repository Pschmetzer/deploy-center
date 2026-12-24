#!/bin/bash
# deploys mute-error: mutes in a temporary config folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
rc() { local r=0; "$@" >/dev/null 2>&1 || r=$?; echo "$r"; }
expect "nothing muted yet" "$(lib x_mute_error_main list)" "Nothing muted."
lib x_mute_error_main add demo-shop "TypeError: x is undefined" --sha abc1234 >/dev/null
expect "muted at the same commit" "$(rc lib x_mute_error_main check demo-shop "TypeError: x is undefined" --sha abc1234)" "0"
expect "reported again at a new commit" "$(rc lib x_mute_error_main check demo-shop "TypeError: x is undefined" --sha def5678)" "1"
expect "another error is not muted" "$(rc lib x_mute_error_main check demo-shop "other" --sha abc1234)" "1"
expect "another project is not muted" "$(rc lib x_mute_error_main check demo-api "TypeError: x is undefined" --sha abc1234)" "1"
expect "list json" "$(lib x_mute_error_main list --json | jq -c '[.muted[] | [.project, .sha]]')" '[["demo-shop","abc1234"]]'
lib x_mute_error_main clear demo-shop >/dev/null
expect "cleared" "$(lib x_mute_error_main list)" "Nothing muted."
# The reporting side: a muted text is dropped from lines that carry a timestamp; another commit or an unknown one hides nothing.
lib x_mute_error_main add demo-shop "TypeError: x is undefined" --sha abc1234 >/dev/null
sentry_live_sha() { echo "abc1234def5678"; }
lines=$'2027-01-15 10:00:01 TypeError: x is undefined at a.js\n2027-01-15 10:00:02 other failure'
expect "muted text is dropped from a timestamped line" "$( ( DEPLOYS_LIB=1 . ./deploys; sentry_live_sha() { echo abc1234def5678; }; s="$(mute_error_sigs demo-shop vercel demo-shop)"; printf '%s\n' "$lines" | mute_error_drop "$s" ) )" "2027-01-15 10:00:02 other failure"
expect "another commit hides nothing" "$( ( DEPLOYS_LIB=1 . ./deploys; sentry_live_sha() { echo def5678aaaa; }; mute_error_sigs demo-shop vercel demo-shop ) )" "[]"
expect "an unknown commit hides nothing" "$( ( DEPLOYS_LIB=1 . ./deploys; sentry_live_sha() { return 1; }; mute_error_sigs demo-shop vercel demo-shop ) )" "[]"
echo broken > "$DEPLOYS_CONFIG/muted-errors.json"
expect "a damaged file is never overwritten" "$(rc lib x_mute_error_main add demo-shop x --sha abc1234) $(cat "$DEPLOYS_CONFIG/muted-errors.json")" "1 broken"
expect "needs a commit" "$(rc lib x_mute_error_main add demo-shop x)" "2"
exit "$fails"
