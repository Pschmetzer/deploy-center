#!/bin/bash
# Tests for providers/digitalocean.sh. No network: curl, security and sleep are stand-ins.
# curl answers from tests/fixtures/digitalocean/routes. Run: bash tests/providers/digitalocean.sh
#
# Self-contained until the A1 provider PR lands tests/lib/fake-curl.sh and
# tests/providers/contract.sh; the contract checks below mirror that contract.
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] is in: $2" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
FIX="$PWD/tests/fixtures/digitalocean"
export FIX DEPLOYS_CONFIG="$tmp/config" CALLS="$tmp/calls.log" FAKE_STATE="$tmp/state"
export DIGITALOCEAN_TOKEN="dop_v1_secret123" USER=tester
mkdir -p "$tmp/bin" "$FAKE_STATE"

# curl: the method and URL are logged, the -K config read from stdin (the token goes there), a
# --data-binary @file body kept as body-<n>.json. The answer comes from the routes file, except:
#   GET /v2/apps/<id>   the app from the app pages, with the spec of the last PUT if there was one
#   PUT /v2/apps/<id>   stores the spec and answers {app:{id, spec}} like App Platform does
#   https://logs-store.example.com/*  a pre-signed log URL: must come without a token
# FAKE_STATUS forces a status for every API call.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
m=GET; prev=""; bodyf=""; conf=""; for a in "$@"; do
  [ "$prev" = -X ] && m="$a"; [ "$prev" = --data-binary ] && bodyf="${a#@}"; prev="$a"; done
url="${*: -1}"
case " $* " in *" -K - "*) conf="$(cat)" ;; esac
# A pre-signed log URL comes in the config (url = "..."), not as an argument.
cu="$(sed -n 's/^url = "\(.*\)"$/\1/p' <<<"$conf" | head -n 1)"; [ -z "$cu" ] || url="$cu"
n=$(( $(wc -l < "$CALLS" 2>/dev/null || echo 0) + 1 ))
[ -n "$bodyf" ] && cp "$bodyf" "$FAKE_STATE/body-$n.json"
# Not a case inside $(...): bash 3.2 ends the $( at the first ) of a case pattern.
auth=no; case "$conf" in *Authorization*) auth=yes ;; esac
echo "curl $m $url ARGS[$*] BODY[${bodyf:+body-$n.json}] AUTH[$auth]" >> "$CALLS"
case "$url" in https://logs-store.example.com/*)
  case "$*$conf" in *Authorization*|*dop_v1*) echo "token sent to the log host" >&2; exit 9 ;; esac
  printf 'Step 1/3 : npm ci\nStep 2/3 : npm run build\nbuild complete\n'; exit 0 ;;
esac
case "$conf" in *"Authorization: Bearer "*) ;; *) echo "no token on stdin" >&2; exit 2 ;; esac
if [ -n "${FAKE_VALIDATE:-}" ] && [[ "$url" == */rollback/validate ]]; then printf '%s\n%s' "$(cat "$FIX/error-$FAKE_VALIDATE.json")" "$FAKE_VALIDATE"; exit 0; fi
if [ -n "${FAKE_STATUS:-}" ]; then printf '%s\n%s' "$(cat "$FIX/error-$FAKE_STATUS.json")" "$FAKE_STATUS"; exit 0; fi
path="${url#https://api.digitalocean.com}"
if [[ "$path" =~ ^/v2/apps/([a-z-]+)$ ]]; then
  id="${BASH_REMATCH[1]}"
  if [ "$m" = PUT ]; then
    jq -c '.spec' "$bodyf" > "$FAKE_STATE/spec-$id.json"
    jq -c --arg id "$id" '{app:{id:$id, spec:.spec}}' "$bodyf"; printf '\n200'; exit 0
  fi
  app="$(jq -c --arg id "$id" '.apps[] | select(.id==$id)' "$FIX"/apps-page*.json)"
  [ -n "$app" ] || { printf '%s\n404' '{"id":"not_found","message":"app not found"}'; exit 0; }
  if [ -f "$FAKE_STATE/spec-$id.json" ]; then
    app="$(jq -c --slurpfile s "$FAKE_STATE/spec-$id.json" '.spec = $s[0]' <<<"$app")"; fi
  printf '{"app":%s}\n200' "$app"; exit 0
