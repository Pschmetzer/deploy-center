#!/bin/bash
# Tests for providers/coolify.sh. No network: curl, security and sleep are stand-ins.
# curl answers from tests/fixtures/coolify/routes. Run: bash tests/providers/coolify.sh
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
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] should not be in: $2" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
FIX="$PWD/tests/fixtures/coolify"
export FIX DEPLOYS_CONFIG="$tmp/config" CALLS="$tmp/calls.log" FAKE_STATE="$tmp/state"
export COOLIFY_URL="https://coolify.example.com/" COOLIFY_TOKEN="tok-secret-123" USER=tester
mkdir -p "$tmp/bin" "$FAKE_STATE"

# curl: the method, URL and body are logged, the -K config read from stdin (the token goes
# there), the answer comes from the routes file. FAKE_STATUS forces a status for every call.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
m=GET; prev=""; data=""; for a in "$@"; do
  [ "$prev" = -X ] && m="$a"; [ "$prev" = --data ] && data="$a"
  # A body goes in as a file of its own (--data-binary @file), never as --data in the process list.
  [ "$prev" = --data-binary ] && data="$(cat "${a#@}" 2>/dev/null)"; prev="$a"; done
url="${*: -1}"
case " $* " in *" -K - "*) conf="$(cat)" ;; *) conf="" ;; esac
echo "curl $m $url ARGS[$*] DATA[$data]" >> "$CALLS"
case "$url" in
  */api/health) ;;
  *) case "$conf" in *"Authorization: Bearer "*) ;; *) echo "no token on stdin" >&2; exit 2 ;; esac ;;
esac
if [ -n "${FAKE_STATUS:-}" ]; then printf '%s\n%s' "$(cat "$FIX/error-$FAKE_STATUS.json")" "$FAKE_STATUS"; exit 0; fi
while read -r rm glob dglob file status when sets; do
  case "$rm" in ''|'#'*) continue ;; esac
  [ "$rm" = "$m" ] || continue
  # shellcheck disable=SC2053  # matched as a glob on purpose
  [[ "$url" == $glob ]] || continue
  # shellcheck disable=SC2053  # matched as a glob on purpose
  [ "$dglob" = - ] || [[ "$data" == $dglob ]] || continue
  case "$when" in -|'') ;; '!'*) [ -f "$FAKE_STATE/${when#!}" ] && continue ;; *) [ -f "$FAKE_STATE/$when" ] || continue ;; esac
  case "$sets" in -|'') ;; *) touch "$FAKE_STATE/$sets" ;; esac
  printf '%s\n%s' "$(cat "$FIX/$file")" "${status:-200}"; exit 0
