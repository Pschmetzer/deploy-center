#!/bin/bash
# deploys copies: made-up data in a temporary folder.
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
for n in shop docs; do
  mkdir -p "$tmp/$n/lib"; git -C "$tmp/$n" init -q
  printf 'a\nb\nc\nd\n' > "$tmp/$n/lib/auth.ts"; printf 'x\n' > "$tmp/$n/lib/same.ts"; printf 'own %s\n' "$n" > "$tmp/$n/lib/page.ts"
done
printf 'a\nb\nc\nfixed\n' > "$tmp/shop/lib/auth.ts"
for n in shop docs; do git -C "$tmp/$n" add -A; done
GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' git -C "$tmp/docs" commit -qm a
GIT_COMMITTER_DATE='2026-02-01T00:00:00Z' git -C "$tmp/shop" commit -qm a
r="$(lib x_copies_main "$tmp/shop" "$tmp/docs" --json)"
expect "only the real copy, newest first" "$(jq -c '[.identical, [.drifted[] | [.path, .similarity, [.folders[].folder]]]]' <<<"$r")" '[1,[["lib/auth.ts",75,["shop","docs"]]]]'
rc=0; lib x_copies_main "$tmp/shop" >/dev/null 2>&1 || rc=$?
expect "two folders at least" "$rc" 2
exit "$fails"