fi
# The app pages carry the spec of the last PUT too, like the real list does.
if [ "$m" = GET ] && [[ "$path" =~ ^/v2/apps\?page=([0-9]+) ]]; then
  pg="$FIX/apps-page${BASH_REMATCH[1]}.json"; out="$(cat "$pg")"
  for sf in "$FAKE_STATE"/spec-*.json; do
    [ -f "$sf" ] || continue; sid="${sf##*/spec-}"; sid="${sid%.json}"
    out="$(jq -c --arg id "$sid" --slurpfile s "$sf" '.apps |= map(if .id == $id then .spec = $s[0] else . end)' <<<"$out")"
  done
  printf '%s\n200' "$out"; exit 0
fi
while read -r rm glob file status; do
  case "$rm" in ''|'#'*) continue ;; esac
  [ "$rm" = "$m" ] || continue
  # shellcheck disable=SC2053  # matched as a glob on purpose
  [[ "$url" == $glob ]] || continue
  printf '%s\n%s' "$(cat "$FIX/$file")" "${status:-200}"; exit 0
done < "$FIX/routes"
printf '%s\n404' '{"id":"not_found","message":"The resource you were accessing could not be found."}'
CURL
# security: logs what it was asked, and what came on stdin (the token must come there).
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
in=""; [ "${1:-}" = -i ] && in="$(cat)"
echo "security $* STDIN[$in]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
calls() { grep -c -- "$1" "$CALLS" 2>/dev/null || true; }
reset() { : > "$CALLS"; rm -f "${FAKE_STATE:?}"/*; }
last_body() { local f; f="$(grep -o 'BODY\[body-[0-9]*\.json\]' "$CALLS" | tail -n 1 | tr -d '[]' | sed 's/^BODY//')"; cat "$FAKE_STATE/$f"; }

# shellcheck source=../../providers/digitalocean.sh
. ./providers/digitalocean.sh

# --- contract ---
missing=0
for f in meta ready json has off deploy_json status latest cancel rollback logs url set_key doctor; do
  declare -F "digitalocean_$f" >/dev/null || { fail "contract: digitalocean_$f" "not defined"; missing=1; }
done
[ "$missing" = 0 ] && ok "contract: all 14 functions defined"
meta="$(digitalocean_meta)"
expect "meta: shape" "$(echo "$meta" | jq -c '[.id, .label, .keyEnv, .keychain, (.caps | keys)]')" \
  '["digitalocean","DigitalOcean App Platform",["DIGITALOCEAN_TOKEN"],"deploy-center-digitalocean",["cancel","logs","off","preview","rollback","sha"]]'
expect "meta: caps" "$(echo "$meta" | jq -c '[.caps.off, .caps.sha, .caps.cancel, .caps.rollback, .caps.logs, .caps.preview]')" \
  '[true,false,true,true,true,false]'
digitalocean_ready && ok "ready: with a token" || fail "ready" "not ready with DIGITALOCEAN_TOKEN set"
( unset DIGITALOCEAN_TOKEN; digitalocean_ready ) && fail "ready without token" "said ready" || ok "ready: not without a token"

# --- phases: every App Platform phase, and the contract's five only ---
for pair in PENDING_BUILD:queued PENDING_DEPLOY:queued QUEUED:queued UNKNOWN:queued \
            BUILDING:building DEPLOYING:building ACTIVE:ready ERROR:failed \
            CANCELED:canceled SUPERSEDED:canceled; do
  got="$(jq -rn --arg s "${pair%%:*}" "$DIGITALOCEAN_JQ"'$s | phase')"
  expect "phase ${pair%%:*}" "$got" "${pair#*:}"
done
expect "phase: none is null" "$(jq -rn "$DIGITALOCEAN_JQ"'null | phase')" null

# --- the spec merge, on its own: only the flags change ---
spec="$(jq -c '.apps[0].spec' "$FIX/apps-page1.json")"
new="$(echo "$spec" | jq -c "$DIGITALOCEAN_JQ"'push_off')"
expect "merge: auto on before" "$(echo "$spec" | jq "$DIGITALOCEAN_JQ"'auto_on')" true
expect "merge: auto off after" "$(echo "$new" | jq "$DIGITALOCEAN_JQ"'auto_on')" false
expect "merge: every git source false" "$(echo "$new" | jq -c '[(.services, .static_sites, .workers, .jobs)[] | (.github // .gitlab // .bitbucket // empty) | .deploy_on_push]')" \
  '[false,false,false,false]'
expect "merge: a source without the flag gets it, false" "$(echo "$new" | jq -c '.jobs[0].bitbucket')" '{"repo":"me/shop","branch":"main","deploy_on_push":false}'
expect "merge: DOCR image flag off" "$(echo "$new" | jq -c '.workers[0].image.deploy_on_push')" '{"enabled":false}'
strip='del(.. | objects | .deploy_on_push?)'
expect "merge: nothing else changed" "$(echo "$new" | jq -cS "$strip")" "$(echo "$spec" | jq -cS "$strip")"
expect "merge: same keys, same order" "$(echo "$new" | jq -c '[paths | map(tostring) | join(".")] | map(select(test("deploy_on_push") | not))')" \
  "$(echo "$spec" | jq -c '[paths | map(tostring) | join(".")] | map(select(test("deploy_on_push") | not))')"
img="$(jq -c '.apps[1].spec' "$FIX/apps-page2.json")"
expect "merge: an image without the flag is left alone" "$(echo "$img" | jq -c "$DIGITALOCEAN_JQ"'push_off')" "$img"
expect "merge: on puts the old flags back" "$(echo "$new" | jq -cS --argjson o "$spec" "$DIGITALOCEAN_JQ"'push_from($o)')" \
  "$(echo "$spec" | jq -cS '.jobs[0].bitbucket.deploy_on_push = false')"

# --- json ---
reset
out="$(digitalocean_json)"; rc=$?
expect "json: exit 0" "$rc" 0
expect "json: both pages, sorted" "$(echo "$out" | jq -c 'map(.name)')" '["blog","image","Pinned","shop"]'
expect "json: every contract field on every app" "$(echo "$out" | jq -c 'map(keys) | unique')" \
  '[["auto","dashboardUrl","deployable","domain","fetchError","id","lastAt","lastMsg","lastSha","lastState","latestId","latestSha","liveAt","name","paused","phase","ref","repo","url"]]'
expect "json: phases are contract phases" "$(echo "$out" | jq '[.[].phase] - ["queued","building","ready","failed","canceled",null] | length')" 0
shop="$(echo "$out" | jq -c '.[] | select(.name=="shop")')"
expect "json: shop auto, deployable" "$(echo "$shop" | jq -c '[.auto, .deployable, .paused]')" '[true,true,false]'
expect "json: shop repo, ref, domain, urls" "$(echo "$shop" | jq -c '[.repo, .ref, .domain, .url, .dashboardUrl]')" \
  '["me/shop","main","shop.example.com","https://shop.example.com","https://cloud.digitalocean.com/apps/app-shop"]'
expect "json: shop newest deploy building, live commit" "$(echo "$shop" | jq -c '[.phase, .lastState, .lastAt, .lastSha, .lastMsg]')" \
  '["building","BUILDING",1793610000,"2222222aaaa","commit 2222222 pushed to github.com/me/shop"]'
blog="$(echo "$out" | jq -c '.[] | select(.name=="blog")')"
expect "json: blog off already, last one failed" "$(echo "$blog" | jq -c '[.auto, .deployable, .phase, .ref, .domain]')" \
  '[false,true,"failed","trunk","blog-xyz.ondigitalocean.app"]'
expect "json: pinned app is paused, not deployable" "$(echo "$out" | jq -c '.[] | select(.name=="Pinned") | [.auto, .paused, .deployable, .phase]')" \
  '[true,true,false,"queued"]'
expect "json: image app: no repo, no deploys" "$(echo "$out" | jq -c '.[] | select(.name=="image") | [.auto, .repo, .phase, .url]')" \
  '[false,null,null,null]'
expect "json: token never in curl arguments" "$(calls dop_v1_secret123)" 0

# --- off: GET, flip, PUT the whole spec; the old spec saved ---
reset
out="$(digitalocean_off shop 2>&1)"; rc=$?
expect "off shop: exit 0" "$rc" 0
has "off shop: said" "$out" "shop no longer deploys on push"
expect "off shop: one PUT" "$(calls 'curl PUT .*/v2/apps/app-shop ')" 1
put="$(last_body)"
expect "off shop: PUT body keeps the source versions" "$(echo "$put" | jq -c '[keys, .update_all_source_versions]')" '[["spec","update_all_source_versions"],false]'
expect "off shop: PUT spec is the merge of the GET spec" "$(echo "$put" | jq -cS .spec)" "$(echo "$spec" | jq -cS "$DIGITALOCEAN_JQ"'push_off')"
expect "off shop: nothing but flags changed" "$(echo "$put" | jq -cS ".spec | $strip")" "$(echo "$spec" | jq -cS "$strip")"
expect "off shop: body never an argument" "$(grep 'PUT' "$CALLS" | grep -c '"deploy_on_push"')" 0
bk="$DEPLOYS_CONFIG/do-specs/app-shop.json"
expect "off shop: backup is the old spec" "$(jq -cS . "$bk")" "$(echo "$spec" | jq -cS .)"
expect "off shop: backup is private" "$(stat -c %a "$bk" 2>/dev/null || stat -f %Lp "$bk")" 600
expect "off shop: json says off now" "$(digitalocean_json | jq -c '.[] | select(.name=="shop") | [.auto, .deployable]')" '[false,true]'
: > "$CALLS"
out="$(digitalocean_off shop 2>&1)"
has "off again: nothing to do" "$out" "already does not deploy on push"
expect "off again: no PUT" "$(calls 'curl PUT')" 0
expect "off again: backup kept" "$(jq -cS . "$bk")" "$(echo "$spec" | jq -cS .)"
# on: the flags come back from the backup.
: > "$CALLS"
out="$(digitalocean_on shop 2>&1)"; rc=$?
expect "on shop: exit 0" "$rc" 0
expect "on shop: the saved spec is set aside" "$([ -e "$bk" ] && echo there || echo aside):$([ -e "$bk.restored" ] && echo kept)" "aside:kept"
expect "on shop: spec as before (bitbucket flag stays explicit false)" "$(last_body | jq -cS .spec)" \
  "$(echo "$spec" | jq -cS '.jobs[0].bitbucket.deploy_on_push = false')"
expect "on shop: auto again" "$(digitalocean_json | jq -c '.[] | select(.name=="shop") | .auto')" true
reset
out="$(digitalocean_off blog 2>&1)"
has "off blog: already off" "$out" "already does not deploy on push"
expect "off blog: no PUT, no backup" "$(calls 'curl PUT'):$([ -e "$DEPLOYS_CONFIG/do-specs/app-blog.json" ] && echo yes || echo no)" "0:no"
out="$(digitalocean_on blog 2>&1)"; rc=$?
expect "on blog without backup: refused" "$rc" 1
has "on blog: points to the dashboard" "$out" "cloud.digitalocean.com/apps/app-blog/settings"

# --- two apps with one name: refused, never picked at random ---
out="$( digitalocean_apps() { echo '[{"id":"a-1","spec":{"name":"twin"}},{"id":"a-2","spec":{"name":"twin"}},{"id":"a-3","spec":{"name":"solo"}}]'; }
        digitalocean_id_of twin 2>&1 )"; rc=$?