done < "$FIX/routes"
printf '%s\n404' '{"message":"Not found."}'
CURL
# security: logs what it was asked, and what came on stdin (the token must come there).
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $* STDIN[$(cat)]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\n[ -z "${HANG_SLEEP:-}" ] || { : > "$HANG_SLEEP"; /bin/sleep 30; }\n[ -n "${SLEEP_STARTS:-}" ] && touch "$FAKE_STATE/started"\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
calls() { grep -c -- "$1" "$CALLS" 2>/dev/null || true; }
reset() { : > "$CALLS"; rm -f "${FAKE_STATE:?}"/*; rm -f "$DEPLOYS_CONFIG/coolify-off.json"; }

# shellcheck source=../../providers/coolify.sh
. ./providers/coolify.sh

# --- contract ---
missing=0
for f in meta ready json has off deploy_json status latest cancel rollback logs url set_key doctor; do
  declare -F "coolify_$f" >/dev/null || { fail "contract: coolify_$f" "not defined"; missing=1; }
done
[ "$missing" = 0 ] && ok "contract: all 14 functions defined"
meta="$(coolify_meta)"
expect "meta: shape" "$(echo "$meta" | jq -c '[.id, .label, .keyEnv, .keychain, (.caps | keys)]')" \
  '["coolify","Coolify",["COOLIFY_TOKEN"],"deploy-center-coolify",["cancel","logs","off","preview","rollback","sha"]]'
expect "meta: caps" "$(echo "$meta" | jq -c '[.caps.off, .caps.sha, .caps.cancel, .caps.rollback, .caps.logs, .caps.preview]')" \
  '[true,true,true,true,true,false]'
coolify_ready && ok "ready: with a URL and a token" || fail "ready" "not ready"
( unset COOLIFY_TOKEN; coolify_ready ) && fail "ready without token" "said ready" || ok "ready: not without a token"
( unset COOLIFY_URL; coolify_ready ) && fail "ready without URL" "said ready" || ok "ready: not without an instance"

# --- instance URL: env, or the config file; trailing / and /api/v1 are dropped ---
expect "base: env, trailing slash dropped" "$(coolify_base)" https://coolify.example.com
expect "base: /api/v1 dropped" "$(COOLIFY_URL=https://c.example.com/api/v1 coolify_base)" https://c.example.com
expect "base: scheme added" "$(COOLIFY_URL=c.example.com coolify_base)" https://c.example.com
mkdir -p "$DEPLOYS_CONFIG"; echo '{"url":"http://10.0.0.5:8000"}' > "$DEPLOYS_CONFIG/coolify.json"
expect "base: from coolify.json" "$( unset COOLIFY_URL; coolify_base )" http://10.0.0.5:8000
rm -f "$DEPLOYS_CONFIG/coolify.json"
out="$( unset COOLIFY_URL; coolify_base 2>&1 )"; rc=$?
expect "base: none is an error" "$rc" 1
has "base: says how" "$out" "deploys coolify set-url"

# --- phases ---
for pair in queued:queued in_progress:building finished:ready failed:failed cancelled-by-user:canceled some-new-state:null; do
  got="$(jq -rn --arg s "${pair%%:*}" --arg base x "$COOLIFY_JQ"'$s | phase')"
  [ "$got" = "${pair#*:}" ] || fail "phase ${pair%%:*}" "expected ${pair#*:}, got $got"
done
ok "phase: every Coolify status maps to queued|building|ready|failed|canceled, an unknown one to null"

# --- json ---
reset
out="$(coolify_json 2>"$tmp/err")"; rc=$?
expect "json: exit 0 (one app's deployments failing is not fatal)" "$rc" 0
expect "json: sorted names" "$(echo "$out" | jq -c 'map(.name)')" '["api","blog","cache","shop"]'
expect "json: every contract field on every app" "$(echo "$out" | jq -c 'map(keys) | unique')" \
  '[["auto","dashboardUrl","deployable","domain","fetchError","id","lastAt","lastMsg","lastSha","lastState","latestId","latestSha","liveAt","name","paused","phase","ref","repo","url"]]'
expect "json: phases are contract phases" "$(echo "$out" | jq '[.[].phase] - ["queued","building","ready","failed","canceled",null] | length')" 0
shop="$(echo "$out" | jq -c '.[] | select(.name=="shop")')"
expect "json: shop auto on, deployable" "$(echo "$shop" | jq -c '[.id, .auto, .deployable, .paused]')" '["app-shop",true,true,false]'
expect "json: shop repo, ref, domain, url" "$(echo "$shop" | jq -c '[.repo, .ref, .domain, .url]')" \
  '["me/shop","main","shop.example.com","https://shop.example.com"]'
expect "json: dashboard is the app page" "$(echo "$shop" | jq -r .dashboardUrl)" \
  "https://coolify.example.com/project/p-1/environment/e-1/application/app-shop"
expect "json: a PR preview is not the last deploy" "$(echo "$shop" | jq -c '[.lastState, .phase, .lastAt]')" '["in_progress","building",1793613600]'
expect "json: the commit is what is live" "$(echo "$shop" | jq -c '[.lastSha[0:7], .lastMsg]')" '["2222222","feat: cart"]'
blog="$(echo "$out" | jq -c '.[] | select(.name=="blog")')"
expect "json: blog: auto off, github URL, no scheme in fqdn" "$(echo "$blog" | jq -c '[.auto, .repo, .ref, .domain, .url]')" \
  '[false,"me/blog","trunk","blog.example.com","https://blog.example.com"]'
expect "json: blog failed, +00:00 time read" "$(echo "$blog" | jq -c '[.phase, .lastAt, .lastSha[0:7]]')" '["failed",1793692800,"4444444"]'
api="$(echo "$out" | jq -c '.[] | select(.name=="api")')"
expect "json: non-GitHub repo: auto, but no repo to compare" "$(echo "$api" | jq -c '[.auto, .repo, .deployable]')" '[true,null,false]'
has "json: a failed deployment read is a fetchError" "$(echo "$api" | jq -r .fetchError)" "HTTP 500"
expect "json: the 500 read was retried" "$(calls 'curl GET .*/deployments/applications/app-api')" 3
cache="$(echo "$out" | jq -c '.[] | select(.name=="cache")')"
expect "json: image app: no auto, no repo, no ref, canceled" "$(echo "$cache" | jq -c '[.auto, .repo, .ref, .domain, .phase, .lastSha]')" \
  '[false,null,null,null,"canceled",null]'
expect "json: token never in curl arguments" "$(grep -c 'ARGS\[.*tok-secret-123' "$CALLS")" 0
expect "json: URL is the instance's api/v1" "$(calls 'curl GET https://coolify.example.com/api/v1/applications ')" 1

# --- off: remembers what it found, verifies, mentions previews ---
reset
out="$(coolify_off shop 2>&1)"; rc=$?
expect "off shop: exit 0" "$rc" 0
expect "off shop: one PATCH" "$(grep -c 'curl PATCH .*/applications/app-shop .*DATA\[{"is_auto_deploy_enabled":false}\]' "$CALLS")" 1
expect "off shop: read back" "$(calls 'curl GET .*/applications/app-shop ')" 2
has "off shop: done" "$out" "no longer deploys on push"
has "off shop: previews still build" "$out" "PR preview deployments are on"
of="$DEPLOYS_CONFIG/coolify-off.json"
expect "off shop: prior values remembered" "$(jq -c '."app-shop" | [.auto, .previews, (.offAt|type)]' "$of")" '[true,true,"number"]'
expect "off shop: state file is private" "$(stat -c %a "$of" 2>/dev/null || stat -f %Lp "$of")" 600
expect "json: shop auto off now" "$(coolify_json 2>/dev/null | jq -c '.[] | select(.name=="shop") | .auto')" false
# A second off must not overwrite what was there before the first.
out="$(coolify_off shop 2>&1)"
has "off again: already off" "$out" "already does not deploy on push"
expect "off again: prior still true" "$(jq '."app-shop".auto' "$of")" true
# --previews: both off, no note.
reset
out="$(coolify_off shop --previews 2>&1)"; rc=$?
expect "off --previews: exit 0" "$rc" 0
expect "off --previews: both in the PATCH" "$(grep -c 'DATA\[{"is_auto_deploy_enabled":false,"is_preview_deployments_enabled":false}\]' "$CALLS")" 1
hasnt "off --previews: no note" "$out" "PR preview deployments are on"
# --all --previews (either order) passes --previews on to every application.
for order in "--all --previews" "--previews --all"; do
  reset
  read -ra args <<< "$order"
  out="$(coolify_off "${args[@]}" 2>&1)"
  expect "off $order: shop's previews are switched off too" "$(grep -c 'curl PATCH .*/applications/app-shop .*DATA\[{"is_auto_deploy_enabled":false,"is_preview_deployments_enabled":false}\]' "$CALLS")" 1
  hasnt "off $order: no note that previews still build" "$out" "PR preview deployments are on"
done
# blog was off already: no PATCH.
reset
out="$(coolify_off blog 2>&1)"
expect "off blog: no PATCH when already off" "$(calls 'curl PATCH')" 0
expect "off blog: prior false remembered" "$(jq '."app-blog".auto' "$of")" false
# A PATCH that Coolify takes but does not apply is an error.
reset
out="$(coolify_off api 2>&1)"; rc=$?
expect "off api: not applied -> exit 1" "$rc" 1
has "off api: says so" "$out" "still has Auto Deploy on"
# PRV-117: and leaves no record behind that a later `on` would "put back".
expect "off api: nothing written down" "$(jq 'has("app-api")' "$of" 2>/dev/null || echo false)" false
# on: back to what it was.
reset
coolify_off shop >/dev/null 2>&1
out="$(coolify_on shop 2>&1)"
expect "on: restores auto and previews" "$(grep -c 'curl PATCH .*DATA\[{"is_auto_deploy_enabled":true,"is_preview_deployments_enabled":true}\]' "$CALLS")" 1
expect "on: record dropped" "$(jq 'has("app-shop")' "$of")" false

# --- deploy ---
reset
out="$(coolify_deploy_json shop 2>&1)"; rc=$?
expect "deploy shop: exit 0" "$rc" 0
expect "deploy shop: the new deployment" "$(echo "$out" | jq -c '[.id, .phase, .state]')" '["dep-new","queued","queued"]'
expect "deploy shop: dashboard link" "$(echo "$out" | jq -r .dashboardUrl)" \
  "https://coolify.example.com/project/p-1/environment/e-1/application/app-shop/deployment/dep-new"
expect "deploy shop: one POST, no PATCH" "$(calls 'curl POST .*/deploy?uuid=app-shop')|$(calls 'curl PATCH')" "1|0"
# With a sha: pin, deploy, put back — in that order.
reset
out="$(SLEEP_STARTS=1 coolify_deploy_json shop --sha abc1234 2>&1)"; rc=$?
expect "deploy --sha: exit 0" "$rc" 0
expect "deploy --sha: pin, deploy, restore" "$(grep -oE 'curl (PATCH|POST) [^ ]+|DATA\[[^]]*\]' "$CALLS" | grep -vE 'DATA\[\]' | tr '\n' ' ')" \
  'curl PATCH https://coolify.example.com/api/v1/applications/app-shop DATA[{"git_commit_sha":"abc1234"}] curl POST https://coolify.example.com/api/v1/deploy?uuid=app-shop curl PATCH https://coolify.example.com/api/v1/applications/app-shop DATA[{"git_commit_sha":"HEAD"}] '
# The pin stays until the deployment has left "queued" (the worker reads it when the job starts).
reset
out="$(SLEEP_STARTS=1 coolify_deploy_json shop --sha abc1234 2>&1)"; rc=$?
expect "deploy --sha: deployment polled, pin put back after it" "$(grep -oE 'curl (GET|PATCH|POST) [^ ]+' "$CALLS" | grep -E 'deploy|PATCH' | sed 's#https://coolify.example.com/api/v1/##' | tr '\n' ' ')" \
  'curl PATCH applications/app-shop curl POST deploy?uuid=app-shop curl GET deployments/dep-new curl GET deployments/dep-new curl PATCH applications/app-shop curl GET deployments/dep-new '
reset
out="$(COOLIFY_PIN_WAIT=4 coolify_deploy_json shop --sha abc1234 2>&1)"; rc=$?
expect "deploy --sha: still queued after the wait: exit 0" "$rc" 0
has "deploy --sha: still queued: warns how to unpin" "$out" "deploys coolify unpin"
expect "deploy --sha: still queued: the pin and its record stay" "$(calls 'curl PATCH')|$(jq -r '.["app-shop"].before' "$(coolify_pins_file)")" "1|HEAD"
rm -f "$(coolify_pins_file)"
# A POST without an answer may be queued: the pin stays and it says so.
reset
curl() { case "$*" in *"/deploy?uuid="*) cat >/dev/null; echo "Operation timed out" >&2; return 28 ;; *) command curl "$@" ;; esac; }
out="$(coolify_deploy_json shop --sha abc1234 2>&1)"; rc=$?
unset -f curl
expect "deploy --sha: POST timed out: exit 1" "$rc" 1
has "deploy --sha: POST timed out: may have started" "$out" "may have started anyway"
expect "deploy --sha: POST timed out: not unpinned" "$(calls 'curl PATCH')" 1
rm -f "$(coolify_pins_file)"
# Ctrl-C (or a kill) while the pin is on: the commit is put back before the run ends.
reset
set -m; HANG_SLEEP="$tmp/hung" bash -c '. ./providers/coolify.sh; coolify_deploy_json shop --sha abc1234' >/dev/null 2>&1 </dev/null & pid=$!; set +m
for _ in $(seq 100); do [ -f "$tmp/hung" ] && break; /bin/sleep 0.1; done
kill -TERM -- "-$pid"; wait "$pid"; rc=$?
expect "deploy --sha: killed while pinned: the commit is put back" "$rc|$(calls 'curl PATCH')|$(grep 'curl PATCH' "$CALLS" | tail -n 1 | grep -c 'DATA\[{"git_commit_sha":"HEAD"}\]')|$(jq -c length "$(coolify_pins_file)")" "130|2|1|0"
# The pin is written down before it is made and removed when the commit is back: none is left after a pinned deploy.
expect "deploy --sha: no pin record is left after the commit is put back" "$(jq -c 'length' "$(coolify_pins_file)")" 0
# A killed deploy leaves the record: the doctor names the application, `coolify unpin` puts the commit back.
echo '{"app-shop":{"app":"shop","before":"HEAD","sha":"abc1234","at":1}}' > "$(coolify_pins_file)"
expect "doctor: an application left pinned is named" "$(coolify_doctor | jq -c '.pinnedOpen')" '["shop"]'
reset
out="$(coolify_cli_unpin 2>&1)"
has "unpin: says the application is back" "$out" "shop is back on HEAD"
expect "unpin: the commit is put back with a PATCH" "$(grep -c 'curl PATCH .*applications/app-shop' "$CALLS")" 1
expect "unpin: the record is gone" "$(jq -c 'length' "$(coolify_pins_file)")" 0
expect "unpin: nothing left pinned says so" "$(coolify_cli_unpin 2>&1)" "Coolify: no application is left pinned."
# A failed unpin exits non-zero and keeps the record; a damaged file is moved aside, not read as "nothing pinned".
echo '{"app-shop":{"app":"shop","before":"HEAD","sha":"abc1234","at":1}}' > "$(coolify_pins_file)"
reset
out="$(FAKE_STATUS=500 coolify_cli_unpin 2>&1)"; rc=$?
expect "unpin: a failed PATCH exits non-zero and keeps the record" "$rc:$(jq -c 'length' "$(coolify_pins_file)")" "1:1"
has "unpin: a failed PATCH says how many are still pinned" "$out" "1 application(s) are still pinned"
echo 'not json {' > "$(coolify_pins_file)"
out="$(coolify_pins_file 2>&1)"
has "pins: a damaged file is reported" "$out" "was not valid JSON"
expect "pins: a damaged file is kept aside and an empty list started" "$(ls "$(coolify_config_dir)"/coolify-pins.json.broken.* 2>/dev/null | wc -l | tr -d ' '):$(jq -c . "$(coolify_pins_file)")" "1:{}"
rm -f "$(coolify_config_dir)"/coolify-pins.json.broken.*
# The pin's own traps give the caller's back: INT, TERM and HUP are what they were before the call.
trap 'echo caller-term' TERM; trap 'echo caller-hup' HUP   # not INT: a suite started with & has INT ignored, which cannot be trapped
want="$(x="$(trap -p TERM HUP)"; echo "${x//$'\n'/ }")"   # HUP too can be ignored from the start (nohup): then it is not trapped, and must not be afterwards either
coolify_deploy_json shop --sha abc1234 >/dev/null 2>&1 </dev/null
expect "deploy --sha: the caller's TERM and HUP traps are still there" "$(x="$(trap -p TERM HUP)"; echo "${x//$'\n'/ }")" "$want"
case "$want" in *caller-term*) ;; *) echo "FAIL the TERM trap was not set"; fails=$((fails+1));; esac
trap - TERM HUP
out="$(coolify_deploy_json shop --sha 'abc;rm' 2>&1)"; rc=$?
expect "deploy --sha: not a sha refused" "$rc" 1
reset
out="$(coolify_deploy_json cache --sha abc1234 2>&1)"; rc=$?
expect "deploy --sha on an image app: refused" "$rc" 1
has "deploy --sha on an image app: says why" "$out" "does not build from git"
expect "deploy --sha on an image app: nothing changed" "$(calls 'curl PATCH')" 0
out="$(coolify_deploy_json cache 2>&1)"; rc=$?
expect "deploy not queued: exit 1" "$rc" 1
has "deploy not queued: Coolify's reason" "$out" "Unauthorized to deploy this application"
reset
out="$(coolify_deploy_json shop --no-cache 2>&1)"; rc=$?
expect "deploy --no-cache: exit 0" "$rc" 0
expect "deploy --no-cache: force=true on the deploy call" "$(calls 'curl POST .*/deploy?uuid=app-shop&force=true')" 1
out="$(coolify_deploy_json shop --preview 2>&1)"; rc=$?
expect "deploy --preview: refused" "$rc" 1

