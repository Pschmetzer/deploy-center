#!/bin/bash
# deploys beta-invite: drafts for made-up testers; nothing is sent.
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
j="$(lib x_beta_invite_main demo-shop --link https://preview.example.invalid/abc --to "Ann, Ben" --ask "the cart" --json)"
expect "one draft per tester" "$(jq -c '[.sent, (.drafts | map(.to))]' <<<"$j")" '[false,["Ann","Ben"]]'
expect "link and ask in the text" "$(jq -r '.drafts[0].text | contains("https://preview.example.invalid/abc") and contains("look at the cart")' <<<"$j")" "true"
expect "no tester: one general draft" "$(lib x_beta_invite_main demo-shop --link https://preview.example.invalid/abc --json | jq -c '.drafts | map(.to)')" '[""]'
expect "text says nothing is sent" "$(lib x_beta_invite_main demo-shop --link https://preview.example.invalid/abc | head -n 1)" "DRAFTS (nothing is sent):"
expect "http link refused" "$(lib x_beta_invite_main demo-shop --link http://x.invalid >/dev/null 2>&1; echo $?)" "2"
expect "link with a space refused" "$(lib x_beta_invite_main demo-shop --link 'https://x.invalid/a b' >/dev/null 2>&1; echo $?)" "2"
expect "needs a link" "$(lib x_beta_invite_main demo-shop >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
