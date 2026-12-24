#!/bin/bash
# Tests for the nightly batch options of deploy-changed: --skip-failed and --between (and their pass-through
# in plan and schedule daily). Fakes only: no network, no launchd, no real HOME. Run: tests/nightbatch-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/j.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e

# --- between_ok / between_valid ---
expect "between: inside" "$(between_ok 03:00-05:00 0330 && echo in || echo out)" "in"
expect "between: the end is outside" "$(between_ok 03:00-05:00 0500 && echo in || echo out)" "out"
expect "between: a late run at 09:00 is outside" "$(between_ok 03:00-05:00 0900 && echo in || echo out)" "out"
expect "between: over midnight, 23:30 is inside" "$(between_ok 23:00-02:00 2330 && echo in || echo out)" "in"
expect "between: over midnight, 01:59 is inside" "$(between_ok 23:00-02:00 0159 && echo in || echo out)" "in"
expect "between: over midnight, 12:00 is outside" "$(between_ok 23:00-02:00 1200 && echo in || echo out)" "out"
for bad in "" "3:00-5:00" "25:00-05:00" "03:00-03:00" "03:00" "03:60-05:00" "x"; do
  expect "between_valid: [$bad] is refused" "$(between_valid "$bad" && echo yes || echo no)" "no"
done
expect "between_valid: 03:00-05:00" "$(between_valid 03:00-05:00 && echo yes || echo no)" "yes"

# --- skip_failed: failed at the same commit waits, a newer commit goes ---
list='[
 {"platform":"vercel","name":"shop","latestState":"ERROR","latestSha":"aaaaaaa1","headSha":"aaaaaaa1"},
 {"platform":"vercel","name":"blog","latestState":"ERROR","latestSha":"bbbbbbb1","headSha":"bbbbbbb2"},
 {"platform":"vercel","name":"docs","latestState":"READY","latestSha":"ccccccc1","headSha":"ccccccc2"},
 {"platform":"render","name":"api","lastState":"build_failed","latestSha":null,"headSha":"ddddddd2"},
 {"platform":"render","name":"jobs","lastState":"update_failed","latestSha":"eeeeeee1","headSha":"eeeeeee1"},
 {"platform":"render","name":"mail","lastState":"live","latestSha":"fffffff1","headSha":"fffffff2"}]'
failskip="[]"; skip_failed all
expect "skip_failed: what still goes" "$(echo "$list" | jq -c '[.[].name]')" '["blog","docs","mail"]'
expect "skip_failed: what waits" "$(echo "$failskip" | jq -c '[.[].name]')" '["shop","api","jobs"]'
expect "skip_failed: the rows say would-skip and why" "$(echo "$failskip" | jq -r '.[0] | .action + "|" + .reason')" "would-skip|its last build failed at aaaaaaa and nothing is new since"
expect "skip_failed: an unknown commit is named so" "$(echo "$failskip" | jq -r '.[1].reason')" "its last build failed and its commit is not known"