# --- status, latest, cancel, rollback, logs, url, has ---
reset
expect "status" "$(coolify_status_json dep-shop-3 | jq -c '[.id, .phase, .sha[0:7], .msg]')" '["dep-shop-3","building","3333333","feat: checkout"]'
expect "status: app and deployment" "$(coolify_status_json shop dep-shop-3 | jq -r .id)" dep-shop-3
expect "status: the contract line" "$(coolify_status shop dep-shop-3 | cut -f1,2)" "dep-shop-3	building"
expect "latest: skips the PR preview" "$(coolify_latest_json shop | jq -r .id)" dep-shop-3
u=abcdefghij0123456789klmn   # the shape of a Coolify uuid
cp tests/fixtures/coolify/routes "$tmp/routes"; ufix="$tmp/ufix"; cp -R tests/fixtures/coolify "$ufix"
printf 'GET */api/v1/deployments/applications/%s?* - deployments-shop.json 200 - -\n' "$u" | cat - "$tmp/routes" > "$ufix/routes"
: > "$CALLS"; got="$(FIX="$ufix" coolify_latest "$u" | cut -f1)"
expect "latest by uuid: its deployments, without listing every application" "$got|$(calls 'curl GET .*/api/v1/applications ')" "dep-shop-3|0"
: > "$CALLS"; (coolify_latest zzzzzzzzzzzzzzzzzzzzzzzz) >/dev/null 2>&1; rc=$?
expect "latest: nothing under a uuid-shaped name, the list is asked" "$rc|$(calls 'curl GET .*/api/v1/applications ')" "1|1"
expect "latest: the contract line" "$(coolify_latest shop | cut -f1,2)" "dep-shop-3	building"
expect "has: gives the id" "$(coolify_has shop)" "app-shop"
expect "latest: HEAD is no sha" "$(coolify_latest_json cache | jq -c '[.id, .phase, .sha]')" '["dep-cache-1","canceled",null]'
out="$(coolify_cancel shop dep-shop-3)"
expect "cancel: posted" "$(calls 'curl POST .*/deployments/dep-shop-3/cancel')" 1
has "cancel: said" "$out" "canceled"
out="$(coolify_cancel blog dep-blog-4 2>&1)"; rc=$?
expect "cancel finished: exit 1" "$rc" 1
has "cancel finished: Coolify's reason" "$out" "Current status: finished"
reset
expect "rollback target: the finished deployment of the commit before the live one" \
  "$(coolify_rollback_target shop | jq -c '[.id, .sha[0:7], .createdAt, .wasLive, .liveId]')" '["dep-shop-1","1111111",1793354400,true,"dep-shop-2"]'
