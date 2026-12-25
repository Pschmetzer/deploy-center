#!/bin/bash
# providers/sevalla.sh: what the contract does not check. No network: curl answers from
# tests/fixtures/sevalla. Run: bash tests/providers/sevalla.sh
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
. tests/fixtures/sevalla/env
table() { cat; }
# shellcheck source=../../lib/http.sh
. ./lib/http.sh
# shellcheck source=../../providers/sevalla.sh
. ./providers/sevalla.sh
writes() { grep -cE '^curl (POST|PATCH|PUT|DELETE) ' "$CALLS" 2>/dev/null || true; }

out="$(sevalla_json)"
expect "list: preview apps left out" "$(echo "$out" | jq -c 'map(.name)')" '["alpha","beta","gamma"]'
expect "list: repos, GitLab with its host, none for an image" "$(echo "$out" | jq -c 'map(.repo)')" '["example/alpha","gitlab.com/example/beta",null]'
expect "list: auto-deploy, off for an image" "$(echo "$out" | jq -c 'map(.auto)')" '[true,false,false]'
expect "list: live commit and domain" "$(echo "$out" | jq -r '.[0] | "\(.lastSha) \(.url)"')" "1111111111111111111111111111111111111111 https://alpha.sevalla.example.com"
expect "doctor" "$(sevalla_doctor | jq -c '[.keyOk, .apps]')" '[true,3]'

: > "$CALLS"
has "off: switches auto-deploy off" "$(sevalla_off alpha)" "auto-deploy of alpha is off"
expect "off: one write" "$(writes)" 1
expect "off: remembered" "$(jq -c 'keys' "$tmp/config/sevalla-off.json")" '["app-alpha"]'
: > "$CALLS"
has "off: already off, nothing written" "$(sevalla_off beta):$(writes)" "had auto-deploy off already.:0"

cp -R tests/fixtures "$tmp/fx"; sed -i.bak 's/"auto_deploy": true/"auto_deploy": false/' "$tmp/fx/sevalla/GET_v3_applications_app-alpha.json"
: > "$CALLS"
expect "on --dry-run: says it, writes nothing" "$(FIXTURES="$tmp/fx" sevalla_on --all --dry-run --json | jq -c '[.dryRun, .on]'):$(writes)" '[true,1]:0'
has "on --all: back on" "$(FIXTURES="$tmp/fx" sevalla_on --all)" "alpha: auto-deploy is back on"
expect "on: forgotten afterwards" "$(jq -c 'keys' "$tmp/config/sevalla-off.json")" '[]'

: > "$CALLS"
expect "deploy --sha" "$(sevalla_deploy_json app-alpha --sha 1111111111111111111111111111111111111111 | jq -r '"\(.id) \(.phase)"'):$(writes)" "dep-new queued:1"
: > "$CALLS"
( sevalla_deploy_json app-alpha --sha abc1234 ) >/dev/null 2>&1; expect "deploy: a short sha is refused, nothing sent" "$?:$(writes)" "1:0"
: > "$CALLS"
expect "cancel: the running deployment" "$(sevalla_cancel app-beta | jq -r .phase):$(writes)" "canceled:1"
: > "$CALLS"
( sevalla_cancel app-alpha ) >/dev/null 2>&1; expect "cancel: nothing building is an error, nothing written" "$?:$(writes)" "1:0"
expect "rollback target: the earlier commit" "$(sevalla_rollback_target app-alpha | jq -r .id)" dep-alpha-1
: > "$CALLS"
( sevalla_rollback app-alpha dep-alpha-2 ) >/dev/null 2>&1; expect "rollback: another target is refused, nothing sent" "$?:$(writes)" "1:0"
expect "rollback: one write" "$(sevalla_rollback app-alpha | jq -r .id):$(writes)" "dep-back:1"
has "logs: from the start of the deployment" "$(sevalla_logs app-alpha 5)" Done
has "logs: runtime" "$(sevalla_logs app-alpha 5 --runtime)" listening
( SEVALLA_API=http://api.sevalla.com/v3 sevalla_apps ) >/dev/null 2>&1; expect "plain http is refused" "$?" 1

echo
[ "$fails" = 0 ] && echo "All Sevalla tests passed." || { echo "$fails failed."; exit 1; }