expect "twin names: refused with the ids" "$rc:$(grep -c 'Several DigitalOcean apps match "twin"; use the app id: a-1 a-2' <<< "$out")" "1:1"
out="$( digitalocean_apps() { echo '[{"id":"a-1","spec":{"name":"twin"}},{"id":"a-3","spec":{"name":"solo"}}]'; }; digitalocean_id_of solo )"
expect "one match: its id" "$out" "a-3"

# --- deploy ---
reset
out="$(digitalocean_deploy_json shop 2>&1)"; rc=$?
expect "deploy shop: exit 0" "$rc" 0
expect "deploy shop: the new deployment" "$(echo "$out" | jq -c '[.id, .phase, .state, .url]')" '["d-shop-new","queued","PENDING_BUILD","https://shop.example.com"]'
expect "deploy shop: one POST, no forced build" "$(calls 'curl POST .*/v2/apps/app-shop/deployments ')" 1
expect "deploy shop: body" "$(last_body)" '{"force_build":false}'
reset
out="$(digitalocean_deploy_json shop --no-cache 2>&1)"; rc=$?
expect "deploy --no-cache: exit 0" "$rc" 0
expect "deploy --no-cache: forced build" "$(last_body)" '{"force_build":true}'
out="$(digitalocean_deploy_json shop --sha abc123 2>&1)"; rc=$?
expect "deploy --sha: refused" "$rc" 1
has "deploy --sha: says why" "$out" "cannot deploy a given commit"
out="$(digitalocean_deploy_json shop --preview 2>&1)"; rc=$?
expect "deploy --preview: refused" "$rc" 1
out="$(digitalocean_deploy_json Pinned 2>&1)"; rc=$?
expect "deploy pinned: refused" "$rc" 1
has "deploy pinned: says why" "$out" "pinned to a rollback"

