#!/bin/bash
# Tests for providers/deno.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/deno). Run: bash tests/providers/deno.sh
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
mkdir -p "$tmp/bin"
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
export DENO_DEPLOY_TOKEN="ddo_secret_token_123"
unset DENO_DEPLOY_ORG
: > "$CALLS"
# shellcheck source=../../providers/deno.sh
. ./providers/deno.sh

expect "meta: cancel and logs, no deploy, no rollback" "$(deno_meta | jq -c '[.id, .defaultOn, .caps.cancel, .caps.logs, .caps.rollback, .caps.deploy]')" '["deno",false,true,true,false,false]'
j="$(deno_json)"
expect "json: phases from the newest revision" "$(echo "$j" | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: the production domain, never a preview one" "$(echo "$j" | jq -r '.[] | select(.name == "alpha") | "\(.url) \(.latestId) \(.deployable)"')" "https://alpha.example.test rev-alpha-3 false"
expect "json: an app without a domain or revisions" "$(echo "$j" | jq -c '.[] | select(.name == "delta") | [.url, .latestId, .fetchError]')" "[null,null,null]"
expect "another token needs the organization, and nothing is sent" "$(: > "$CALLS"; DENO_DEPLOY_TOKEN=abc deno_call GET '/apps?limit=100' 2>&1 | grep -c 'DENO_DEPLOY_ORG'):$(grep -c '^curl' "$CALLS")" "1:0"
expect "a bad organization id is refused" "$(DENO_DEPLOY_ORG='a/b' deno_org 2>&1)" 'Deno Deploy: "a/b" is not an organization id'
expect "has: prints the name" "$(deno_has alpha)" "alpha"
expect "has: unknown is rc 1" "$(deno_has nope >/dev/null; echo $?)" "1"
expect "has: odd names never reach the API" "$(: > "$CALLS"; deno_has 'a/b' >/dev/null; grep -c '^curl' "$CALLS")" "0"

# Pages follow the Link header's cursor; the same cursor twice ends the read.
pg="$tmp/pg"; mkdir -p "$pg"; cp -R tests/fixtures/deno "$pg/deno"
printf 'HTTP/2 200\r\nLink: <https://console.deno.com/api/v2/apps?cursor=c2&limit=100>; rel="next"\r\n\r\n' > "$pg/deno/GET_api_v2_apps_limit_100.headers"
printf '[{"slug":"epsilon"}]\n200\n' > "$pg/deno/GET_api_v2_apps_limit_100_cursor_c2.json"
expect "list: the next page is read" "$(FIXTURES="$pg" deno_apps | jq 'length')" "5"
cp "$pg/deno/GET_api_v2_apps_limit_100.headers" "$pg/deno/GET_api_v2_apps_limit_100_cursor_c2.headers"
expect "list: a repeated cursor ends the read" "$(FIXTURES="$pg" deno_apps | jq 'length')" "5"

expect "status: a succeeded revision is ready" "$(deno_status alpha rev-alpha-3 | cut -f2,3)" "$(printf 'ready\tsucceeded')"
expect "status: an odd id is refused before a call" "$(: > "$CALLS"; (deno_status alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
expect "latest: the newest revision" "$(deno_latest alpha | cut -f1)" "rev-alpha-3"
expect "latest: none without revisions" "$(deno_latest delta)" "$(printf 'none\t\tnone')"
h="$(table() { cat; }; deno_history alpha 2)"
expect "history: rows, newest first" "$(echo "$h" | sed 1d | tr '\t\n' ' |')" "2026-03-02 10:00 ready rev-alpha-3|2026-03-01 10:00 ready rev-alpha-2|"
( deno_history alpha 0 ) >/dev/null 2>&1; expect "history: 0 is refused" "$?" 1

: > "$CALLS"; ( deno_cancel alpha rev-alpha-3 ) >/dev/null 2>&1
expect "cancel: one POST for the app's revision" "$(grep -c '^curl POST .*/revisions/rev-alpha-3/cancel' "$CALLS")" "1"
c="$(deno_cancel alpha rev-alpha-3 2>/dev/null)"
expect "cancel: answers with JSON like the other hosts" "$(printf '%s' "$c" | jq -c '[.id, .phase, (.state | type), (.message | type)]' 2>/dev/null)" '["rev-alpha-3","canceled","string","string"]'
: > "$CALLS"; msg="$( (deno_cancel alpha rev-beta-1) 2>&1 )"; rc=$?
expect "cancel: a revision of another app is refused, no POST" "$rc:$(grep -c '^curl POST' "$CALLS"):$(grep -c 'not one of alpha' <<< "$msg")" "1:0:1"
for f in "deno_off alpha" "deno_rollback alpha" "deno_deploy_json alpha"; do
  : > "$CALLS"; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused: $rc, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Deno Deploy cannot"
done
expect "logs: the build log events, no escape characters" "$(deno_logs alpha 10 | tr '\n' '|')" "Cloning[0m|plain line|Done|"
expect "logs: only the last lines" "$(deno_logs alpha 1)" "Done"
expect "url: the production domain" "$(deno_url alpha)" "https://alpha.example.test"
expect "url: the console without one" "$(deno_url beta)" "https://console.deno.com"
expect "the token is not in any logged call" "$(grep -c 'ddo_secret_token_123' "$CALLS")" "0"

: > "$CALLS"
expect "set-key saves a working token" "$(printf 'ddo_new_token\n' | deno_set_key 2>&1 | tail -n 1)" "Deno Deploy token saved and working."
expect "set-key: the token went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-deno -w "ddo_new_token"\]' "$CALLS")" "1"
expect "set-key: and was in no argument" "$(grep -c '^security add' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c ddo_new_token)" "0:0"
: > "$CALLS"
expect "set-key refuses a token Deno Deploy does not take" "$(printf 'ddo_bad\n' | CURLSTUB=401 deno_set_key 2>&1 | tail -n 1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a token with a quote" "$(printf 'a"b\n' | deno_set_key 2>&1 | grep -c 'does not look like')" "1"

doc="$(deno_doctor)"
expect "doctor: key works, count" "$(echo "$doc" | jq -c '[.key, .keyOk, .projects, .expiresAt, .rateLimit]')" '["env",true,4,null,null]'
expect "doctor: a refused key is reported" "$(CURLSTUB=401 deno_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

out="$(DEPLOYS_CONFIG="$tmp/enable" ./deploys providers enable deno 2>&1)"
has "enable: says it cannot start deploys" "$out" "cannot start a deploy"

echo
[ "$fails" = 0 ] && echo "All Deno Deploy tests passed." || { echo "$fails failed."; exit 1; }
