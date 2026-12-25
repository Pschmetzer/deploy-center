#!/bin/bash
# deploys prune (lib/x-prune.sh) and the providers' preview lists: made-up deployments, stand-in calls. No network.
. "$(dirname "$0")/lib.sh"
set +e
. lib/x-prune.sh

T=1000000000; day=86400
mk() { jq -nc --argjson n "$T" --argjson d "$day" '[[1,false],[100,false],[200,true],[300,false],[400,false]] | map({id:"d\(.[0])", createdAt:($n - .[0] * $d), url:"u", branch:"b", protected:.[1]}) + [{id:"undated", createdAt:null, protected:false}]'; }
p="$(prune_pick "$(mk)" "$T" 90 2)"
expect "pick: old, beyond the newest ones, oldest first; in use and undated stay" "$(jq -c '[.delete[].id]' <<<"$p")" '["d400","d300"]'
expect "pick: in use is counted" "$(jq .protected <<<"$p")" 1
expect "pick: --keep above the count deletes nothing" "$(prune_pick "$(mk)" "$T" 90 99 | jq '.delete | length')" 0

die() { echo "Error: $*" >&2; exit 1; }
die_usage() { echo "Error: $*" >&2; exit 2; }
require_write() { [ -z "${RO:-}" ] || die "read only"; }
resolve() { PLAT=fake; PNAME="$1"; PID=p1; }
meta_str() { echo Fake; }
journal_cli() { echo "$*" >> "$tmp/journal"; }
fake_previews() { mk; }
fake_preview_delete() { echo "$2" >> "$tmp/deleted"; case "$2" in d300) return 3 ;; d400) return "${FAIL400:-0}" ;; esac; }
export DEPLOYS_NOW="$T" DEPLOYS_TESTING=1
o="$( (x_prune_main shop --keep 2) 2>&1)"; rc=$?
expect "without --yes: exit 0" "$rc" 0
has "without --yes: says nothing was deleted" "$o" "Nothing was deleted"
[ ! -e "$tmp/deleted" ] && ok "without --yes: nothing called" || fail "without --yes" "deleted"
o="$( (x_prune_main shop --keep 2 --yes) 2>&1)"; rc=$?
expect "--yes: exit 0" "$rc" 0
expect "--yes: oldest first" "$(tr '\n' ' ' < "$tmp/deleted")" "d400 d300 "
has "--yes: the one with your domain is kept" "$o" "1 deleted, 1 kept, 0 failed"
has "--yes: journaled" "$(cat "$tmp/journal")" "Deleted 1 old preview"
: > "$tmp/deleted"; o="$( (x_prune_main shop --keep 2 --max 1 --yes) 2>&1)"
expect "--max: one call" "$(wc -l < "$tmp/deleted" | tr -d ' ')" 1
has "--max: says what is left" "$o" "1 more are left"
FAIL400=1; o="$( (x_prune_main shop --keep 2 --yes) 2>&1)"; rc=$?
expect "a failed delete exits 1" "$rc" 1
( RO=1 x_prune_main shop --yes ) >/dev/null 2>&1; expect "read-only is refused" "$?" 1
( x_prune_main shop --older-than soon ) >/dev/null 2>&1; expect "an odd age exits 2" "$?" 2

# The providers' lists.
(
  . providers/netlify.sh 2>/dev/null
  netlify_call() { case "$2" in
    */deploys*) echo '[{"id":"a1","context":"production","state":"ready","created_at":"2026-01-01T00:00:00Z"},{"id":"pub","context":"deploy-preview","state":"ready","created_at":"2026-01-02T00:00:00Z"},{"id":"b2","context":"branch-deploy","state":"ready","branch":"staging","created_at":"2026-01-03T00:00:00Z"},{"id":"b1","context":"branch-deploy","state":"ready","branch":"staging","created_at":"2026-01-02T00:00:00Z"},{"id":"c1","context":"deploy-preview","state":"building","created_at":"2026-01-02T00:00:00Z"}]' ;;
    *) echo '{"published_deploy":{"id":"pub"}}' ;; esac; }
  netlify_previews 00000000-0000-0000-0000-000000000001 | jq -c 'map([.id, .protected])'
) > "$tmp/n.json"
expect "netlify: no production, published or running one; the newest of a branch is in use" "$(cat "$tmp/n.json")" '[["b2",true],["b1",false]]'
(
  . providers/vercel.sh 2>/dev/null
  vercel_call() { case "$1" in
    /v6/*) echo '{"deployments":[{"uid":"prod","target":"production","state":"READY","created":1000},{"uid":"pre","target":null,"state":"READY","created":2000},{"uid":"run","target":null,"state":"BUILDING","created":3000}],"pagination":{"next":null}}' ;;
    */aliases) echo '{"aliases":[{"alias":"staging.example.com"}]}' ;; esac; }
  vercel_previews p1 | jq -c 'map(.id)'; vercel_preview_delete p1 dpl_1; echo "$?"
) > "$tmp/v.json"
expect "vercel: finished previews only; one with a domain of yours is left (3)" "$(tr '\n' ' ' < "$tmp/v.json")" '["pre"] 3 '
(
  . providers/cloudflare.sh 2>/dev/null
  cf_proj() { echo /accounts/a/pages/projects/p; }
  cf_call() { echo '[{"id":"x1","environment":"preview","created_on":"2026-01-01T00:00:00Z","latest_stage":{"name":"deploy","status":"success"},"aliases":["https://main.example.pages.dev"]},{"id":"x2","environment":"preview","created_on":"2026-01-01T00:00:00Z","latest_stage":{"name":"deploy","status":"success"},"aliases":null}]'; }
  cloudflare_previews p | jq -c 'map([.id, .protected])'
) > "$tmp/c.json"
expect "cloudflare: an aliased preview is in use" "$(cat "$tmp/c.json")" '[["x1",true],["x2",false]]'

exit "$fails"
