#!/bin/bash
# Deploy safety of the CLI: window rules that name projects, --force in a batch, cancel on hosts that answer
# in JSON, the exit code of a --wait timeout, the --timeout unit. A made-up platform in a copy of the
# program: no network, no real project, nothing is ever started for real.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL DEPLOYS_READONLY
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  auth*) exit 0 ;;
  # A repo gh can read, with no team file: what real gh says, so no rule of the team applies.
  *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  "api repos/acme/shop"|"api repos/acme/blog") echo '{"full_name":"x"}' ;;
  *check-runs*) echo '{"check_runs":[]}' ;;
  */status*) echo '{"state":"success","statuses":[]}' ;;
  */commits/main*) echo '{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","commit":{"committer":{"date":"2026-01-01T00:00:00Z"},"message":"change"}}' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"cancel":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","repo":"acme/shop","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true},{"id":"p2","name":"blog","repo":"acme/blog","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true}]'; }
zfake_has() { case "$1" in shop) echo p1;; blog) echo p2;; *) return 1;; esac; }
zfake_deploy_json() { if [ -e "$CALLS.held-$1" ]; then : > "$CONFIG_DIR/team-refused.$$"; exit 1; fi; [ ! -e "$CALLS.broken-$1" ] || exit 1; echo "deploy $1" >> "$CALLS"; echo "{\"id\":\"dpl_$1\",\"state\":\"building\"}"; }
zfake_cancel() { echo "cancel $*" >> "$CALLS"; echo '{}'; }
zfake_status() { printf 'dpl_p1\t%s\t%s\n' "${PHASE:-building}" "${PHASE:-BUILDING}"; }
zfake_latest() { printf 'dpl_p1\tbuilding\tBUILDING\n'; }
zfake_cli_latest() { case "${LATEST:-line}" in
  line) echo '{"id":"dpl_9","phase":"building","state":"BUILDING"}' ;;
  pretty) printf '{\n  "id": "dpl_9",\n  "phase": "queued",\n  "state": "QUEUED"\n}\n' ;;
  done) echo '{"id":"dpl_9","phase":"ready","state":"READY"}' ;;
  tab) printf 'dpl_9\tbuilding\tBUILDING\n' ;; esac; }
FAKE
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
fake() { bash "$app/deploys" "$@" $(yes_for "$@"); }
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
export CALLS="$tmp/calls"
calls() { sort "$CALLS" | tr '\n' ' '; }
reset() { : > "$CALLS"; : > "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_JOURNAL".* 2>/dev/null; }
export DEPLOYS_NOW="fri 16:00 2026-12-11"
rule() { echo '{"deny":[{"days":["fri"],"projects":["shop"],"reason":"payday"}]}' > "$DEPLOYS_CONFIG/window.json"; }

# --- a window rule that names a project ---
rule; reset
expect "the made-up projects have changes" "$(fake deploy-changed --json 2>/dev/null | jq -r '[.[].name] | sort | join(" ")')" "blog shop"
out="$(fake deploy-changed --yes 2>&1)"
expect "deploy-changed --yes: a project rule holds" "$(calls)" "deploy p2 "
case "$out" in *"shop skipped: the deploy window says \"payday\""*) ok "deploy-changed --yes: says why shop is skipped" ;; *) fail "deploy-changed --yes: says why shop is skipped" "$out" ;; esac
reset; fake deploy-changed --yes --when-green >/dev/null 2>&1
expect "deploy-changed --when-green: a project rule holds" "$(calls)" "deploy p2 "
reset; fake deploy zfake:shop >/dev/null 2>&1; rc=$?
expect "deploy platform:name: a project rule holds" "$rc:$(calls)" "1:"
printf '{"site":["zfake:blog","zfake:shop"]}' > "$DEPLOYS_CONFIG/groups.json"
reset; fake group run site --yes >/dev/null 2>&1; rc=$?
expect "a group with platform:name members: a project rule holds" "$rc:$(calls)" "1:"

# --- a project the approval rule holds (team_gate leaves this mark) is skipped, not a failed start ---
rm -f "$DEPLOYS_CONFIG/window.json"; reset; : > "$CALLS.held-p1"
out="$(fake deploy-changed --yes 2>&1)"; rc=$?
expect "held by approvals: exit 0, the other one starts" "$rc:$(calls)" "0:deploy p2 "
case "$out" in *"shop skipped: held by the approval rule"*"1 started, 0 failed to start, 1 skipped."*) ok "held by approvals: listed as skipped" ;; *) fail "held by approvals: listed as skipped" "$out" ;; esac
expect "held by approvals: no failed start in the journal" "$(jq -r 'select(.name == "shop" and .result == "failed") | .name' "$DEPLOYS_JOURNAL" | wc -l | tr -d ' ')" "0"
reset; fake deploy-changed --yes --strict >/dev/null 2>&1; rc=$?
expect "held by approvals with --strict: exit 2" "$rc" "2"
rm -f "$CALLS.held-p1"; reset; : > "$CALLS.broken-p1"
out="$(fake deploy-changed --yes 2>&1)"; rc=$?
expect "a real failed start still ends with 1" "$rc:$(echo "$out" | grep -c '1 started, 1 failed to start')" "1:1"
rm -f "$CALLS.broken-p1"; rule

