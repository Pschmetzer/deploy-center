#!/bin/bash
# deploys twin-check: made-up compare answers; no network.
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

api="$(jq -nc '{files:[{filename:"app/api/carts/[id]/route.ts",status:"added",patch:"+  return json({ discountCents: 0, name: x })"},
  {filename:"src/legacy.ts",status:"modified",patch:"-  oldField: 1,\n+  oldField: 2,"}]}')"
web="$(jq -nc '{files:[{filename:"src/Cart.tsx",status:"modified",patch:"+const r = await fetch(`/api/carts/${id}`)\n+show(r.discountCents, r.name, r.oldField)"}]}')"
r="$(lib twin_from "$web" "$api" false)"
expect "the new route and field, nothing plain or old" "$(jq -c '[[.routes[].name], [.fields[].name]]' <<<"$r")" '[["/api/carts/[id]"],["discountCents"]]'
expect "nothing waits on the backend" "$(lib twin_from "$web" '{"files":[]}' false | jq -c '[.routes, .fields]')" '[[],[]]'
expect "one repository: the frontend diff is not its own backend" "$(jq -nc --argjson a "$api" --argjson w "$web" '{files: ($a.files + $w.files)}' | { read -r both; lib twin_from "$both" "$both" true; } | jq -c '[.fields[].name]')" '["discountCents"]'
id="$(jq -nc '{files:[{filename:"api/r.js",status:"modified",patch:"+router.get(\"/:id\", show)\n+router.get(\"/:org/settings.json\", cfg)"}]}')"
some="$(jq -nc '{files:[{filename:"src/a.ts",status:"modified",patch:"+import x from \"./y\"\n+fetch(\"/about\")"}]}')"
expect "a route that is only a placeholder raises no alarm" "$(lib twin_from "$some" "$id" false | jq -c '.routes')" '[]'
org="$(jq -nc '{files:[{filename:"src/b.ts",status:"modified",patch:"+fetch(`/${org}/settings.json?v=1`)"}]}')"
expect "a leading placeholder: the whole path inside a string" "$(lib twin_from "$org" "$id" false | jq -c '[.routes[].name]')" '["/:org/settings.json"]'
exit "$fails"
