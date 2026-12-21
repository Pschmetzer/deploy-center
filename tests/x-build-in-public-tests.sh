#!/bin/bash
# deploys build-in-public: a draft from a made-up journal; it only prints.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOW=1800000000 DEPLOYS_JOURNAL="$tmp/j.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
printf '%s\n' '{"at":"2027-01-15T07:59:00Z","platform":"vercel","name":"demo-shop","result":"ok","sha":"abc1234","prs":[{"n":1,"title":"feat(cart): saved carts"},{"n":2,"title":"fix: wrong total"},{"n":3,"title":"chore: tidy"}]}' \
  '{"at":"2026-11-01T07:59:00Z","platform":"vercel","name":"demo-shop","result":"ok","sha":"old","prs":[{"n":9,"title":"feat: too old"}]}' > "$DEPLOYS_JOURNAL"
expect "draft lines" "$(lib x_build_in_public_main demo-shop --json | jq -r .draft | paste -sd'|' -)" "This week on demo-shop: 3 changes went live.|- Fixed: wrong total|- New: saved carts|- tidy"
expect "old deploys left out" "$(lib x_build_in_public_main --json | jq -r '.draft | contains("too old")')" "false"
expect "says it sends nothing" "$(lib x_build_in_public_main | head -n 1)" "DRAFT (nothing is posted or sent):"
expect "nothing to say" "$(lib x_build_in_public_main nobody --json | jq -c .draft)" "null"
exit "$fails"
