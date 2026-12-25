#!/bin/bash
# deploys bundles, openapi-check and preview-label: rules on made-up answers; nothing is built.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export TZ=UTC
export DEPLOYS_LIB=1; . ./deploys; set +e
now="$(jq -n '"2026-12-11T10:00:00Z" | fromdateiso8601')"   # a Friday
p() { jq -nc --arg n "$1" --argjson new "$2" --argjson old "$3" --arg r "$4" --arg ph "${5:-live}" --argjson now "$now" '{platform:"vercel", name:$n, pendingCommits:2, headAt:($now - $new * 60), oldestPendingAt:($now - $old * 60 | todate), phase:$ph, risk:(if $r == "" then null else {level:$r, reasons:["migration"]} end)}'; }
list="$( { p a 60 90 green; p b 5 20 green; p c 5 600 green; p d 60 90 red; p e 60 90 green failed; p f 60 90 yellow; p g 60 90 ""; p h 60 90 green building; } | jq -sc .)"
b() { bundles_from "$1" "$2" 16 <<<"$list" | jq -r '[.projects[] | "\(.project[7:])=\(.bundle)"] | join(" ")'; }
expect "bundles: by day" "$(b "$now" 1800)" "a=now b=collecting c=now d=preview e=preview f=now g=preview h=collecting"
expect "bundles: Friday evening" "$(b $((now + 7 * 3600)) 1800)" "a=now b=now c=now d=morning e=preview f=morning g=preview h=collecting"
expect "bundles: --wait 0 collects nothing" "$(b "$now" 0 | tr ' ' '\n' | grep -c collecting)" 1
printf '#!/bin/bash\ncase "$*" in *changed*) cat "%s/list" ;; *deploy*) echo "$*" >> "%s/started"; echo "{\\"url\\":\\"shop-x.example.app\\"}" ;; esac\n' "$tmp" "$tmp" > "$tmp/self"; chmod +x "$tmp/self"
SELF="$tmp/self"; echo "$list" > "$tmp/list"; json=0
has "bundles: the command" "$( ( x_bundles_main --late 24 ) )" "deploys deploy vercel:d --preview"; expect "bundles: nothing was started" "$(cat "$tmp/started" 2>/dev/null)" ""
echo '[]' > "$tmp/list"; expect "bundles: nothing waits" "$( ( x_bundles_main ) )" "Nothing waits."

cat > "$tmp/old.json" <<'J'
{"openapi":"3.0.0","components":{"schemas":{"Order":{"type":"object","properties":{"id":{},"price":{},"lines":{"type":"array","items":{"$ref":"#/components/schemas/Line"}}}},"Line":{"properties":{"sku":{},"order":{"$ref":"#/components/schemas/Order"}}}}},
"paths":{"/orders/{id}":{"get":{"parameters":[{"name":"id","in":"path","required":true}],"responses":{"200":{"content":{"application/json":{"schema":{"$ref":"#/components/schemas/Order"}}}}}},"delete":{"responses":{"204":{}}}},"/carts":{"get":{"responses":{"200":{}}}}}}
J
jq '.components.schemas.Order.properties |= del(.price) | del(.components.schemas.Line.properties.sku) | del(.paths["/carts"]) | .paths["/orders/{orderId}"] = .paths["/orders/{id}"] | del(.paths["/orders/{id}"])
  | .paths["/orders/{orderId}"].delete.parameters = [{name:"reason", in:"query", required:true}] | .paths["/new"] = {get:{responses:{}}}' "$tmp/old.json" > "$tmp/new.json"
d="$(openapi_diff "$tmp/old.json" "$tmp/new.json")"
expect "openapi: gone, and a renamed path parameter is not" "$(jq -c '[.gone, .added]' <<<"$d")" '[["GET /carts"],1]'
expect "openapi: a new required parameter" "$(jq -c '[.need[] | [.endpoint, .what]]' <<<"$d")" '[["DELETE /orders/{id}","query parameter reason"]]'
expect "openapi: fields gone from an answer, through \$ref and lists" "$(jq -c '[.fields[].what] | map(select(test("order") | not))' <<<"$d")" '["lines[].sku","price"]'
expect "openapi: the same document" "$(openapi_diff "$tmp/old.json" "$tmp/old.json" | jq .breaking)" 0
mkdir "$tmp/web"; echo 'fetch("/carts")' > "$tmp/web/a.ts"; cp "$tmp/old.json" "$tmp/api.json"
( x_openapi_check_main "$tmp/api.json" --save ) >/dev/null; ( x_openapi_check_main "$tmp/api.json" ) >/dev/null; expect "openapi: saved, unchanged" "$?" 0
cp "$tmp/new.json" "$tmp/api.json"; out="$( ( x_openapi_check_main "$tmp/api.json" --used-in "$tmp/web" ) )"; expect "openapi: exit 1" "$?" 1
has "openapi: where it is still used" "$out" "GET /carts: a.ts"
echo 'openapi: 3.0.0' > "$tmp/y.yaml"; has "openapi: YAML is said" "$( ( x_openapi_check_main "$tmp/y.yaml" ) 2>&1)" "YAML is not read"

