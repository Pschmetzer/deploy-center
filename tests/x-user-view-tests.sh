#!/bin/bash
# deploys user-view: commit subjects in, at most three sentences out.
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
one="$(printf '%s\n' 'feat(cart): Save carts for later' 'chore: tidy' 'docs: readme' 'Bump left-pad from 1 to 2' | lib x_user_view_main --json)"
expect "one visible, three hidden" "$(jq -c '[.sentences, .visible, .hidden]' <<<"$one")" '[["You can now save carts for later."],1,3]'
many="$(printf '%s\n' 'feat: add a' 'feat: add b' 'fix: crash on c' 'fix: crash on d' 'perf: faster e' | lib x_user_view_main --json)"
expect "three sentences at most" "$(jq -c '[(.sentences | length), .sentences[2]]' <<<"$many")" '[3,"And 3 more small changes."]'
expect "only invisible" "$(printf 'ci: x\ntest: y\n' | lib x_user_view_main)" "$(printf 'Nothing your users will notice.\n(0 visible, 2 hidden)')"
root="$PWD"; git init -q "$tmp/r"; git -C "$tmp/r" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m 'chore: a'; git -C "$tmp/r" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m 'fix: b'
expect "a range from a made-up repo" "$(cd "$tmp/r" && ( DEPLOYS_LIB=1 . "$root/deploys"; x_user_view_main --range HEAD~1..HEAD --json ) | jq -c .sentences)" '["Fixed: b."]'
expect "a bad range" "$(lib x_user_view_main --range '--output=x' >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
