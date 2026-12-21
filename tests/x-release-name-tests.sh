#!/bin/bash
# deploys release-name: names from a seed and from a made-up journal.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOW=1800000000
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

a="$(lib x_release_name_main abc1234)"; b="$(lib x_release_name_main abc1234)"; c="$(lib x_release_name_main abc1235)"
expect "same seed, same name" "$a" "$b"
expect "two words" "$(wc -w <<<"$a" | tr -d ' ')" "2"
[ "$a" != "$c" ] && echo "ok   other seed, other name" || { echo "FAIL other seed"; fails=$((fails+1)); }
expect "json" "$(lib x_release_name_main abc1234 --json | jq -r .name)" "$a"
export DEPLOYS_JOURNAL="$tmp/j.jsonl"; jf="$DEPLOYS_JOURNAL"
printf '%s\n' '{"at":"2027-01-15T07:59:00Z","platform":"vercel","name":"demo-shop","result":"ok","sha":"abc1234","prs":[{"n":1,"title":"feat: a"}]}' > "$jf"
expect "list names the journal's deploy" "$(lib x_release_name_main --json | jq -c '[.releases[] | [.project, .name]]')" "[[\"demo-shop\",\"$a\"]]"
expect "bad option" "$(lib x_release_name_main --nope >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
