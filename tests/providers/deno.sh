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
export DENO_DEPLOY_TOKEN="ddo_secret_token_123" DENO_DEPLOY_ORG=example
: > "$CALLS"
# shellcheck source=../../providers/deno.sh
. ./providers/deno.sh
die() { echo "Error: $*" >&2; exit 1; }

expect "meta: nothing can be started" "$(deno_meta | jq -c '[.id, .noDeploy, .caps.rollback, .caps.cancel]')" '["deno",true,false,true]'
j="$(deno_json)"
expect "json: phases from the newest revision" "$(echo "$j" | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: the custom production domain and the console page" "$(echo "$j" | jq -r '.[] | select(.name == "alpha") | "\(.url) \(.dashboardUrl) \(.liveAt)"')" "https://www.example.com https://console.deno.com/example/alpha 1772618460"
expect "json: no domain is null, nothing is deployable" "$(echo "$j" | jq -c '[(.[] | select(.name == "gamma") | .url), (map(.deployable) | unique)]')" '[null,[false]]'
expect "the key is sent to console.deno.com only, never as an argument" "$(grep -c ddo_secret "$CALLS"):$(grep -vc 'https://console.deno.com/api/v2/' "$CALLS")" "0:0"
expect "has: prints the name" "$(deno_has alpha)" "alpha"
expect "has: unknown is rc 1" "$(deno_has nope >/dev/null; echo $?)" "1"
expect "has: odd names never reach the API" "$(: > "$CALLS"; deno_has 'a/b' >/dev/null; grep -c '^curl' "$CALLS")" "0"
for f in deno_deploy_json deno_rollback deno_off; do
  : > "$CALLS"; msg="$( ($f alpha) 2>&1 )"
  has "$f says it cannot" "$msg" "Deno Deploy cannot"
  expect "$f sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "status: succeeded is ready" "$(deno_status alpha rev-alpha-3 | cut -f2,3)" "$(printf 'ready\tsucceeded')"
expect "latest: the newest revision" "$(deno_latest alpha | cut -f1)" "rev-alpha-3"
expect "latest: none without revisions" "$(deno_latest delta)" "$(printf 'none\t\tnone')"
h="$(table() { cat; }; deno_history alpha 2)"
has "history: state and duration" "$h" "succeeded"
has "history: how long it took" "$h" "60s"
l="$(deno_logs alpha 5 rev-alpha-3)"
expect "logs: the messages, without escape codes" "$l" "$(printf 'Installing\nDeployed [32mok[0m')"
: > "$CALLS"; msg="$( (deno_cancel alpha rev-alpha-3) 2>&1 )"
has "cancel: a finished revision is not cancelled" "$msg" "only one that is queued or building"
expect "cancel: and nothing is posted" "$(grep -c '^curl POST' "$CALLS")" "0"
: > "$CALLS"; c="$(deno_cancel alpha rev-beta-1)"
expect "cancel: a queued one" "$(echo "$c" | jq -r .state):$(grep -c '^curl POST .*/revisions/rev-beta-1/cancel' "$CALLS")" "cancelling:1"
expect "url: the production domain" "$(deno_url alpha)" "https://www.example.com"
expect "url: the console when there is none" "$(deno_url gamma)" "https://console.deno.com/example/gamma"
expect "an old organization UUID is not put into a link" "$(DENO_DEPLOY_ORG=0b6b6a3e-1111-2222-3333-444455556666 deno_url alpha --dashboard)" "https://console.deno.com/"
: > "$CALLS"; printf 'ddo_new_token\n' | deno_set_key >/dev/null 2>&1
expect "set-key: tried first, then saved on stdin" "$(grep -c '^curl GET .*/apps' "$CALLS"):$(grep -c 'security -i STDIN\[add-generic-password' "$CALLS")" "1:1"
: > "$CALLS"; msg="$( (printf 'ddo_bad\n' | CURLSTUB=401 deno_set_key) 2>&1 )"
has "set-key: a refused token is said" "$msg" "did not accept"
expect "set-key: and not saved" "$(grep -c 'add-generic-password' "$CALLS")" "0"

[ "$fails" = 0 ] && echo "All Deno tests passed." || { echo "$fails Deno test(s) failed."; exit 1; }