expect "rollback target: reads only" "$(calls 'curl POST')" 0
reset
out="$(coolify_rollback shop 2>&1)"; rc=$?
expect "rollback: exit 0" "$rc" 0
expect "rollback: to the commit before the live one" "$(grep -c 'curl POST .*/applications/app-shop/rollback .*DATA\[{"commit":"1111111111111111111111111111111111111111"}\]' "$CALLS")" 1
has "rollback: no build when the image is there" "$out" "image still on the server: no build"
has "rollback: the deployment" "$out" "dep-rb"
out="$(coolify_rollback blog 2>&1)"; rc=$?
expect "rollback on an old Coolify: exit 1" "$rc" 1
has "rollback on an old Coolify: says the version" "$out" "needs Coolify v4.3"
has "rollback: blog goes to the commit before the live one" "$(grep 'app-blog/rollback' "$CALLS")" '"commit":"3333333333333333333333333333333333333333"'
expect "R36: without a deployment in the answer the id is not the commit" "$(coolify_rollback shop 2>/dev/null | jq -r '.id')" "dep-rb"
out="$(coolify_rollback cache 2>&1)"; rc=$?
expect "rollback with nothing earlier: exit 1" "$rc" 1
out="$(coolify_logs shop 2>&1)"
has "logs: the build log of the newest deploy" "$out" "built in 41s"
has "logs: commands shown" "$out" '$ npm run build'
hasnt "logs: hidden lines left out" "$out" "secret internals"
expect "logs: lines limit" "$(coolify_logs shop 1 2>&1)" "Rolling update started."
out="$(coolify_logs blog 200 --id dep-blog-5 2>&1)"; rc=$?
expect "logs without read:sensitive: exit 1" "$rc" 1
has "logs without read:sensitive: says which permission" "$out" "read:sensitive"
out="$(coolify_logs shop 50 --runtime 2>&1)"
has "logs --runtime" "$out" "listening on :3000"
has "logs --runtime: lines passed" "$(grep 'app-shop/logs' "$CALLS")" "lines=50"
expect "url" "$(coolify_url shop)" https://shop.example.com
expect "url: no scheme gets https" "$(coolify_url blog)" https://blog.example.com
expect "url --dashboard" "$(coolify_url shop --dashboard)" https://coolify.example.com/project/p-1/environment/e-1/application/app-shop
expect "url: image app without domain" "$(coolify_url cache)" ""
expect "has: blog gives its uuid" "$(coolify_has blog)" app-blog
coolify_has app-shop >/dev/null && ok "has: by uuid" || fail "has: by uuid" "not found"
coolify_has nope >/dev/null && fail "has: nope" "found" || ok "has: unknown app"

