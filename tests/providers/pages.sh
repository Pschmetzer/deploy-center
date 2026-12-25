#!/bin/bash
# Paged lists have no page limit: a host that repeats a page (ignores the page, offset or cursor) ends the
# read with a reason, never with a silent partial list. Many pages are read to the end. No network.
# Run: bash tests/providers/pages.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" USER=tester
page100() { jq -nc --arg p "$1" '[range(0;100) | {id:("\($p)-\(.)"), name:("n\(.)"), cursor:("c\($p)"), service:{id:("\($p)-\(.)"), name:("n\(.)")}}]'; }

# --- Koyeb: offset ignored -> the same page twice ---
# shellcheck source=../../providers/koyeb.sh
. ./providers/koyeb.sh
koyeb_call() { jq -nc '{services: [range(0;100) | {id:("s\(.)"), name:"n"}]}'; }
out="$(koyeb_services 2>&1 >/dev/null)"
has "koyeb: a repeated page is a reason" "$out" "repeats a page"
koyeb_call() { case "$2" in *offset=100*) jq -nc '{services: [range(0;100) | {id:("t\(.)"), name:"n"}]}' ;; *offset=*) jq -nc '{services: []}' ;; *) jq -nc '{services: [range(0;100) | {id:("s\(.)"), name:"n"}]}' ;; esac; }
expect "koyeb: a second page is read" "$(koyeb_services 2>&1 | jq '.services | length')" "200"
# 30 full pages (more than the old limit of 20)
koyeb_call() { local o="${2##*offset=}"; case "$2" in *offset=*) [ "$o" -lt 3000 ] || { echo '{"services":[]}'; return; } ;; *) o=0 ;; esac; jq -nc --argjson o "$o" '{services: [range(0;100) | {id:("s\($o + .)"), name:"n"}]}'; }
expect "koyeb: 30 pages are read to the end (no page limit)" "$(koyeb_services 2>&1 | jq '.services | length')" "3000"

# --- Netlify: page ignored ---
# shellcheck source=../../providers/netlify.sh
. ./providers/netlify.sh
netlify_call() { page100 a; }
out="$(netlify_sites 2>&1 >/dev/null)"
has "netlify: a repeated page is a reason" "$out" "repeats page"
netlify_call() { local pg="${2##*page=}"; if [ "$pg" -le 30 ]; then page100 "p$pg"; else echo '[]'; fi; }
expect "netlify: 30 pages are read to the end" "$(netlify_sites 2>&1 | jq 'length')" "3000"

# The account slug limits the list to that team's sites; a bad slug is refused before a call
netlify_call() { echo "call $2" >> "$tmp/nlcalls"; echo '[]'; }
: > "$tmp/nlcalls"; DEPLOYS_NETLIFY_ACCOUNT=my-team netlify_sites >/dev/null 2>&1
expect "netlify: DEPLOYS_NETLIFY_ACCOUNT lists one team's sites" "$(cat "$tmp/nlcalls")" "call /my-team/sites?per_page=100&page=1"
: > "$tmp/nlcalls"; out="$(DEPLOYS_NETLIFY_ACCOUNT='a/b' netlify_sites 2>&1)"
has "netlify: a bad account slug is refused" "$out" "not an account slug"
expect "netlify: a bad account slug makes no call" "$(wc -c < "$tmp/nlcalls" | tr -d ' ')" "0"

# --- DigitalOcean: page ignored, more than 50 pages, an answer that is no list ---
# shellcheck source=../../providers/digitalocean.sh
. ./providers/digitalocean.sh
digitalocean_call() { jq -nc '{apps:[{id:"a"},{id:"b"}], links:{pages:{next:"x"}}}'; }
out="$(digitalocean_apps 2>&1 >/dev/null)"; rc=$?
has "digitalocean: a repeated page is a reason" "$rc $out" "1 DigitalOcean: the list of apps repeats page 1"
digitalocean_call() { local pg="${2#*page=}"; pg="${pg%%&*}"; jq -nc --argjson p "$pg" '{apps:[{id:"a\($p)"}], links:{pages:(if $p < 60 then {next:"x"} else {} end)}}'; }
expect "digitalocean: 60 pages are read to the end" "$(digitalocean_apps 2>&1 | jq 'length')" "60"
digitalocean_call() { echo '[1]'; }
has "digitalocean: an answer without apps is a reason" "$(digitalocean_apps 2>&1)" "page 1 of the apps is not a list"
digitalocean_call() { echo '{}'; }
expect "digitalocean: no apps is an empty list" "$(digitalocean_apps 2>&1)" "[]"
digitalocean_call() { echo "HTTP 500" >&2; return 1; }
expect "digitalocean: a failed page fails the list" "$(digitalocean_apps 2>/dev/null; echo "rc $?")" "rc 1"

# --- Render: cursor repeated ---
# shellcheck source=../../providers/render.sh
. ./providers/render.sh
render_call() { page100 a | jq -c 'map(.cursor = "same")'; }
out="$(render_services 2>&1 >/dev/null)"
has "render: a repeated cursor is a reason" "$out" "repeats a page"

# --- Northflank: cursor repeated ---
# shellcheck source=../../providers/northflank.sh
. ./providers/northflank.sh
northflank_call() { printf '{"data":{"projects":[{"id":"a"}]},"pagination":{"hasNextPage":true,"cursor":"abc"}}'; }
out="$(northflank_pages /projects projects 2>&1 >/dev/null)"
has "northflank: a repeated cursor is a reason" "$out" "repeats a cursor"

# --- Firebase: page token repeated ---
# shellcheck source=../../providers/firebase.sh
. ./providers/firebase.sh
firebase_project() { echo proj; }
firebase_call() { printf '{"sites":[{"name":"projects/proj/sites/a"}],"nextPageToken":"tok1"}'; }
out="$(firebase_sites 2>&1 >/dev/null)"
has "firebase: a repeated page token is a reason" "$out" "repeats a page token"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all ok"
