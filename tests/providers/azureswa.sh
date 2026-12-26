#!/bin/bash
# Tests for providers/azureswa.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/azureswa). Run: bash tests/providers/azureswa.sh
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
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
export AZURE_ACCESS_TOKEN="az_secret_token_123" AZURE_SUBSCRIPTION_ID=00000000-0000-0000-0000-000000000000
: > "$CALLS"
# shellcheck source=../../providers/azureswa.sh
. ./providers/azureswa.sh

# success: two pages of sites, the state of each production environment
j="$(azureswa_json)"
expect "json: phases from the default environment" "$(echo "$j" | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: the next page was asked for" "$(grep -c 'skiptoken=page2' "$CALLS")" "1"
expect "json: a custom domain first, repo and branch" "$(echo "$j" | jq -c '.[] | select(.name == "alpha") | [.id, .url, .repo, .ref, .deployable]')" \
  '["alpha.example-rg","https://www.example.com","example-org/alpha","main",false]'
expect "json: a site never deployed has no phase and no error" "$(echo "$j" | jq -c '.[] | select(.name == "delta") | [.phase, .latestId, .fetchError]')" '[null,null,null]'
expect "has: prints the id" "$(azureswa_has alpha)" "alpha.example-rg"
expect "status: a deploying environment" "$(azureswa_status beta.example-rg default)" "$(printf 'default\tbuilding\tDeploying')"
expect "latest: none before the first deployment" "$(azureswa_latest delta.example-rg)" "$(printf 'none\t\tnone')"
expect "only reads" "$(grep -c -E '^curl (POST|PUT|PATCH|DELETE)' "$CALLS")" "0"
expect "the token is not in any logged call" "$(grep -c 'az_secret_token_123' "$CALLS")" "0"

# errors
for f in azureswa_deploy_json azureswa_rollback azureswa_cancel azureswa_logs azureswa_off; do
  : > "$CALLS"; msg="$( ($f alpha.example-rg) 2>&1 )"; rc=$?
  expect "$f is refused, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Azure Static Web Apps cannot"
done
expect "a bad id never reaches the API" "$(: > "$CALLS"; (azureswa_latest 'a/b.rg') >/dev/null 2>&1; echo "$?:$(grep -c '^curl' "$CALLS")")" "1:0"
# A next page link to another host is not followed: the token would go there.
fx="$tmp/fx"; mkdir -p "$fx"; cp -R tests/fixtures/azureswa "$fx/"
{ echo '{"value":[],"nextLink":"https://evil.example/x?a=1"}'; echo 200; } > "$fx/azureswa/GET_subscriptions_00000000-0000-0000-0000-000000000000_providers_Microsoft.Web_staticSites_api-version_2025-03-01.json"
: > "$CALLS"; msg="$(FIXTURES="$fx" azureswa_sites 2>&1)"; rc=$?
expect "a foreign next page link is refused" "$rc:$(grep -c 'evil.example' "$CALLS")" "1:0"
expect "doctor: a refused token is reported" "$(CURLSTUB=401 azureswa_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

# The log cannot be read from here: the message says where to look.
msg="$( (azureswa_logs alpha.example-rg) 2>&1 )"
expect "logs: refused with the dashboard address" "$(printf '%s' "$msg" | grep -cF 'https://portal.azure.com/#resource/subscriptions/')" "1"
echo
[ "$fails" = 0 ] && echo "All Azure Static Web Apps tests passed." || { echo "$fails failed."; exit 1; }