# --- history: the last deployments as a table (deploys history) ---
reset
out="$(table() { cat; }; coolify_history shop 4 2>&1)"
expect "history: header" "$(echo "$out" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tENV\tTOOK')"
expect "history: n asked as take" "$(calls 'app-shop?skip=0&take=4')" 1
expect "history: a PR preview from a push" "$(echo "$out" | sed -n 2p)" "$(printf '2026-11-02 11:00\tfinished\t9999999\twebhook\tpr-7\t125s')"
expect "history: running, HEAD is no commit, no TOOK" "$(echo "$out" | sed -n 3p | cut -f2-6)" "$(printf 'in_progress\t-\tapi\tproduction\t-')"
expect "history: a failed rollback, an offset time read as UTC" "$(echo "$out" | sed -n 4p)" "$(printf '2026-11-01 10:00\tfailed\t2222222\trollback\tproduction\t30s')"
expect "history: canceled from the dashboard" "$(echo "$out" | sed -n 5p | cut -f2,4,6)" "$(printf 'cancelled-by-user\tmanual\t9s')"
( coolify_history shop abc ) >/dev/null 2>&1; expect "history: a non-number is refused" "$?" 1
reset; ( table() { cat; }; coolify_history shop 250 >/dev/null 2>&1 )
expect "history: more than 100 is asked as 100" "$(calls 'take=100')" 1