# --- --force: only what was closed is journaled as forced ---
forced_of() { jq -r --arg n "$1" 'select(.name == $n and .result == "forced") | .name' "$DEPLOYS_JOURNAL" | wc -l | tr -d ' '; }
normal_of() { jq -r --arg n "$1" 'select(.name == $n and .result == "other") | (.detail | capture("(?<id>dpl_[a-z0-9]+)").id)' "$DEPLOYS_JOURNAL"; }
reset; fake deploy-changed --yes --force hotfix >/dev/null 2>&1
expect "deploy-changed --force: the closed one is forced" "$(forced_of shop)" 1
expect "deploy-changed --force: the open one is not" "$(forced_of blog)" 0
expect "deploy-changed --force: the open one has its normal entry" "$(normal_of blog)" "dpl_p2"
rm -f "$DEPLOYS_CONFIG/window.json"; fake lock shop "frozen for now" >/dev/null 2>&1
reset; fake deploy-changed --yes --force hotfix >/dev/null 2>&1
expect "deploy-changed --force over a lock: the open one is not forced" "$(forced_of shop):$(forced_of blog):$(normal_of blog)" "1:0:dpl_p2"
fake unlock shop >/dev/null 2>&1

# --- cancel without an id, on a host whose latest answers in JSON ---
for shape in line pretty tab; do
  reset; LATEST="$shape" fake cancel shop >/dev/null 2>&1; rc=$?
  expect "cancel without an id ($shape)" "$rc:$(calls)" "0:cancel p1 dpl_9 "
done
reset; LATEST="done" fake cancel shop >/dev/null 2>&1; rc=$?
expect "cancel without an id: a finished deploy is refused" "$rc:$(calls)" "1:"

# --- deploy --wait --timeout: exit 4, as watch ---
reset; out="$(fake deploy shop --wait --timeout 0s 2>&1)"; rc=$?
expect "deploy --wait --timeout: exit 4" "$rc" 4
case "$out" in *"did not go live"*) fail "deploy --wait --timeout: not called a failure" "$out" ;; *) ok "deploy --wait --timeout: not called a failure" ;; esac
expect "a timed out wait writes no result" "$(jq -s '[.[] | select(.followUp)] | length' "$DEPLOYS_JOURNAL")" 0
# --- the journal says how a waited deploy ended, how long it took, which deploy and commit ---
reset; PHASE=ready fake deploy blog --wait --sha abcdef1234567 >/dev/null 2>&1
expect "deploy --wait: a result line with id, commit and time" \
  "$(jq -rs '[.[] | select(.followUp)][0] | [.result, .deployId, .sha, (.seconds | type)] | join(" ")' "$DEPLOYS_JOURNAL")" "live dpl_p2 abcdef1234567 number"
reset; PHASE=failed fake deploy blog --wait >/dev/null 2>&1
expect "deploy --wait: a failed build" "$(jq -rs '[.[] | select(.followUp) | .result] | join(" ")' "$DEPLOYS_JOURNAL")" "failed"
expect "the follow-up is no second deploy" "$(fake report --json 2>/dev/null | jq -c '.deploys')" "1"

# --- vercel deploy --timeout takes 30m ---
printf '\nvercel_start() { echo "{\\"id\\":\\"dpl_v\\",\\"url\\":\\"x\\",\\"state\\":\\"BUILDING\\"}"; }\n' >> "$app/providers/vercel.sh"
printf '{"enabled":["vercel"]}' > "$DEPLOYS_CONFIG/providers.json"
fake vercel map shop acme/shop main --no-check >/dev/null 2>&1
out="$(fake vercel deploy shop --timeout 30m 2>&1)"; rc=$?
expect "vercel deploy --timeout 30m is taken" "$rc:$(echo "$out" | grep -c 'deploy started')" "0:1"
fake vercel deploy shop --timeout soon >/dev/null 2>&1; expect "vercel deploy --timeout soon is refused" "$?" 2

# --- without --yes and without a terminal nothing starts, stops or goes back ---
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"; rm -f "$DEPLOYS_CONFIG/window.json"
for c in "deploy shop" "deploy shop --preview" "deploy shop --wait" "cancel shop" "cancel zfake:shop dpl_p1" "zfake deploy shop" "zfake cancel shop dpl_p1"; do
  reset; out="$(bash "$app/deploys" $c 2>&1 </dev/null)"; rc=$?
  expect "no --yes: deploys $c is refused" "$rc:$(calls):$(grep -c -- '--yes' <<<"$out")" "1::1"
done
reset; bash "$app/deploys" deploy shop --dry-run >/dev/null 2>&1 </dev/null; expect "no --yes: a dry run is free" "$?:$(calls)" "0:"
reset; bash "$app/deploys" deploy shop --yes >/dev/null 2>&1 </dev/null; expect "--yes: the start happens" "$(calls)" "deploy p1 "
reset; bash "$app/deploys" cancel shop dpl_p1 --yes >/dev/null 2>&1 </dev/null; expect "--yes: the cancel happens" "$(calls)" "cancel p1 dpl_p1 "

# --- changed for one project of one platform (the MCP server's question): no other host is read ---
sed 's/zfake/zother/g; s/zother_json() {/zother_json() { : > "$CALLS.other-read";/' "$app/providers/zfake.sh" > "$app/providers/zother.sh"
printf '{"enabled":["zfake","zother"]}' > "$DEPLOYS_CONFIG/providers.json"; printf 'kept\t1\n' > "$DEPLOYS_CONFIG/waiting"; rm -f "$CALLS.other-read"
out="$(bash "$app/deploys" changed --json --platform zfake --one shop 2>/dev/null | jq -r '[.[] | "\(.platform):\(.name)"] | join(" ")')"
expect "changed --platform --one: that project only" "$out" "zfake:shop"
[ ! -e "$CALLS.other-read" ] && ok "changed --platform --one: the other platform is not read" || fail "changed --platform --one: the other platform is not read" "it was"
expect "changed --platform --one: the list of what waits is left as it was" "$(cat "$DEPLOYS_CONFIG/waiting")" "$(printf 'kept\t1')"

echo; [ "$fails" = 0 ] && echo "cli-deploy-safety: all passed" || echo "cli-deploy-safety: $fails failed"
[ "$fails" = 0 ]
