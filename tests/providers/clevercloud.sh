#!/bin/bash
# Tests for providers/clevercloud.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/clevercloud). Run: bash tests/providers/clevercloud.sh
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
export CC_API_TOKEN="cc_secret_token_123"
: > "$CALLS"
# shellcheck source=../../providers/clevercloud.sh
. ./providers/clevercloud.sh

expect "meta is one valid line with the token variable" "$(clevercloud_meta | jq -c '[.id, .keyEnv[0], .defaultOn, .caps.sha, .caps.logs]')" '["clevercloud","CC_API_TOKEN",false,true,false]'
expect "json: phases, personal and organisation applications, no archived one" "$(clevercloud_json | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: the live commit is the newest successful deploy" "$(clevercloud_json | jq -r '.[] | select(.name == "gamma") | .lastSha[0:3]')" "ccc"
expect "json: a linked GitHub repository and the own domain" "$(clevercloud_json | jq -c '.[] | select(.name == "alpha") | [.repo, .ref, .domain]')" '["example/alpha","main","alpha.example.com"]'
expect "json: an application that was never pushed is not deployable" "$(clevercloud_json | jq -c '.[] | select(.name == "delta") | [.deployable, .paused]')" "[false,true]"
expect "url: the dashboard of an organisation application" "$(clevercloud_url app_alpha --dashboard)" "https://console.clever-cloud.com/organisations/orga_demo/applications/app_alpha"
: > "$CALLS"
expect "deploy: starts a deployment" "$(clevercloud_deploy_json app_alpha --sha "$(printf 'b%.0s' {1..40})" --no-cache | jq -c '[.id, .phase]')" '["deployment_alpha-5","queued"]'
expect "deploy: one POST with the commit and no cache" "$(grep -c '^curl POST .*/applications/app_alpha/instances?commit=b*&useCache=no$' "$CALLS")" "1"
expect "the token is in no command line" "$(grep '^curl' "$CALLS" | grep -c 'cc_secret_token_123')" "0"
expect "deploy: a short sha is refused before any call" "$(: > "$CALLS"; ( clevercloud_deploy_json app_alpha --sha abc1234 ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
: > "$CALLS"
expect "cancel: a running deploy" "$(clevercloud_cancel app_alpha deployment_alpha-4 | jq -r .phase)" "canceled"
expect "cancel: a finished one is refused and nothing sent" "$(: > "$CALLS"; ( clevercloud_cancel app_alpha deployment_alpha-3 ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl DELETE' "$CALLS")")" "1:0"
has "history: the commits" "$(table() { cat; }; clevercloud_history app_alpha 3)" "aaaaaaa"
# --- errors ---
has "a 401 names the fix" "$( (CURLSTUB=401 clevercloud_json) 2>&1 )" "check CC_API_TOKEN"
has "an application of no owner is said" "$( (clevercloud_url app_nope) 2>&1 )" "no application app_nope"
expect "set-key: a refused token is not saved" "$(: > "$CALLS"; echo bad_token | ( CURLSTUB=401 clevercloud_set_key ) >/dev/null 2>&1; echo $?:"$(grep -c 'security -i' "$CALLS")")" "1:0"

# deploys logs cannot read this host's log: it says where to read it.
mkdir -p "$tmp/logs"; DEPLOYS_CONFIG="$tmp/logs" bash ./deploys providers enable clevercloud >/dev/null 2>&1
msg="$(DEPLOYS_LIB='' DEPLOYS_CONFIG="$tmp/logs" bash ./deploys clevercloud logs app_alpha 2>&1)"; rc=$?
expect "cli logs: refused, with the address" "$rc:$(printf '%s' "$msg" | grep -cF '. Dashboard: https://')" "1:1"
expect "cli logs: the address" "$(printf '%s' "$msg" | grep -cF 'https://')" "1"
echo
[ "$fails" = 0 ] && echo "All Clever Cloud tests passed." || { echo "$fails failed."; exit 1; }