# --- status, latest, cancel, rollback, url, has ---
reset
expect "status" "$(digitalocean_status_json shop d-shop-3 | jq -c '[.id, .phase, .sha, .progress, .dashboardUrl]')" \
  '["d-shop-3","building","3333333cccc","1/4","https://cloud.digitalocean.com/apps/app-shop/deployments/d-shop-3"]'
expect "status: the contract line" "$(digitalocean_status shop d-shop-3 | cut -f1,2)" "d-shop-3	building"
expect "status: the failed step" "$(digitalocean_status_json shop d-shop-x | jq -c '[.phase, .error]')" '["failed","Build failed: npm exited 1"]'
out="$(digitalocean_status d-shop-3 2>&1)"; rc=$?
expect "status: needs the app" "$rc" 1
expect "latest" "$(digitalocean_latest_json shop | jq -c '[.id, .phase]')" '["d-shop-3","building"]'
expect "latest: the contract line" "$(digitalocean_latest shop | cut -f1,2)" "d-shop-3	building"
expect "latest: none" "$(digitalocean_latest_json image)" null
expect "latest: none, as the contract line" "$(digitalocean_latest image)" "none		none"
expect "has: gives the id" "$(digitalocean_has shop)" "app-shop"
out="$(digitalocean_cancel shop d-shop-3)"
expect "cancel: posted" "$(calls 'curl POST .*/v2/apps/app-shop/deployments/d-shop-3/cancel')" 1
has "cancel: said" "$out" "canceled"
reset
out="$(digitalocean_rollback shop 2>&1)"; rc=$?
expect "rollback: exit 0" "$rc" 0
has "rollback: to the one live before, skipping the failed one" "$out" "rolling back to deployment d-shop-1"
has "rollback: warnings shown" "$out" "missing an image digest"
expect "rollback: validated, then rolled back, unpinned" "$(calls 'rollback/validate'):$(last_body)" '1:{"deployment_id":"d-shop-1","skip_pin":true}'
expect "rollback: the id is the rollback's own deployment" "$(digitalocean_rollback shop 2>/dev/null | jq -r .id)" "d-shop-rb"
cp -R "$FIX" "$tmp/fixrb"; echo '{}' > "$tmp/fixrb/deployment-rollback.json"
expect "R36: without a deployment in the answer there is no id (not the old target)" "$(FIX="$tmp/fixrb" digitalocean_rollback shop 2>/dev/null | jq -r .id)" "null"
reset
out="$(FAKE_VALIDATE=401 digitalocean_rollback shop 2>&1)"; rc=$?
expect "rollback: an expired token is an auth error, not \"no earlier deployment\"" "$rc:$(grep -c 'token is wrong or expired' <<< "$out"):$(grep -c 'no earlier deployment' <<< "$out"):$(calls 'rollback/validate')" "1:1:0:1"
reset
out="$(FAKE_VALIDATE=422 digitalocean_rollback shop 2>&1)"; rc=$?
has "rollback: a 422 on validate tries the next candidate, then says none fits" "$out" "no earlier deployment that can be rolled back to"
expect "rollback: the candidate was asked" "$(( $(calls 'rollback/validate') >= 1 ))" 1
expect "url" "$(digitalocean_url shop)" https://shop.example.com
expect "url: default ingress" "$(digitalocean_url blog)" https://blog-xyz.ondigitalocean.app
expect "url --dashboard" "$(digitalocean_url shop --dashboard)" https://cloud.digitalocean.com/apps/app-shop
expect "has: by name gives the id" "$(digitalocean_has blog)" app-blog
digitalocean_has app-shop >/dev/null && ok "has: by id" || fail "has: by id" "not found"
digitalocean_has shop.example.com >/dev/null && ok "has: by domain" || fail "has: by domain" "not found"
digitalocean_has nope >/dev/null && fail "has: nope" "found" || ok "has: unknown app"

