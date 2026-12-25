#!/bin/bash
# `deploys ignore` with a reason and an end (--for, --until). No network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
export DEPLOYS_NOW=1796000000   # 2026-11-30 00:53 UTC
d() { ./deploys "$@" 2>&1; }
list() { jq -c . "$DEPLOYS_CONFIG/ignored.json"; }

d ignore web >/dev/null
d ignore api "moving to the new host" --for 7d >/dev/null
d ignore --until 2026-12-24 docs >/dev/null
expect "three names, the file everything reads stays a list" "$(list)" '["api","docs","web"]'
expect "--list --json is unchanged" "$(d ignore --list --json)" '["api","docs","web"]'
expect "--list: date, rest and reason" "$(d ignore --list | sed -n 1p)" "api  since 2026-11-30, until 2026-12-07 00:53 (7 days left): moving to the new host"
expect "--list: a date alone" "$(d ignore --list | sed -n 2p)" "docs  since 2026-11-30, until 2026-12-24 00:00 (23 days left)"
expect "--list: without either, the name alone" "$(d ignore --list | sed -n 3p)" "web"
expect "why: says until when and why" "$(d why api --offline --json | jq -r '.. | objects | select(.check? == "ignore") | .says')" \
  "left out of changed and deploy-changed until 2026-12-07 00:53 (deploys ignore): moving to the new host"

export DEPLOYS_NOW=$((1796000000 + 8 * 86400))
expect "after its end a name is counted again" "$(d ignore --list --json)" '["docs","web"]'
expect "and its note is gone" "$(jq -c 'keys' "$DEPLOYS_CONFIG/ignore-notes.json")" '["docs"]'

d ignore docs >/dev/null
expect "ignored again without an end: for good" "$(jq -c . "$DEPLOYS_CONFIG/ignore-notes.json"):$(d ignore --list | head -n 1)" '{}:docs'
d ignore web "old" >/dev/null; d ignore web --undo >/dev/null
expect "--undo drops the note too" "$(list):$(jq -c . "$DEPLOYS_CONFIG/ignore-notes.json")" '["docs"]:{}'

before="$(list)"
for bad in "--for 0d" "--for soon" "--until 2020-01-01" "--until 2026-02-30" "--for 1d --until 2026-12-30" "--undo --for 1d" "one two"; do
  # shellcheck disable=SC2086  # the words are the arguments
  d ignore api $bad >/dev/null; rc=$?; expect "refused, nothing changed: $bad" "$([ "$rc" != 0 ] && echo refused):$(list)" "refused:$before"
done

[ "$fails" = 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
