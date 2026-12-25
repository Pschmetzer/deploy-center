#!/bin/bash
# providers/cloudbuild.sh: what the contract does not check. No network: curl answers from
# tests/fixtures/cloudbuild(-storage). Run: bash tests/providers/cloudbuild.sh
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
. tests/fixtures/cloudbuild/env
table() { cat; }
# shellcheck source=../../lib/http.sh
. ./lib/http.sh
# shellcheck source=../../providers/cloudbuild.sh
. ./providers/cloudbuild.sh
writes() { grep -cE '^curl (POST|PATCH) ' "$CALLS" 2>/dev/null || true; }

out="$(cloudbuild_json)"
expect "list: both pages" "$(echo "$out" | jq -c 'map(.name)')" '["alpha","beta","nightly"]'
expect "list: a branch only where the pattern names one" "$(echo "$out" | jq -c 'map(.ref)')" '["main",null,"main"]'
expect "list: auto-deploy only for an enabled push trigger" "$(echo "$out" | jq -c 'map(.auto)')" '[true,false,false]'
expect "list: the live commit" "$(echo "$out" | jq -r '.[0].lastSha')" 2222222222222222222222222222222222222222

: > "$CALLS"
has "off --all: the enabled push trigger" "$(cloudbuild_off --all)" "alpha no longer builds on push"
expect "off --all: one write, only the disabled field" "$(writes):$(grep -c 'PATCH .*triggers/trg-alpha?updateMask=disabled' "$CALLS")" "1:1"
expect "off: remembered" "$(jq -c 'keys' "$tmp/config/cloudbuild-off.json")" '["trg-alpha"]'
cp -R tests/fixtures "$tmp/fx"; sed -i.bak 's/"name":"alpha",/"name":"alpha","disabled":true,/' "$tmp/fx/cloudbuild/GET_v1_projects_demo-project_locations_global_triggers_trg-alpha.json"
: > "$CALLS"
expect "on --dry-run: writes nothing" "$(FIXTURES="$tmp/fx" cloudbuild_on --all --dry-run --json | jq -c '[.dryRun, .on]'):$(writes)" '[true,1]:0'
has "on --all: enabled again" "$(FIXTURES="$tmp/fx" cloudbuild_on --all)" "the trigger is enabled again"

: > "$CALLS"
expect "deploy --sha: runs the trigger" "$(cloudbuild_deploy_json trg-alpha --sha 3333333333333333333333333333333333333333 | jq -r '.id + " " + .phase'):$(writes)" "bld-alpha-3 queued:1"
: > "$CALLS"
( cloudbuild_deploy_json trg-beta ) >/dev/null 2>&1; expect "deploy: a branch pattern needs --sha, nothing sent" "$?:$(writes)" "1:0"
: > "$CALLS"
( cloudbuild_deploy_json trg-alpha --sha abc1234 ) >/dev/null 2>&1; expect "deploy: a short --sha is refused" "$?:$(writes)" "1:0"
: > "$CALLS"
expect "cancel: the running build" "$(cloudbuild_cancel trg-beta | jq -r .phase):$(writes)" "canceled:1"
: > "$CALLS"
( cloudbuild_cancel trg-alpha bld-alpha-2 ) >/dev/null 2>&1; expect "cancel: a finished build is refused" "$?:$(writes)" "1:0"
expect "logs: from the log bucket" "$(cloudbuild_logs trg-alpha 2 bld-alpha-2 | head -n 1)" Building
has "history: build time" "$(cloudbuild_history trg-alpha 20)" 120s

echo
[ "$fails" = 0 ] && echo "All Cloud Build tests passed." || { echo "$fails failed."; exit 1; }
