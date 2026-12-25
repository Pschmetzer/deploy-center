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
# --shots: the last two pictures of shot-diff, inside the file (made-up bytes stand in for the PNGs).
d="$DEPLOYS_CONFIG/shots/vercel-demo-shop"; mkdir -p "$d"
page() { lib x_release_page_main demo-shop --shots --out "$tmp/s.html" "$@" 2>&1; }
srcs() { grep -o 'base64,[^"]*' "$tmp/s.html" | cut -c8- | while read -r b; do printf '%s ' "$(printf '%s' "$b" | base64 --decode)"; done; }
has "no picture yet is said" "$(page)" "No two different pictures"
printf one > "$d/live.png"; printf one > "$d/saved.png"
has "two equal pictures are not a change" "$(page)" "No two different pictures"
printf two > "$d/live.png"; printf two > "$d/saved.png"; printf one > "$d/previous.png"
page >/dev/null; expect "the previous and the live picture" "$(srcs)" "one two "
has "captions" "$(cat "$tmp/s.html")" "<figcaption>Before, "
printf three > "$d/preview.png"
page >/dev/null; expect "live and the preview" "$(srcs)" "two three "
expect "json says pictures" "$(page --json | jq -c '[.pictures, .project]')" '[true,"demo-shop"]'
page >/dev/null; expect "the list is still there" "$(grep -c '<li>' "$tmp/s.html")" "2"
mkdir -p "$DEPLOYS_CONFIG/shots/netlify-demo-shop"
has "two platforms" "$(page)" "name it <platform>:demo-shop"
expect "platform:name picks one" "$(lib x_release_page_main vercel:demo-shop --shots --out "$tmp/s.html" --json | jq -r .project)" "demo-shop"
expect "--shots needs --out" "$(lib x_release_page_main demo-shop --shots >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
