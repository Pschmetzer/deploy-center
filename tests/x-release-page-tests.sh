#!/bin/bash
# deploys release-page: a page from a made-up journal; HTML is escaped; nothing leaves the Mac.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: [$3] not in output"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOW=1800000000 DEPLOYS_JOURNAL="$tmp/j.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
printf '%s\n' '{"at":"2027-01-15T07:59:00Z","platform":"vercel","name":"demo-shop","result":"ok","sha":"abc1234","prs":[{"n":1,"title":"feat: new <b>cart</b>"},{"n":2,"title":"fix: totals"}]}' \
  '{"at":"2027-01-14T07:59:00Z","platform":"vercel","name":"demo-api","result":"ok","sha":"def5678","prs":[{"n":3,"title":"other project"}]}' > "$DEPLOYS_JOURNAL"
out="$(lib x_release_page_main demo-shop)"
has "title and PR" "$out" "<li>fix: totals</li>"
has "html escaped" "$out" "feat: new &lt;b&gt;cart&lt;/b&gt;"
case "$out" in *"other project"*|*abc1234*) echo "FAIL other project or SHA leaked"; fails=$((fails+1)) ;; *) echo "ok   only this project, no SHA" ;; esac
lib x_release_page_main demo-shop --out "$tmp/page.html" >/dev/null
expect "file written" "$(grep -c '<li>' "$tmp/page.html")" "2"
expect "json" "$(lib x_release_page_main demo-shop --json | jq -c '[.deploys, .prs]')" "[1,2]"
has "empty project" "$(lib x_release_page_main nobody)" "Nothing new"
expect "needs a project" "$(lib x_release_page_main >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