# --- 401 / 403: a wrong token is an error with a reason, never an empty list ---
reset
out="$(FAKE_STATUS=401 coolify_json 2>&1)"; rc=$?
expect "401: json exit 1" "$rc" 1
has "401: says the token is wrong" "$out" "the Coolify token is wrong or expired: check COOLIFY_TOKEN"
has "401: Coolify's message" "$out" "Unauthenticated."
expect "401: not retried" "$(calls 'curl GET')" 1
out="$(FAKE_STATUS=401 coolify_deploy_json shop 2>&1)"; rc=$?
expect "401: deploy exit 1" "$rc" 1
out="$(FAKE_STATUS=403 coolify_json 2>&1)"
has "403 API disabled: says where to turn it on" "$out" "turn on API access in Coolify"
out="$(FAKE_STATUS=401 coolify_doctor)"
expect "doctor 401" "$(echo "$out" | jq -c '[.key, .tokenOk, (.error | test("401"))]')" '["env",false,true]'
expect "doctor ok" "$(coolify_doctor | jq -c '[.provider, .url, .urlSource, .https, .key, .tokenOk, .version, .apps]')" \
  '["coolify","https://coolify.example.com","env",true,"env",true,"v4.7.3",4]'
out="$( unset COOLIFY_TOKEN; coolify_doctor )"
expect "doctor: no token" "$(echo "$out" | jq -c '[.key, .tokenOk]')" '["missing",false]'
out="$( unset COOLIFY_URL; COOLIFY_URL=http://10.0.0.5:8000 coolify_doctor )"
expect "doctor: plain http flagged" "$(echo "$out" | jq .https)" false