prs_fetch_query() { echo '{"search":{"nodes":[{"number":4,"title":"New page","headRefName":"x","headRefOid":"aaaaaaa1","isCrossRepository":false,"repository":{"nameWithOwner":"acme/shop"}},{"number":5,"title":"From a fork","headRefName":"y","headRefOid":"bbbbbbb1","isCrossRepository":true,"repository":{"nameWithOwner":"acme/shop"}}]}}'; }
x_all_json() { echo '[{"platform":"vercel","name":"shop","repo":"Acme/shop"},{"platform":"vercel","name":"docs","repo":"acme/docs"}]'; }
gh() { echo "$*" >> "$tmp/gh"; }
expect "preview-label: only your own repo's branches" "$( json=1; x_preview_label_main | jq -c 'map([.project, .pr])')" '[["vercel:shop",4]]'
expect "preview-label: nothing starts without --yes" "$(cat "$tmp/started" 2>/dev/null)" ""
has "preview-label: with --yes" "$( ( x_preview_label_main --yes --comment ) )" "a preview of aaaaaaa started: https://shop-x.example.app"
expect "preview-label: a preview of that commit, never production" "$(cat "$tmp/started")" "--json deploy vercel:shop --preview --sha aaaaaaa1 --yes"
has "preview-label: the address in the pull request" "$(cat "$tmp/gh")" "repos/acme/shop/issues/4/comments"
( x_preview_label_main --yes ) >/dev/null; expect "preview-label: the same commit once" "$(wc -l < "$tmp/started" | tr -d ' ')" 1
: > "$CONFIG_DIR/readonly"; ( x_preview_label_main --yes ) >/dev/null 2>&1; expect "preview-label: refused in observer mode" "$([ "$?" != 0 ] && echo refused)" refused
rm -f "$CONFIG_DIR/readonly"
x_all_json() { echo '[{"platform":"render","name":"api","id":"srv-1"},{"platform":"render","name":"job","id":"srv-2"}]'; }
( x_own_hook_main api ) >/dev/null
trig='[{"kind":"render-build","where":"srv-1","detail":"trigger deploy_hook, x"},{"kind":"render-build","where":"srv-1","detail":"trigger new_commit, x"},{"kind":"render-build","where":"srv-2","detail":"trigger deploy_hook, x"},{"kind":"unchecked","where":"srv-1","detail":"d"}]'
expect "own-hook: only that service's hook builds are left out" "$(own_hooks_out <<<"$trig" | jq -c 'map("\(.where) \(.detail)")')" '["srv-1 trigger new_commit, x","srv-2 trigger deploy_hook, x","srv-1 d"]'
( x_own_hook_main nope ) >/dev/null 2>&1; expect "own-hook: an unknown service" "$?" 1
( x_own_hook_main api --off ) >/dev/null; expect "own-hook: --off" "$(own_hooks_out <<<"$trig" | jq length)" 4
echo '[' > "$CONFIG_DIR/own-hooks.json"; expect "own-hook: a damaged file hides nothing" "$(own_hooks_out <<<"$trig" | jq length)" 4
gh() { case "$2" in repos/acme/shop) echo main ;; *compare/main...abc*) echo "$behind" ;; esac; }
behind=12; expect "deploy --ref: a stale branch is said" "$(ref_behind_note acme/shop abc feature-x)" "Note: feature-x is 12 commit(s) behind main; they are not in what goes live."
behind=0; expect "deploy --ref: up to date says nothing" "$(ref_behind_note acme/shop abc feature-x)" ""
gh() { return 1; }; ref_behind_note acme/shop abc feature-x; expect "deploy --ref: no answer never stops it" "$?" 0
[ "$fails" = 0 ]