# --- lib/shafail.sh: the same failed commit is never built again by itself (deploy, deploy-changed, autofix, autoship) ---
rm -f "$DEPLOYS_CONFIG/failed-shas.json"
broke=1111111aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; fix=2222222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
shafail_learn "[{\"platform\":\"vercel\",\"name\":\"shop\",\"latestState\":\"ERROR\",\"latestSha\":\"$broke\",\"lastSha\":\"0000000\",\"headSha\":\"$broke\"},
  {\"platform\":\"vercel\",\"name\":\"docs\",\"latestState\":\"READY\",\"latestSha\":\"$fix\",\"headSha\":\"$fix\"}]"
expect "shafail: a failed commit is remembered" "$(shafail_hit vercel shop "$broke")" "$broke"
expect "shafail: a short sha matches too" "$(shafail_hit vercel shop 1111111 >/dev/null && echo hit)" "hit"
expect "shafail: another commit of the project is not held" "$(shafail_hit vercel shop "$fix" >/dev/null && echo hit || echo free)" "free"
expect "shafail: another project is not held" "$(shafail_hit vercel docs "$broke" >/dev/null && echo hit || echo free)" "free"
expect "shafail: a green build learns nothing" "$(jq -c 'keys' "$DEPLOYS_CONFIG/failed-shas.json")" '["vercel/shop"]'
# deploy-changed (skip_failed by default): the head that failed waits, even after a later build of another commit.
list="[{\"platform\":\"vercel\",\"name\":\"shop\",\"latestState\":\"READY\",\"latestSha\":\"3333333\",\"headSha\":\"$broke\"},
  {\"platform\":\"vercel\",\"name\":\"docs\",\"latestState\":\"READY\",\"latestSha\":\"$fix\",\"headSha\":\"4444444\"}]"
failskip="[]"; skip_failed
expect "deploy-changed: a remembered failed head is skipped" "$(echo "$failskip" | jq -c '[.[].name]')" '["shop"]'
expect "deploy-changed: and says why" "$(echo "$failskip" | jq -r '.[0].reason')" 'its build of 1111111 failed before; a new commit or --force "why" builds it'
expect "deploy-changed: the rest still goes" "$(echo "$list" | jq -c '[.[].name]')" '["docs"]'
# Without --skip-failed a failed build of an unknown commit is not held back (a fix may be the head); with it, it is.
list='[{"platform":"render","name":"api","lastState":"build_failed","latestSha":null,"headSha":"ddddddd2"}]'
failskip="[]"; skip_failed
expect "deploy-changed: an unknown failed commit goes by default" "$(echo "$list" | jq -c '[.[].name]')" '["api"]'
failskip="[]"; skip_failed all
expect "deploy-changed --skip-failed: an unknown failed commit waits" "$(echo "$failskip" | jq -c '[.[].name]')" '["api"]'
# deploy and autofix's redeploy: refused before anything is asked or started; --force "why" lets it through.
mkdir -p "$tmp/fake"; printf '#!/bin/bash\necho "$*" >> "%s"\necho "[{\\"name\\":\\"shop\\",\\"headSha\\":\\"%s\\"}]"\n' "$tmp/fake/calls" "$broke" > "$tmp/fake/deploys"; chmod +x "$tmp/fake/deploys"
SELF_WAS="$SELF"; SELF="$tmp/fake/deploys"; : > "$tmp/fake/calls"
err="$(forced=0 shafail_gate vercel shop "$broke" 2>&1)"; rc=$?
expect "deploy --sha <failed>: refused" "$rc:$(grep -c 'failed to build at 1111111 before' <<<"$err")" "1:1"
expect "deploy --preview <failed>: a preview is not held" "$(shafail_gate vercel shop "$broke" 1 2>/dev/null && echo go)" "go"
expect "deploy without --sha: the head is read and refused" "$(shafail_gate vercel shop "" 2>/dev/null && echo go || echo held):$(grep -c 'vercel json' "$tmp/fake/calls")" "held:1"
: > "$tmp/fake/calls"
expect "deploy without --sha: nothing remembered, nothing read" "$(shafail_gate vercel docs "" 2>/dev/null && echo go):$(wc -l < "$tmp/fake/calls" | tr -d ' ')" "go:0"
expect "autofix redeploy of a failed commit: not started" "$(af_deploy vercel shop "$broke" >/dev/null 2>&1 && echo started || echo held):$(grep -c deploy-json "$tmp/fake/calls")" "held:0"
expect "autofix redeploy of a new commit: started" "$(af_deploy vercel shop "$fix" >/dev/null 2>&1 && echo started):$(grep -c deploy-json "$tmp/fake/calls")" "started:1"
expect "--force \"why\": the failed commit is built again" "$(forced=1 shafail_gate vercel shop "$broke" 2>/dev/null && echo go)" "go"
SELF="$SELF_WAS"
# autoship counts a head that failed before as tried.
expect "autoship: a failed head is already-tried" "$(autoship_decide "{\"changed\":true,\"building\":false,\"problem\":null,\"headSha\":\"$broke\",\"compare\":{\"status\":\"ahead\",\"total\":1,\"commits\":[{\"sha\":\"$broke\",\"message\":\"docs: a\",\"at\":\"2020-01-01T00:00:00Z\"}]},\"preview\":{\"verdict\":\"ok\",\"blockers\":[],\"commits\":{\"count\":1}}}" '{"patterns":["^docs:"],"quietMinutes":0,"maxPerDay":3}' 0 "$(shafail_hit vercel shop "$broke")" "$(date +%s)" | jq -r .code)" "already-tried"
# Live after all (a forced build that worked): forgotten.
shafail_learn "[{\"platform\":\"vercel\",\"name\":\"shop\",\"latestState\":\"READY\",\"latestSha\":\"$broke\",\"lastSha\":\"$broke\",\"headSha\":\"$broke\"}]"
expect "shafail: a commit that went live is forgotten" "$(shafail_hit vercel shop "$broke" >/dev/null && echo hit || echo free)" "free"

# --- a commit a rollback took off production is not built again by itself (rolled-back.json) ---
rm -f "$DEPLOYS_CONFIG/failed-shas.json" "$DEPLOYS_CONFIG/rolled-back.json"
printf '#!/bin/bash\necho "$*" >> "%s"\necho "[{\\"name\\":\\"shop\\",\\"id\\":\\"shop\\",\\"lastSha\\":\\"%s\\"}]"\n' "$tmp/fake/calls" "$broke" > "$tmp/fake/deploys"
SELF="$tmp/fake/deploys"; : > "$tmp/fake/calls"
rolledback_remember vercel shop shop
SELF="$SELF_WAS"
expect "rollback: the commit that was live is noted" "$(jq -c '.["vercel/shop"] | keys' "$DEPLOYS_CONFIG/rolled-back.json" 2>/dev/null)" "[\"$broke\"]"
rows="[{\"platform\":\"vercel\",\"name\":\"shop\",\"latestState\":\"READY\",\"latestSha\":\"$broke\",\"lastSha\":\"0000000\",\"headSha\":\"$broke\"}]"
list="$rows"; failskip="[]"; skip_failed
expect "rollback: deploy-changed leaves that commit out and says why" "$(echo "$list" | jq length):$(echo "$failskip" | jq -r '.[0].reason')" \
  "0:1111111 was rolled back; a new commit, or deploying it on its own, starts it"
shafail_learn "$rows"; list="$rows"; failskip="[]"; skip_failed all
expect "rollback: a later green build does not forget it" "$(echo "$failskip" | jq -c '[.[].name]')" '["shop"]'
expect "rollback: deploying it on its own is not held" "$(forced=0 shafail_gate vercel shop "$broke" 2>/dev/null && echo go)" "go"
list="${rows//\"headSha\":\"$broke\"/\"headSha\":\"$fix\"}"; failskip="[]"; skip_failed
expect "rollback: a newer commit goes" "$(echo "$list" | jq -c '[.[].name]')" '["shop"]'

# --- deploy-changed: --between outside starts nothing (checked before any platform is asked) ---
if [ "$(date +%H%M)" != 0000 ]; then
  out="$(env -u DEPLOYS_LIB bash ./deploys deploy-changed --yes --between 00:00-00:01 2>&1)"; rc=$?
  expect "deploy-changed --between outside: nothing started, exit 0" "$rc:$(grep -c 'nothing was started' <<<"$out")" "0:1"
fi
rc=0; env -u DEPLOYS_LIB bash ./deploys deploy-changed --between 3-5 >/dev/null 2>&1 || rc=$?
expect "deploy-changed --between with a bad time: refused" "$rc" "2"

# --- schedule daily: the new options go into the job ---
mkdir -p "$tmp/lc" "$tmp/agents"
printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys schedule daily 03:00 --when-green --skip-failed --between 03:00-05:00 >/dev/null 2>&1
plist="$tmp/agents/app.deploycenter.daily.plist"
expect "schedule daily: --skip-failed and --between are in the job" \
  "$(grep -c '<string>deploy-changed</string><string>--yes</string><string>--when-green</string><string>--skip-failed</string><string>--between</string><string>03:00-05:00</string>' "$plist" 2>/dev/null)" "1"
rc=0; PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys schedule daily 03:00 --between 5-3 >/dev/null 2>&1 || rc=$?
expect "schedule daily: a bad --between is refused" "$rc" "2"

echo
[ "$fails" = 0 ] && echo "all nightbatch tests passed" || { echo "$fails nightbatch test(s) failed"; exit 1; }