# --- logs: follow the historic URLs, without the token ---
reset
cli() { DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" DIGITALOCEAN_TOKEN=x /bin/bash ./deploys "$@" 2>&1 </dev/null; }
cli providers enable digitalocean >/dev/null
out="$(cli logs digitalocean:shop --runtime)"; rc=$?
expect "logs --runtime: refused where the provider has no runtime log" "$rc:$(echo "$out" | grep -c 'no runtime log')" "1:1"
reset
out="$(cli logs digitalocean:shop --component web)"; rc=$?
expect "deploys logs --component: only that component's log is read" "$rc:$(calls 'components/.*/logs'):$(calls 'components/web/logs')" "0:1:1"
out="$(cli logs digitalocean:shop --component 'we b')"; expect "deploys logs --component: a bad name is refused" "$?" 2
reset
out="$(digitalocean_logs shop 2>&1)"; rc=$?
expect "logs: exit 0" "$rc" 0
has "logs: component header" "$out" "== web (deployment d-shop-3) =="
has "logs: the archived log" "$out" "build complete"
has "logs: no archive yet" "$out" "== api (deployment d-shop-3) ==
(no build log archived yet"
expect "logs: BUILD logs asked for every component (web, api, docs, queue, migrate)" "$(calls 'components/.*/logs?type=BUILD&follow=false')" 5
expect "logs: log host got no token" "$(grep 'logs-store.example.com' "$CALLS" | grep -c 'AUTH\[no\]')" 1
reset
out="$(digitalocean_logs shop --id d-shop-3 --component web 2>&1)"
expect "logs --component: only that one" "$(calls 'components/.*/logs')" 1

reset
out="$(digitalocean_logs shop --id d-shop-3 --component web --type run 2>&1)"; rc=$?
expect "logs --type run: exit 0, RUN asked for" "$rc:$(calls 'components/web/logs?type=RUN&follow=false')" "0:1"
out="$(digitalocean_logs shop --id d-shop-3 --component api --type deploy 2>&1)"
expect "logs --type deploy: DEPLOY asked for" "$(calls 'components/api/logs?type=DEPLOY&follow=false')" 1
out="$(digitalocean_logs shop --type nonsense 2>&1)"; rc=$?
expect "logs --type nonsense: refused" "$rc" 1

# --- 401: a wrong token is an error with a reason, never an empty list ---
reset
out="$(FAKE_STATUS=401 digitalocean_json 2>&1)"; rc=$?
expect "401: json exit 1" "$rc" 1
has "401: says the token is wrong" "$out" "the DigitalOcean token is wrong or expired: check DIGITALOCEAN_TOKEN"
has "401: DigitalOcean's message" "$out" "Unable to authenticate you"
expect "401: not retried" "$(calls 'curl GET')" 1
reset
out="$(FAKE_STATUS=401 digitalocean_off shop 2>&1)"; rc=$?
expect "401: off exit 1, no PUT" "$rc:$(calls 'curl PUT')" "1:0"
out="$(FAKE_STATUS=401 digitalocean_doctor)"
expect "doctor 401" "$(echo "$out" | jq -c '[.key, .tokenOk, (.error | test("401"))]')" '["env",false,true]'
expect "doctor ok" "$(digitalocean_doctor | jq -c '[.provider, .key, .tokenOk, .apps]')" '["digitalocean","env",true,4]'
out="$( unset DIGITALOCEAN_TOKEN; digitalocean_doctor )"
expect "doctor: no token" "$(echo "$out" | jq -c '[.key, .tokenOk]')" '["missing",false]'

# --- set_key: checked with GET /v2/account first, saved only when it works, never as an argument ---
reset
out="$(echo "bad-token" | FAKE_STATUS=401 digitalocean_set_key 2>&1)"; rc=$?
expect "set-key 401: exit 1" "$rc" 1
has "set-key 401: nothing saved" "$out" "nothing was saved"
expect "set-key 401: keychain untouched" "$(calls '^security')" 0
reset
out="$( unset DIGITALOCEAN_TOKEN; echo "dop_v1_good" | digitalocean_set_key 2>&1 )"; rc=$?
expect "set-key: exit 0" "$rc" 0
expect "set-key: checked with /v2/apps" "$(calls 'curl GET https://api.digitalocean.com/v2/apps?per_page=1')" 1
expect "set-key: saved via stdin" "$(grep -c 'security -i STDIN\[add-generic-password -U -a tester -s deploy-center-digitalocean -w "dop_v1_good"\]' "$CALLS")" 1
expect "set-key: token never an argument" "$(grep -- 'dop_v1_good' "$CALLS" | grep -vc 'STDIN\[')" 0
out="$(printf '' | digitalocean_set_key 2>&1)"; rc=$?
expect "set-key: empty refused" "$rc" 1

# --- PRV-130: with deploys' http_call, reads go through it; a body never does (env values) ---
# shellcheck source=../fixtures/http/stub.sh
. tests/fixtures/http/stub.sh
reset
( http_stub; digitalocean_call GET /v2/account >/dev/null 2>"$tmp/err" )
has "PRV-130: a read through http_call" "$(cat "$CALLS")" "http_call DigitalOcean GET https://api.digitalocean.com/v2/account auth[bearer] fix[set]"
hasnt "PRV-130: the token is not in curl's arguments" "$(grep '^curl' "$CALLS")" "dop_v1_secret123"
reset
( http_stub; digitalocean_call POST /v2/apps/x/deployments '{"force_build":false}' >/dev/null 2>&1 )
expect "PRV-130: a call with a body goes through http_call, the body in a file" "$(calls '^http_call'):$(grep -c 'BODY\[body-' "$CALLS")" "1:1"
reset
( http_stub; DIGITALOCEAN_HEADERS="$tmp/h" digitalocean_call GET /v2/account >/dev/null 2>&1 )
expect "PRV-130: the doctor's header read goes through http_call too" "$(calls '^http_call')" 1
has "FEA-078: the doctor's read keeps the headers (-D)" "$(cat "$CALLS")" "-D $tmp/h"
reset
out="$( http_stub; FAKE_STATUS=401 digitalocean_call GET /v2/account 2>&1 >/dev/null )"; rc=$?
expect "PRV-130: a 401 returns 1" "$rc" 1
hasnt "PRV-130: no Error: prefix" "$out" "Error:"

# --- history: the last deployments as a table (deploys history) ---
reset
out="$(table() { cat; }; digitalocean_history app-shop 4 2>&1)"
expect "history: header" "$(echo "$out" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK')"
expect "history: n asked as per_page" "$(calls 'deployments?page=1&per_page=4')" 1
expect "history: a running build has no TOOK" "$(echo "$out" | sed -n 2p)" "$(printf '2026-11-02 09:00\tBUILDING\t-\tmanual\t-')"
expect "history: active, commit of the component, took" "$(echo "$out" | sed -n 3p | cut -f2-5)" "$(printf 'ACTIVE\t2222222\tdeploy_on_push\t200s')"
expect "history: commit from the cause, an offset time read as UTC" "$(echo "$out" | sed -n 4p)" "$(printf '2026-10-31 10:00\tERROR\t3333333\t-\t42s')"
expect "history: a static site's commit, no updated_at" "$(echo "$out" | sed -n 5p | cut -f2-5)" "$(printf 'SUPERSEDED\t1111111\tmanual\t-')"
hasnt "history: no repository path from the cause" "$out" "github.com"
( digitalocean_history app-shop 0 ) >/dev/null 2>&1; expect "history: 0 is refused" "$?" 1
reset; ( table() { cat; }; digitalocean_history app-shop 500 >/dev/null 2>&1 )
expect "history: more than 100 is asked as 100" "$(calls 'deployments?page=1&per_page=100')" 1

echo
[ "$fails" = 0 ] && echo "All DigitalOcean provider tests passed." || { echo "$fails failed."; exit 1; }
