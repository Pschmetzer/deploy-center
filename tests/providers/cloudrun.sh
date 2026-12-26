#!/bin/bash
# Tests for providers/cloudrun.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/cloudrun). Run: bash tests/providers/cloudrun.sh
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
export CLOUDRUN_ACCESS_TOKEN="cr_secret_token_123" CLOUDRUN_PROJECT=example CLOUDRUN_REGIONS=europe-west1
: > "$CALLS"
# shellcheck source=../../providers/cloudrun.sh
. ./providers/cloudrun.sh

# success
expect "json: phases" "$(cloudrun_json | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","gamma":"failed"}'
expect "json: pinned traffic is not deployable" "$(cloudrun_json | jq -c 'map({(.name): .deployable}) | add')" '{"alpha":true,"beta":true,"gamma":false}'
expect "has: prints the id" "$(cloudrun_has alpha)" "alpha.europe-west1"
: > "$CALLS"
# The body that would be sent, kept by a stand-in for the PATCH.
d="$( cloudrun_patch() { printf '%s' "$2" > "$tmp/body"; cloudrun_call PATCH "$1" "$2"; }; cloudrun_deploy_json alpha.europe-west1 )"
expect "deploy: the operation" "$(echo "$d" | jq -c '[.id, .phase]')" '["op-1111","building"]'
expect "deploy: one PATCH of the template, a new revision forced" "$(grep -c '^curl PATCH .*/services/alpha?updateMask=template&forceNewRevision=true' "$CALLS")" "1"
expect "deploy: the image is pinned to the revision's digest, no revision name, env kept" \
  "$(jq -c '[(.template.containers[0].image | test("/app@sha256:(a1)+$")), (.template | has("revision")), .template.containers[0].env[0].name, has("traffic")]' "$tmp/body")" '[true,false,"GREETING",false]'
: > "$CALLS"
expect "rollback target: the newest ready revision before the live one" "$(cloudrun_rollback_target alpha.europe-west1 | jq -r .id)" "alpha-00001-xyz"
r="$( cloudrun_patch() { printf '%s' "$2" > "$tmp/body"; cloudrun_call PATCH "$1" "$2"; }; cloudrun_rollback alpha.europe-west1 )"
expect "rollback: all traffic to that revision" "$(echo "$r" | jq -r .id):$(jq -c '[.traffic[0].revision, .traffic[0].percent, has("template")]' "$tmp/body")" 'op-1111:["alpha-00001-xyz",100,false]'
# A named revision is used when it is a ready one of this service, else nothing changes. None named: as above.
# A second, older ready revision, so the named one is not the one picked without a name.
old="$tmp/fxr"; mkdir -p "$old"; cp -R tests/fixtures/cloudrun "$old/"
rl="$old/cloudrun/GET_v2_projects_example_locations_europe-west1_services_alpha_revisions_pageSize_100.json"
[ -f "$rl" ] || rl="$(grep -l 'alpha-00001-xyz' "$old"/cloudrun/GET_*revisions*.json | head -n 1)"
{ sed '$d' "$rl" | jq '.revisions += [(.revisions[] | select(.name | endswith("alpha-00001-xyz"))
  | .name |= sub("alpha-00001-xyz$"; "alpha-00000-old") | .createTime = "2026-01-01T00:00:00Z")]'; echo 200; } > "$rl.new" && mv "$rl.new" "$rl"
: > "$CALLS"; : > "$tmp/body"
r="$( cloudrun_patch() { printf '%s' "$2" > "$tmp/body"; cloudrun_call PATCH "$1" "$2"; }; FIXTURES="$old" cloudrun_rollback alpha.europe-west1 alpha-00000-old )"; rc=$?
expect "rollback to a given ready revision: that one" "$rc:$(jq -r '.traffic[0].revision' "$tmp/body")" "0:alpha-00000-old"
rm -rf "$DEPLOYS_CONFIG/locks"
for bad in alpha-99999-zzz alpha-00002-abc '../x'; do
  : > "$CALLS"; msg="$( (cloudrun_rollback alpha.europe-west1 "$bad") 2>&1 )"; rc=$?
  expect "rollback to \"$bad\": refused, nothing sent" "$rc:$(grep -c '^curl PATCH' "$CALLS")" "1:0"
  has "rollback to \"$bad\": says why" "$msg" "no ready revision"
  rm -rf "$DEPLOYS_CONFIG/locks"
done
expect "status: an operation that failed" "$(cloudrun_status alpha.europe-west1 op-2222)" "$(printf 'op-2222\tfailed\tFAILED')"
h="$(table() { cat; }; cloudrun_history alpha.europe-west1 2)"
expect "history: newest first" "$(echo "$h" | sed -n 2p)" "$(printf '2026-03-02 10:00\tCONDITION_RECONCILING\talpha-00002-abc')"
expect "the token is not in any logged call" "$(grep -c 'cr_secret_token_123' "$CALLS")" "0"

# errors
: > "$CALLS"; msg="$( (cloudrun_deploy_json gamma.europe-west1) 2>&1 )"; rc=$?
expect "deploy: pinned traffic is refused, nothing sent" "$rc:$(grep -c '^curl PATCH' "$CALLS")" "1:0"
has "deploy: says why" "$msg" "pinned"
: > "$CALLS"; msg="$( (cloudrun_deploy_json beta.europe-west1) 2>&1 )"; rc=$?
expect "deploy: a rollout in progress is refused" "$rc:$(grep -c '^curl PATCH' "$CALLS")" "1:0"
# No digest on the revision: a redeploy by tag could bring in another build.
fx="$tmp/fx"; mkdir -p "$fx"; cp -R tests/fixtures/cloudrun "$fx/"
rv="$fx/cloudrun/GET_v2_projects_example_locations_europe-west1_services_alpha_revisions_alpha-00002-abc.json"
{ sed '$d' "$rv" | jq 'del(.containerStatuses)'; echo 200; } > "$rv.new" && mv "$rv.new" "$rv"
: > "$CALLS"; msg="$( (FIXTURES="$fx" cloudrun_deploy_json alpha.europe-west1) 2>&1 )"; rc=$?
expect "deploy: without a digest nothing is sent" "$rc:$(grep -c '^curl PATCH' "$CALLS")" "1:0"
has "deploy: says so" "$msg" "digest"
for o in --sha --preview --no-cache; do
  : > "$CALLS"; msg="$( (cloudrun_deploy_json alpha.europe-west1 $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Cloud Run cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "a bad id never reaches the API" "$(: > "$CALLS"; (cloudrun_deploy_json 'a/b.europe-west1') >/dev/null 2>&1; echo "$?:$(grep -c '^curl' "$CALLS")")" "1:0"
expect "a bad region is refused" "$(CLOUDRUN_REGIONS='x/y' cloudrun_services 2>&1 | grep -c 'is not a region')" "1"
expect "doctor: a refused token is reported" "$(CURLSTUB=401 cloudrun_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

# An unclear failure says it may have started once, not twice (start_post prints it; the message must not repeat it).
rm -rf "$DEPLOYS_CONFIG/locks"; msg="$( (CURLFAIL_WRITES=502 cloudrun_deploy_json alpha.europe-west1) 2>&1 )"
expect "deploy: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
rm -rf "$DEPLOYS_CONFIG/locks"; msg="$( (CURLFAIL_WRITES=502 cloudrun_rollback alpha.europe-west1) 2>&1 )"
expect "rollback: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
echo
[ "$fails" = 0 ] && echo "All Cloud Run tests passed." || { echo "$fails failed."; exit 1; }
