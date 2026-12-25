#!/bin/bash
# Tests for providers/cloudbuild.sh. No network and no account: gcloud and sleep are stand-ins
# (tests/fixtures/cloudbuild/bin/gcloud). Run: bash tests/providers/cloudbuild.sh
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
cp tests/fixtures/cloudbuild/bin/gcloud "$tmp/bin/gcloud"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
export DEPLOYS_GCP_PROJECT=example-project DEPLOYS_GCP_REGION=europe-west1 IMPORTED="$tmp/imported.json"
: > "$CALLS"
# shellcheck source=../../providers/cloudbuild.sh
. ./providers/cloudbuild.sh
runs() { grep -c '^gcloud builds triggers run' "$CALLS"; }

expect "meta is one valid line" "$(cloudbuild_meta | jq -c '[.id, .defaultOn, .caps.off, .caps.sha, .caps.rollback]')" '["cloudbuild",false,true,true,false]'
out="$(cloudbuild_json)"
expect "json: phases" "$(echo "$out" | jq -c 'map({(.name): .phase}) | add')" '{"api":"ready","nightly":null,"shop":"building","web":"failed"}'
expect "json: a disabled trigger does not deploy on push" "$(echo "$out" | jq -c 'map({(.name): .auto}) | add')" '{"api":false,"nightly":true,"shop":true,"web":true}'
expect "json: repo and branch of each kind of trigger; a pattern is no branch" "$(echo "$out" | jq -c 'map([.name,.repo,.ref])')" \
  '[["api","example-org/api","release/v1"],["nightly","example-org/nightly","main"],["shop","example-org/shop","main"],["web","example-org/web",null]]'
expect "json: what is live is the newest successful build" "$(echo "$out" | jq -r '.[] | select(.name == "shop") | .lastSha')" "$(printf 'a%.0s' $(seq 40))"
expect "json: the Cloud Run service's address" "$(echo "$out" | jq -r '.[] | select(.name == "shop") | .url')" "https://shop-abc123-ew.a.run.app"
expect "has: name, id, unknown" "$(cloudbuild_has shop):$(cloudbuild_has trg-api):$(cloudbuild_has nope >/dev/null; echo $?)" "trg-shop:trg-api:1"

: > "$CALLS"
expect "off: says so" "$(cloudbuild_off shop)" "Google Cloud Build: the trigger shop is disabled."
expect "off: the trigger is imported again with disabled, the rest kept" "$(jq -c '[.id, .disabled, .github.name, .filename]' "$IMPORTED")" '["trg-shop",true,"shop","cloudbuild.yaml"]'
expect "on: enabled again" "$(cloudbuild_on api >/dev/null; jq -c .disabled "$IMPORTED")" "false"
: > "$CALLS"; (cloudbuild_off nope) >/dev/null 2>&1
expect "off: an unknown trigger changes nothing" "$(grep -c 'triggers import' "$CALLS")" "0"

: > "$CALLS"
d="$(cloudbuild_deploy_json trg-shop)"
expect "deploy: runs the trigger on its branch" "$(runs):$(grep -c -- '--branch=main' "$CALLS"):$(echo "$d" | jq -c '[.id, .phase]')" '1:1:["bld-shop-3","queued"]'
: > "$CALLS"; rm -rf "$tmp/config/locks"
sha="$(printf 'd%.0s' $(seq 40))"; cloudbuild_deploy_json trg-web --sha "$sha" >/dev/null
expect "deploy --sha: that commit" "$(grep -c -- "--sha=$sha" "$CALLS")" "1"
: > "$CALLS"; rm -rf "$tmp/config/locks"; (cloudbuild_deploy_json trg-web) >/dev/null 2>&1
expect "deploy: no single branch and no --sha starts nothing" "$?:$(runs)" "1:0"
: > "$CALLS"; rm -rf "$tmp/config/locks"; (cloudbuild_deploy_json trg-shop --sha abc1234) >/dev/null 2>&1
expect "deploy: a short sha is refused without a call" "$?:$(grep -c . "$CALLS")" "1:0"

expect "status" "$(cloudbuild_status trg-shop bld-shop-2)" "$(printf 'bld-shop-2\tbuilding\tWORKING')"
expect "latest: none" "$(cloudbuild_latest trg-night)" "$(printf 'none\t\tnone')"
: > "$CALLS"
expect "cancel: a running build" "$(cloudbuild_cancel trg-shop bld-shop-2 | jq -r .phase):$(grep -c '^gcloud builds cancel bld-shop-2' "$CALLS")" "canceled:1"
: > "$CALLS"; (cloudbuild_cancel trg-shop bld-shop-1) >/dev/null 2>&1
expect "cancel: a finished one is refused" "$?:$(grep -c '^gcloud builds cancel' "$CALLS")" "1:0"
expect "logs: the last lines, without control characters" "$(cloudbuild_logs trg-shop 2 | tr '\n' '|')" "step 1[31m|done|"
err="$(GCFAIL=1 cloudbuild_triggers 2>&1 >/dev/null)"
has "a refused call gives gcloud's reason" "$err" "PERMISSION_DENIED"
expect "doctor: refused" "$(GCFAIL=1 cloudbuild_doctor | jq -c '.keyOk')" "false"
(DEPLOYS_GCP_PROJECT='' DEPLOYS_GCP_REGION=''; cloudbuild_cli_set_project my-project us-central1 >/dev/null; printf '%s %s\n' "$(cloudbuild_project)" "$(cloudbuild_region)") > "$tmp/pr"
expect "set-project is remembered" "$(cat "$tmp/pr")" "my-project us-central1"

echo
[ "$fails" = 0 ] && echo "All Cloud Build tests passed." || { echo "$fails failed."; exit 1; }