# --- set-url, set-key ---
reset
out="$( unset COOLIFY_URL; coolify_set_url https://coolify.example.com/api/v1/ 2>&1 )"; rc=$?
expect "set-url: exit 0" "$rc" 0
expect "set-url: saved, normalized" "$(jq -r .url "$DEPLOYS_CONFIG/coolify.json")" https://coolify.example.com
expect "set-url: checked /api/health" "$(calls 'curl GET https://coolify.example.com/api/health')" 1
reset
out="$(echo "bad-token" | FAKE_STATUS=401 coolify_set_key 2>&1)"; rc=$?
expect "set-key 401: exit 1" "$rc" 1
has "set-key 401: nothing saved" "$out" "nothing was saved"
expect "set-key 401: keychain untouched" "$(calls '^security')" 0
reset
out="$( unset COOLIFY_TOKEN; echo "1|goodtoken" | coolify_set_key 2>&1 )"; rc=$?
expect "set-key: exit 0" "$rc" 0
expect "set-key: tried first" "$(calls 'curl GET .*/api/v1/applications ')" 1
expect "set-key: saved via stdin" "$(grep -c 'security -i STDIN\[add-generic-password -U -a tester -s deploy-center-coolify -w "1|goodtoken"\]' "$CALLS")" 1
expect "set-key: token never an argument" "$(grep -- 'goodtoken' "$CALLS" | grep -vc 'STDIN\[')" 0
out="$(printf '' | coolify_set_key 2>&1)"; rc=$?
expect "set-key: empty refused" "$rc" 1

