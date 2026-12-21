#!/bin/bash
# deploys stale-flags: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid   # a machine without a global git identity
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
mkdir -p "$tmp/shop"; git -C "$tmp/shop" init -q
printf 'FEATURE_NEW_CART=true\nAPI_URL=x\n' > "$tmp/shop/.env.example"
printf '{\n  "darkMode": false,\n  "title": "x"\n}\n' > "$tmp/shop/flags.json"
mkdir -p "$tmp/shop/.github"; printf '  multiple: true\n' > "$tmp/shop/.github/feature.yml"
git -C "$tmp/shop" add -A; GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' git -C "$tmp/shop" commit -qm a
printf 'ENABLE_CHAT: false,\n' > "$tmp/shop/config.ts"; git -C "$tmp/shop" add -A; git -C "$tmp/shop" commit -qm b
expect "old switches only" "$(lib x_stale_flags_main "$tmp/shop" --json | jq -c '[.flags[] | [.name, .value]]')" '[["FEATURE_NEW_CART","true"],["darkMode","false"]]'
expect "all with --days 0" "$(lib x_stale_flags_main "$tmp/shop" --days 0 --json | jq '.flags | length')" 3
exit "$fails"
