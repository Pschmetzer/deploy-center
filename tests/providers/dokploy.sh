#!/bin/bash
# Tests for providers/dokploy.sh. No network and no instance: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/dokploy). Run: bash tests/providers/dokploy.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $* STDIN[$(cat)]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
export DOKPLOY_TOKEN="dk_secret_token_123" DOKPLOY_URL="https://dokploy.example.test"
: > "$CALLS"
# shellcheck source=../../providers/dokploy.sh
. ./providers/dokploy.sh
posts() { grep -c '^curl POST' "$CALLS"; }

expect "meta is one valid line" "$(dokploy_meta | jq -c '[.id, .keyEnv[0], .defaultOn, .caps.off, .caps.rollback]')" '["dokploy","DOKPLOY_TOKEN",false,true,false]'
out="$(dokploy_json)"
expect "json: phases, under environments and directly under a project" "$(echo "$out" | jq -c 'map({(.name): .phase}) | add')" '{"api":"building","blog":"failed","db-ui":null,"shop":"ready"}'
expect "json: repo and branch of GitHub, any git address and Bitbucket" "$(echo "$out" | jq -c 'map([.name,.repo,.ref])')" \
  '[["api","git.example.test/team/api","release"],["blog","bitbucket.org/example-org/blog","main"],["db-ui",null,null],["shop","example-org/shop","main"]]'
expect "json: what is live is the newest done deployment" "$(echo "$out" | jq -c '.[] | select(.name == "blog") | [.lastSha, .lastMsg, .latestId]')" '["ccccccc0000000","earlier","dep-blog-2"]'
expect "json: auto, domain and console link" "$(echo "$out" | jq -c '.[] | select(.name == "shop") | [.auto, .url, .dashboardUrl]')" \
  '[true,"https://shop.example.com","https://dokploy.example.test/dashboard/project/prj-1/environment/env-1/services/application/app-shop"]'
case "$out" in *secret-value*) fail "json: no environment value in the list" "$out" ;; *) ok "json: no environment value in the list" ;; esac
expect "has: name, id, unknown" "$(dokploy_has shop):$(dokploy_has app-api):$(dokploy_has nope >/dev/null; echo $?)" "app-shop:app-api:1"

: > "$CALLS"
expect "off: says so" "$(dokploy_off shop)" "Dokploy: auto-deploy of shop is off."
expect "off: one POST to application.update" "$(grep -c '^curl POST https://dokploy.example.test/api/application.update' "$CALLS"):$(posts)" "1:1"
expect "on: again" "$(dokploy_on shop)" "Dokploy: auto-deploy of shop is on again."
: > "$CALLS"; (dokploy_off nope) >/dev/null 2>&1
expect "off: an unknown application changes nothing" "$(posts)" "0"

: > "$CALLS"
d="$(dokploy_deploy_json app-shop)"
expect "deploy: one POST; no new deployment listed yet means queued" "$(posts):$(echo "$d" | jq -c '[.id, .phase]')" '1:["after-dep-shop-2","queued"]'
expect "status: still queued" "$(dokploy_status app-shop after-dep-shop-2)" "$(printf 'after-dep-shop-2\tqueued\tqueued')"
expect "status: the deployment that followed" "$(dokploy_status app-shop after-dep-shop-1)" "$(printf 'dep-shop-2\tready\tdone')"
expect "latest" "$(dokploy_latest app-api)" "$(printf 'dep-api-2\tbuilding\trunning')"
expect "latest: none" "$(dokploy_latest app-ui)" "$(printf 'none\t\tnone')"
: > "$CALLS"; (dokploy_deploy_json app-shop --sha abc1234) >/dev/null 2>&1
expect "deploy --sha is refused without a call" "$?:$(grep -c '^curl' "$CALLS")" "1:0"

: > "$CALLS"
expect "cancel: a running build is stopped" "$(dokploy_cancel app-api dep-api-2 | jq -r .phase):$(grep -c 'application.killBuild' "$CALLS")" "canceled:1"
: > "$CALLS"; out="$(dokploy_cancel app-shop dep-shop-2 2>&1)"
expect "cancel: a finished one is refused" "$?:$(posts)" "1:0"
expect "logs: without control characters" "$(dokploy_logs app-shop 5 | tr '\n' '|')" "Cloning|Build done[0m|"
expect "url" "$(dokploy_url app-shop)" "https://dokploy.example.test/dashboard/project/prj-1/environment/env-1/services/application/app-shop"

: > "$CALLS"; err="$(DOKPLOY_URL=http://dokploy.example.test dokploy_apps 2>&1 >/dev/null)"
expect "plain http: the token is not sent" "$(grep -c '^curl' "$CALLS")" "0"
has "plain http: says why" "$err" "plain http"
(dokploy_cli_set_url dokploy.example.test/api/) >/dev/null
expect "set-url: kept without /api, with https" "$(jq -r .url "$tmp/config/dokploy.json")" "https://dokploy.example.test"
: > "$CALLS"; printf 'dk_new_key_456\n' | (key_shape_ok() { true; }; die() { echo "$*" >&2; exit 1; }; dokploy_set_key) >/dev/null
expect "set-key: saved through stdin, not on the command line" "$(grep -c '^security -i STDIN\[add-generic-password' "$CALLS")" "1"
expect "doctor: a working token" "$(dokploy_doctor | jq -c '[.key, .keyOk, .applications]')" '["env",true,4]'
expect "doctor: a refused token is reported" "$(CURLSTUB=401 dokploy_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

echo
[ "$fails" = 0 ] && echo "All Dokploy tests passed." || { echo "$fails failed."; exit 1; }
