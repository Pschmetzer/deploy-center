#!/bin/bash
# Tests for providers/argocd.sh. No network: tests/lib/fake-curl.sh answers from
# tests/fixtures/argocd. Run: bash tests/providers/argocd.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
root="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export FIXTURES="$root/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_NO_GITHUB=1
cp tests/fixtures/argocd/config/providers.json "$tmp/config/"
# shellcheck source=/dev/null
. tests/fixtures/argocd/env
run() {  # run <shell code>: with deploys sourced
  : > "$CALLS"
  PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 \
    /bin/bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null
}
writes() { grep -cE '^curl (POST|PUT|PATCH|DELETE) ' "$CALLS"; }

l="$(run argocd_json)"
expect "list: namespace in the id, repo from an ssh address, HEAD is no branch" \
  "$(jq -c '[.[] | [.id, .repo, .ref, .phase, .auto, .rootDir]]' <<<"$l")" '[["team-a/api","example/api",null,"building",false,null],["web","example/web","main","ready",true,"deploy"]]'
expect "list: what is live comes from the history" "$(jq -c '.[1] | [.lastSha[0:4], .domain, .latestId]' <<<"$l")" '["bbbb","web.example.com","op1767348000"]'
expect "has: by name, also outside the argocd namespace" "$(run 'argocd_has api')" "team-a/api"

out="$(run 'argocd_deploy_json web --sha abc1234')"
expect "deploy: one sync request" "$(jq -c '[.id[0:2], .phase]' <<<"$out"):$(grep -c '^curl POST .*/applications/web/sync$' "$CALLS")" '["op","queued"]:1'
rm -rf "$tmp/config/locks"
run 'argocd_deploy_json team-a/api' >/dev/null; rc=$?
expect "deploy: refused while a sync runs, nothing sent" "$rc:$(writes):$(grep -c 'running already' "$tmp/err")" "1:0:1"
expect "status: a sync the server has not picked up yet is queued" "$(run "argocd_status web op$(date +%s)" | cut -f2)" "queued"
run "argocd_status web '../x'" >/dev/null; rc=$?
expect "status: an odd id is refused without a call" "$rc:$(grep -c . "$CALLS")" "1:0"
run 'argocd_json' >/dev/null; run "argocd_deploy_json '../x'" >/dev/null; rc=$?
expect "deploy: a name that climbs out of the path is refused without a call" "$rc:$(grep -c . "$CALLS")" "1:0"

run 'argocd_rollback web' >/dev/null; rc=$?
expect "rollback: refused while auto-sync is on" "$rc:$(writes):$(grep -c 'autodeploy-off' "$tmp/err")" "1:0:1"
expect "off: patches the sync policy" "$(run 'argocd_off web'):$(writes)" "Argo CD: web no longer syncs by itself:1"
expect "off: what was there is remembered" "$(jq -c .web "$tmp/config/argocd-off.json")" '{"prune":true}'
expect "on --dry-run: says so, changes nothing" "$(run 'argocd_on web --dry-run --json' | jq -c '[.on, .skipped]'):$(writes)" '[1,0]:0'
expect "on: put back and forgotten" "$(run 'argocd_on web' >/dev/null; writes):$(jq -c . "$tmp/config/argocd-off.json")" '1:{}'
expect "on: an app this tool did not turn off stays" "$(run 'argocd_on team-a/api' | grep -c 'stays as it is'):$(writes)" "1:0"

expect "cancel: the running sync" "$(run 'argocd_cancel team-a/api op1767351600' | jq -r .phase):$(grep -c '^curl DELETE ' "$CALLS")" "canceled:1"
run 'argocd_cancel team-a/api op1' >/dev/null; rc=$?
expect "cancel: another sync's id ends nothing" "$rc:$(writes)" "1:0"

# The token goes over https only.
ARGOCD_SERVER=http://argocd.example.com run argocd_json >/dev/null; rc=$?
expect "http is refused without a call" "$rc:$(grep -c . "$CALLS")" "1:0"

# Rollback with auto-sync off: the entry before the live one.
mkdir -p "$tmp/fx/argocd"; cp tests/fixtures/argocd/* "$tmp/fx/argocd/" 2>/dev/null
sed -i.bak 's/"automated":{"prune":true},//' "$tmp/fx/argocd/GET_api_v1_applications_web.json"
out="$(FIXTURES="$tmp/fx" run 'argocd_rollback web')"
expect "rollback: goes back one deployment" "$(jq -r .message <<<"$out"):$(grep -c '^curl POST .*/applications/web/rollback$' "$CALLS")" "Argo CD is going back to aaaaaaa:1"
# A named history entry is used when the application has it, else nothing changes.
first="$(jq -rn '[inputs] | .[0].status.history | sort_by(.id) | .[-1].id' < <(sed '$d' "$tmp/fx/argocd/GET_api_v1_applications_web.json"))"
rm -rf "$tmp/config/locks"
out="$(FIXTURES="$tmp/fx" run "argocd_rollback web $first")"; rc=$?
expect "rollback to a given entry: that one, not the one before" "$rc:$(jq -r .message <<<"$out"):$(writes)" "0:Argo CD is going back to bbbbbbb:1"
rm -rf "$tmp/config/locks"
for bad in 987654321 abc; do
  FIXTURES="$tmp/fx" run "argocd_rollback web $bad" >/dev/null; rc=$?
  expect "rollback to \"$bad\": refused, nothing sent" "$rc:$(writes):$(grep -c 'has no entry' "$tmp/err")" "1:0:1"
done
expect "history: a table, newest first" "$(run 'argocd_history web 5' | sed -n 2p | grep -c 'bbbbbbb.*manual.*30s')" "1"

# The log cannot be read from here: the message says where to look.
msg="$(run "argocd_logs web"; cat "$tmp/err")"
expect "logs: refused with the dashboard address" "$(printf '%s' "$msg" | grep -cF '/applications/argocd/web')" "1"
echo
if [ "$fails" = 0 ]; then echo "All Argo CD provider tests passed."; else echo "$fails failed."; exit 1; fi
