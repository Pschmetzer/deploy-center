#!/bin/bash
# Tests for providers/sevalla.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/sevalla). Run: bash tests/providers/sevalla.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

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
export SEVALLA_API_KEY="sv_secret_token_123"
: > "$CALLS"
# shellcheck source=../../providers/sevalla.sh
. ./providers/sevalla.sh
posts() { grep -c '^curl POST' "$CALLS"; }

expect "meta is one valid line" "$(sevalla_meta | jq -c '[.id, .defaultOn, .caps.off, .caps.sha, .caps.rollback]')" '["sevalla",false,false,true,true]'
out="$(sevalla_json)"
expect "json: phases" "$(echo "$out" | jq -c 'map({(.name): .phase}) | add')" '{"api":"failed","old":null,"shop":"building"}'
expect "json: repo and branch" "$(echo "$out" | jq -c 'map([.name,.repo,.ref])')" '[["api","gitlab.example.test/team/api","release"],["old",null,null],["shop","example-org/shop","main"]]'
expect "json: the primary domain, else the system one" "$(echo "$out" | jq -c 'map(.domain)')" '["api-x1.sevalla.app",null,"shop.example.com"]'
expect "json: the deployed commit; a suspended app is paused" "$(echo "$out" | jq -c 'map([.lastSha == null, .paused, .deployable])')" '[[true,false,true],[true,true,false],[false,false,true]]'
expect "has: display name, id, unknown" "$(sevalla_has shop):$(sevalla_has app-api):$(sevalla_has nope >/dev/null; echo $?)" "app-shop:app-api:1"

: > "$CALLS"
d="$(sevalla_deploy_json app-shop)"
expect "deploy: one POST, queued" "$(posts):$(echo "$d" | jq -c '[.id, .phase]')" '1:["dep-shop-3","queued"]'
: > "$CALLS"; rm -rf "$tmp/config/locks"; (sevalla_deploy_json app-shop --sha abc1234) >/dev/null 2>&1
expect "deploy: a short sha is refused without a call" "$?:$(grep -c . "$CALLS")" "1:0"
: > "$CALLS"; rm -rf "$tmp/config/locks"
expect "rollback" "$(sevalla_rollback app-shop | jq -r .id)" "dep-shop-4"
: > "$CALLS"; (sevalla_rollback app-shop dep-shop-1) >/dev/null 2>&1
expect "rollback to a chosen deployment is refused, nothing sent" "$?:$(posts)" "1:0"
: > "$CALLS"; (sevalla_off app-shop) >/dev/null 2>&1
expect "off: refused without a call" "$?:$(grep -c . "$CALLS")" "1:0"

expect "status" "$(sevalla_status app-shop dep-shop-2)" "$(printf 'dep-shop-2\tbuilding\tdeploymentInProgress')"
expect "latest: none" "$(sevalla_latest app-old)" "$(printf 'none\t\tnone')"
: > "$CALLS"
expect "cancel: a running one" "$(sevalla_cancel app-shop dep-shop-2 | jq -r .phase):$(posts)" "canceled:1"
: > "$CALLS"; (sevalla_cancel app-shop dep-shop-1) >/dev/null 2>&1
expect "cancel: a finished one is refused" "$?:$(posts)" "1:0"
expect "logs: the last lines, without control characters" "$(sevalla_logs app-shop 2 dep-shop-2 | tr '\n' '|')" "build[0m|done|"
expect "doctor" "$(sevalla_doctor | jq -c '[.key, .keyOk, .applications]')" '["env",true,3]'
expect "doctor: a refused token is reported" "$(CURLSTUB=401 sevalla_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

echo
[ "$fails" = 0 ] && echo "All Sevalla tests passed." || { echo "$fails failed."; exit 1; }
