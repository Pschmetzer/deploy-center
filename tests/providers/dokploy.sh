#!/bin/bash
# providers/dokploy.sh: what the contract does not check. No network: curl answers from
# tests/fixtures/dokploy. Run: bash tests/providers/dokploy.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls" DEPLOYS_CONFIG="$tmp/config"
. tests/fixtures/dokploy/env
table() { cat; }
# shellcheck source=../../lib/http.sh
. ./lib/http.sh
# shellcheck source=../../providers/dokploy.sh
. ./providers/dokploy.sh
posts() { grep -c '^curl POST ' "$CALLS" 2>/dev/null || true; }

out="$(dokploy_json)"
expect "list: repos, GitLab with its host, none for an image" "$(echo "$out" | jq -c 'map(.repo)')" '["example/alpha","gitlab.com/example/beta",null]'
expect "list: auto-deploy, off for an image" "$(echo "$out" | jq -c 'map(.auto)')" '[true,false,false]'
expect "list: the commit a webhook deployment names" "$(echo "$out" | jq -r '.[0].lastSha')" 1111111111111111111111111111111111111111
case "$out" in *fixture-secret*|*fixture-password*) fail "list: no env or password" "leaked" ;; *) ok "list: no env or password" ;; esac
expect "doctor: reads the instance" "$(dokploy_doctor | jq -c '[.keyOk, .apps]')" '[true,3]'

: > "$CALLS"
has "off: switches auto-deploy off" "$(dokploy_off alpha)" "auto-deploy of alpha is off"
expect "off: one write" "$(posts)" 1
expect "off: remembered" "$(jq -c 'keys' "$tmp/config/dokploy-off.json")" '["app-alpha"]'
: > "$CALLS"
has "off: already off, nothing written" "$(dokploy_off beta):$(posts)" "had auto-deploy off already.:0"

# `on --all` goes by what off remembered; the app reads as off for this.
cp -R tests/fixtures "$tmp/fx"; sed -i.bak 's/"autoDeploy":true/"autoDeploy":false/' "$tmp/fx/dokploy/GET_api_application.one_applicationId_app-alpha.json"
: > "$CALLS"
expect "on --dry-run: says it, writes nothing" "$(FIXTURES="$tmp/fx" dokploy_on --all --dry-run --json | jq -c '[.dryRun, .on]'):$(posts)" '[true,1]:0'
has "on --all: back on" "$(FIXTURES="$tmp/fx" dokploy_on --all)" "alpha: auto-deploy is back on"
expect "on: forgotten afterwards" "$(jq -c 'keys' "$tmp/config/dokploy-off.json")" '[]'

: > "$CALLS"
expect "cancel: the running deployment" "$(dokploy_cancel app-beta | jq -r .phase):$(posts)" "canceled:1"
: > "$CALLS"
dokploy_cancel app-alpha >/dev/null 2>&1; expect "cancel: nothing building is an error, nothing written" "$?:$(posts)" "1:0"
expect "rollback target: the earlier image" "$(dokploy_rollback_target app-alpha | jq -r .id)" rb-1
: > "$CALLS"
expect "rollback: one write" "$(dokploy_rollback app-alpha | jq -r .id):$(posts)" "rb-1:1"
expect "logs" "$(dokploy_logs app-alpha 5 | tail -n 1)" Done
: > "$CALLS"
( dokploy_deploy_json app-alpha --sha abc1234 ) >/dev/null 2>&1; expect "deploy --sha is refused, nothing sent" "$?:$(posts)" "1:0"
( DOKPLOY_URL=http://dokploy.example.com dokploy_apps ) >/dev/null 2>&1; expect "plain http is refused" "$?" 1

echo
[ "$fails" = 0 ] && echo "All Dokploy tests passed." || { echo "$fails failed."; exit 1; }