# --- PRV-130: with deploys' http_call the request goes through it (key in HTTP_AUTH, not argv) ---
# shellcheck source=../fixtures/http/stub.sh
. tests/fixtures/http/stub.sh
reset
out="$( http_stub; coolify_apps 2>"$tmp/err" | jq 'length' )"
expect "PRV-130: list through http_call" "$out" 4
has "PRV-130: http_call with the bearer header and a fix" "$(cat "$CALLS")" "http_call Coolify GET https://coolify.example.com/api/v1/applications auth[bearer] fix[set]"
hasnt "PRV-130: the token is not in curl's arguments" "$(grep '^curl' "$CALLS")" "tok-secret-123"
reset
out="$( http_stub; DEPLOYS_HTTP_TRACE=1 coolify_apps 2>&1 >/dev/null )"
has "IDEAS 27: DEPLOYS_HTTP_TRACE lines show on success" "$out" "http: GET /api/v1/applications -> 200"
reset
out="$( http_stub; FAKE_STATUS=401 coolify_call GET /applications 2>&1 >/dev/null )"; rc=$?
expect "PRV-130: a 401 returns 1, not the end of the run" "$rc" 1
has "PRV-130: the reason without Error: (callers keep it as fetchError)" "$out" "Coolify GET"
hasnt "PRV-130: no Error: prefix" "$out" "Error:"
has "PRV-130: the fix names the API switch too" "$out" "Settings > Advanced"

echo
[ "$fails" = 0 ] && echo "All Coolify provider tests passed." || { echo "$fails failed."; exit 1; }
