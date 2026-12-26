#!/bin/bash
# Tests for providers/vercel.sh beyond the shared contract: a failing or odd answer must never
# break the whole list (the banner "jq: invalid JSON text passed to --argjson"), reads are asked
# again on a passing failure and writes never, a hung CLI ends, the team is never dropped.
# No network: vercel is tests/lib/fake-vercel.sh behind a wrapper. Run: bash tests/providers/vercel.sh
# Run it under /bin/bash too: macOS's bash 3.2 is where `${x:-{\}}` keeps its backslash.
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
root="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fx"
cp -R tests/fixtures/vercel "$tmp/fx/vercel"
cp tests/lib/fake-vercel.sh "$tmp/bin/vercel-fake"
# The wrapper in front of the stand-in. VFAIL: a path part whose call fails; VFAIL_ONCE=1 only the
# first time. VFAIL_MSG: what the CLI says then. VHANG: a path part whose call never answers.
cat > "$tmp/bin/vercel" <<'SH'
#!/bin/bash
if [ -n "${VHANG:-}" ] && [ "${1:-}" = api ] && case "${2:-}" in *"$VHANG"*) true;; *) false;; esac; then
  echo "vercel $* (hung)" >> "${CALLS:-/dev/null}"; exec /bin/sleep 30
fi
if [ -n "${VFAIL:-}" ] && [ "${1:-}" = api ] && case "${2:-}" in *"$VFAIL"*) true;; *) false;; esac; then
  if [ -z "${VFAIL_ONCE:-}" ] || [ ! -f "$VSTATE" ]; then
    : > "$VSTATE"; echo "vercel $* (failed)" >> "${CALLS:-/dev/null}"
    # VNEW: the file that is the newest-deploy list once a call has failed (the POST started a build after all).
    [ -z "${VNEW:-}" ] || cp "$VNEW" "$FIXTURES/vercel/GET_v6_deployments_app_alpha_limit_1.json"
    echo "${VFAIL_MSG:-Error: fetch failed}" >&2; exit 1
  fi
fi
# `vercel logs`: the file VLOG holds (the stand-in behind knows `vercel api` only).
if [ "${1:-}" = logs ]; then echo "vercel $*" >> "${CALLS:-/dev/null}"; cat "${VLOG:?}"; exit 0; fi
exec "$(dirname "$0")/vercel-fake" "$@"
SH
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export FIXTURES="$tmp/fx" CALLS="$tmp/calls.log" VSTATE="$tmp/vstate"
STUBPATH="$tmp/bin:/usr/bin:/bin"

lib() {  # lib <shell code>: the code with deploys sourced, under /bin/bash (bash 3.2 on macOS)
  rm -f "$VSTATE"
  ( PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 \
      /bin/bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null )
}
fresh() { rm -rf "$tmp/config"; mkdir -p "$tmp/config"; cp tests/fixtures/vercel/config/* "$tmp/config/"; : > "$CALLS"; }
export DEPLOYS_VERCEL_TEAM=team_fixture
calls() { grep -c -e "${1}" "$CALLS"; }

# --- the banner: the newest-deploys call fails, the list still comes ---
fresh
out="$(VFAIL=/v6/deployments lib 'vercel_json')"; rc=$?
expect "deployments call down: the list still comes" "$rc:$(echo "$out" | jq -r 'type' 2>&1):$(echo "$out" | jq length)" "0:array:4"
expect "deployments call down: no jq error" "$(grep -c 'jq:' "$tmp/err")" "0"
expect "deployments call down: marked partial, and said why" \
  "$(echo "$out" | jq -c '[.[].partial] | unique'):$(grep -c 'newest builds could not be read' "$tmp/err")" "[true]:1"
expect "deployments call down: the live state still shows" "$(echo "$out" | jq -r '.[] | select(.name == "alpha") | .phase')" "ready"
expect "deployments call down: a read is asked three times" "$(calls 'v6/deployments?limit=100')" "3"

fresh
out="$(VFAIL=/v6/deployments VFAIL_ONCE=1 lib 'vercel_json')"
expect "one blip: asked again, nothing missing" \
  "$(echo "$out" | jq -c '[(.[] | select(.name == "beta") | .phase), ([.[] | has("partial")] | any)]'):$(calls 'v6/deployments?limit=100')" '["building",false]:2'

# An answer that is not JSON (a proxy's login page with exit 0): partial, not an abort.
fresh
printf '<html>sign in</html>\n200\n' > "$tmp/fx/vercel/GET_v6_deployments_limit_100_target_production.json"
out="$(lib 'vercel_json')"; rc=$?
expect "HTML answer: the list still comes, partial" "$rc:$(echo "$out" | jq -c '[.[].partial] | unique'):$(grep -c 'jq:' "$tmp/err")" "0:[true]:0"
cp tests/fixtures/vercel/GET_v6_deployments_limit_100_target_production.json "$tmp/fx/vercel/"

# A GitLab commit counts as well as a GitHub one.
fresh
sed 's/"githubCommitSha":"a1a1a1a"/"gitlabCommitSha":"a1a1a1a"/' tests/fixtures/vercel/GET_v10_projects_limit_100.json > "$tmp/fx/vercel/GET_v10_projects_limit_100.json"
expect "a GitLab commit is the live commit" "$(lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | .lastSha')" "a1a1a1a"
cp tests/fixtures/vercel/GET_v10_projects_limit_100.json "$tmp/fx/vercel/"

# --- what is asked again, and what never ---
fresh
lib 'vercel_has nope' >/dev/null; rc=$?
expect "not found: exit 1, asked once (a 404 is an answer)" "$rc:$(calls 'v9/projects/nope')" "1:1"
fresh
VFAIL=/v9/projects/alpha lib 'vercel_has alpha' >/dev/null; rc=$?
expect "network down: _has says 2 (not \"not found\") with the reason" "$rc:$(grep -c 'fetch failed' "$tmp/err")" "2:1"
fresh
VFAIL=/v12/deployments lib 'vercel_cancel alpha dpl_x' >/dev/null; rc=$?
expect "a write is never repeated, and the reason is named" "$rc:$(calls 'v12/deployments'):$(grep -c 'fetch failed' "$tmp/err")" "1:1:1"
fresh
out="$(lib 'vercel_cli_previews alpha')"
expect "previews: newest per pull request or branch, production left out" "$(echo "$out" | jq -c '[.[] | [.id, .pr, .branch, .url, .phase]]')" \
  '[["dpl_p3","12","feat/cart","https://alpha-git-feat-cart.example.test","ready"],["dpl_p1",null,"fix/tax","https://alpha-git-fix-tax.example.test","failed"]]'
fresh
VFAIL=/v6/deployments VFAIL_MSG='Error: Not Found (404)' lib 'vercel_latest alpha' >/dev/null
expect "a 404 is not asked again" "$(calls 'v6/deployments?app=alpha')" "1"
fresh
VFAIL=/v6/deployments VFAIL_MSG='Error: Too Many Requests (429)' lib 'vercel_latest alpha' >/dev/null
expect "a 429 is asked again" "$(calls 'v6/deployments?app=alpha')" "3"

# A hung CLI ends: 142 after the time limit, said in words.
fresh
start=$(date +%s)
VHANG=/v13/deployments DEPLOYS_VERCEL_TIMEOUT=1 lib 'vercel_status alpha dpl_alpha2' >/dev/null; rc=$?
took=$(( $(date +%s) - start ))
expect "hung CLI: ends, and says it" "$([ "$took" -lt 15 ] && echo fast):$(grep -c 'no answer within 1 s' "$tmp/err")" "fast:1"
# A deploy POST without an answer (124 is what deploys' own time limit ends with) may have started a build.
for fail in 'return 124' 'echo "Error: HTTP 502" >&2; return 1'; do
  fresh
  lib 'vercel_api_write() { '"$fail"'; }; vercel_deploy_json alpha' >/dev/null; rc=$?
  expect "deploy, $fail: says it may have started, keeps the lock" "$rc:$(grep -c 'may have started anyway' "$tmp/err"):$(find "$tmp/config/locks" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | grep -c .)" "1:1:1"
done
fresh
lib 'vercel_api_write() { echo "Error: fetch failed" >&2; return 1; }; vercel_newest_id() { if [ -e "$TMPDIR/n" ]; then echo dpl_new; else : > "$TMPDIR/n"; echo dpl_old; fi; }; TMPDIR="$(mktemp -d)"; vercel_deploy_json alpha' >/dev/null
expect "deploy: a new build in the list is said" "$(grep -c 'may have started anyway' "$tmp/err")" 1
fresh
lib 'vercel_api_write() { echo "Error: Not allowed (403)" >&2; return 1; }; vercel_deploy_json alpha' >/dev/null
expect "deploy: a clear refusal frees the lock" "$(grep -c 'may have started' "$tmp/err"):$(find "$tmp/config/locks" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | grep -c .)" "0:0"

# --- BLOCKED (Vercel refuses to build, e.g. the commit author has no team access): failed, with the reason ---
blocked="$tmp/fx/vercel/GET_v13_deployments_dpl_alpha2.json"; cp "$blocked" "$tmp/status.bak"
printf '{"id":"dpl_alpha2","url":"alpha-2.vercel.app","readyState":"BLOCKED","readyStateReason":"the commit author has no access"}\n200\n' > "$blocked"
fresh
expect "BLOCKED: status says failed" "$(lib 'vercel_status alpha dpl_alpha2')" "$(printf 'dpl_alpha2\tfailed\tBLOCKED')"
expect "BLOCKED: status says why" "$(grep -c 'blocked this deploy: the commit author has no access. Check that the commit email' "$tmp/err")" "1"
expect "BLOCKED: the app gets the reason as its error" "$(lib 'vercel_cli_status dpl_alpha2' | jq -r '.state + ":" + .error')" "BLOCKED:the commit author has no access"
fresh; PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys watch alpha dpl_alpha2 </dev/null >/dev/null 2>"$tmp/err"; rc=$?
expect "BLOCKED: watch ends as failed and shows the reason" "$rc:$(grep -c 'the commit author has no access' "$tmp/err")" "1:1"
cp "$tmp/status.bak" "$blocked"

# --- a deploy's POST without a good answer: asked again only while the newest deploy is still the one from before ---
newest_any="$tmp/fx/vercel/GET_v6_deployments_app_alpha_limit_1.json"
one_deploy() { printf '{"deployments":[{"uid":"%s"}]}\n200\n' "$1"; }
posts() { calls '/v13/deployments.*--method POST'; }
locks() { find "$tmp/config/locks" -name "*vercel-alpha*" 2>/dev/null | wc -l | tr -d " "; }
start() { VFAIL=/v13/deployments lib 'vercel_start alpha "" ""' >/dev/null; }
fresh; one_deploy dpl_alpha1 > "$newest_any"; one_deploy dpl_new > "$tmp/after.json"
VNEW="$tmp/after.json" start; rc=$?
expect "POST failed, a new deploy is in the list: never sent twice" "$rc:$(posts)" "1:1"
fresh; one_deploy dpl_alpha1 > "$newest_any"
start; rc=$?
expect "POST failed, the list is unchanged: at most three tries, the lock goes" "$rc:$(posts):$(locks)" "1:3:0"
fresh; rm -f "$newest_any"
start; rc=$?
expect "POST failed, the list cannot be read: one try" "$rc:$(posts)" "1:1"
fresh; one_deploy dpl_alpha1 > "$newest_any"
VFAIL_MSG='Error: Bad request (400)' start; rc=$?
expect "POST refused (4xx): one try, the lock goes" "$rc:$(posts):$(locks)" "1:1:0"
fresh; rm -f "$newest_any"
VHANG=/v13/deployments DEPLOYS_VERCEL_TIMEOUT=1 lib 'vercel_start alpha "" ""' >/dev/null; rc=$?
expect "POST without an answer (a hung CLI): one try, the lock stays" \
  "$rc:$(calls '(hung)'):$(locks):$(grep -c 'may have started anyway' "$tmp/err")" "1:1:1:1"

# --- runtime logs: `vercel logs`, newest first as JSON lines, printed oldest first and masked ---
export VLOG="$tmp/runtime.jsonl"
cat > "$VLOG" <<'J'
{"type":"log","data":{"timestamp":1767312060000,"level":"error","requestMethod":"GET","requestPath":"/api/pay","message":"Unhandled: token=abcd1234efgh5678\n    at pay (api/pay.js:3)"}}
{"type":"log","data":{"timestamp":"2026-01-02T00:00:00Z","level":"info","requestMethod":"GET","requestPath":"/","message":"ok"}}
{"type":"summary","recordsReturned":2}
J
fresh
expect "runtime log: oldest first, one line per message line" "$(lib 'vercel_logs alpha 10 --runtime' | sed 's/ Unhandled.*//')" \
  "$(printf '2026-01-02T00:00:00Z info GET / ok\n2026-01-02T00:01:00Z error GET /api/pay\n    at pay (api/pay.js:3)')"
expect "runtime log: production of the team, the last hour, limited" \
  "$(calls 'logs --project alpha --environment production --since 1h --limit 10 --json --scope team_fixture')" "1"
expect "runtime log: the last n lines" "$(lib 'vercel_logs alpha 1 --runtime')" "    at pay (api/pay.js:3)"
fresh; out="$(PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys logs alpha --runtime </dev/null 2>"$tmp/err")"; rc=$?
expect "deploys logs --runtime: read, secrets masked" "$rc:$(echo "$out" | grep -c 'error GET /api/pay'):$(echo "$out" | grep -c abcd1234efgh5678)" "0:1:0"
printf 'Error: not a log\n' > "$VLOG"
lib 'vercel_logs alpha 10 --runtime' >/dev/null; rc=$?
expect "runtime log: an answer without a summary is an error" "$rc:$(grep -c 'could not read the runtime log of alpha' "$tmp/err")" "1:1"

# --- following a finished production build that does not serve yet: "built, not live", never "live" ---
ready() { printf '{"id":"dpl_alpha2","url":"alpha-2.vercel.app","readyState":"READY","target":"%s","readySubstate":"%s"}\n200\n' "$1" "$2" > "$blocked"; }
watch() { fresh; PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys watch alpha "$@" </dev/null >"$tmp/out" 2>"$tmp/err"; echo $?; }
ready production STAGED; fresh
expect "STAGED: phase stays ready, the raw state says it" "$(lib 'vercel_status alpha dpl_alpha2')" "$(printf 'dpl_alpha2\tready\tSTAGED')"
expect "STAGED: the app gets it too" "$(lib 'vercel_cli_status dpl_alpha2' | jq -r .state)" "STAGED"
rc="$(watch dpl_alpha2 --json)"
expect "STAGED: --json says failed, so follow never counts it as live" "$(jq -r '.phase + ":" + .state' "$tmp/out")" "failed:STAGED"
expect "STAGED: watch asks for a while, then built, not live, with promote" \
  "$rc:$(calls 'v13/deployments/dpl_alpha2'):$(grep -c 'built, not live.*deploys vercel promote alpha dpl_alpha2' "$tmp/err"):$(grep -c 'Live:' "$tmp/out")" "1:6:1:0"
ready preview STAGED; fresh
expect "STAGED is only said of production" "$(lib 'vercel_status alpha dpl_alpha2')" "$(printf 'dpl_alpha2\tready\tREADY')"
newest=GET_v6_deployments_app_alpha_limit_1_target_production.json
cp "$tmp/fx/vercel/$newest" "$tmp/newest.bak"
printf '{"deployments":[{"uid":"dpl_alpha2","state":"READY"}]}\n200\n' > "$tmp/fx/vercel/$newest"
ready production STAGED
rc="$(watch)"
expect "STAGED without a deploy id (verify watches so): not live" "$rc:$(grep -c 'built, not live' "$tmp/err")" "1:1"
cp "$tmp/newest.bak" "$tmp/fx/vercel/$newest"; cp "$tmp/status.bak" "$blocked"

# --- a finished build that does not serve (readySubstate STAGED) and promote ---
fx="$tmp/fx/vercel"; list=GET_v6_deployments_limit_100_target_production.json
v7=GET_v7_deployments_projectId_alpha_target_production_state_READY_limit_1.json
alpha_new() {  # alpha_new <readySubstate or ""> : alpha's newest ready build is not the live one
  jq -n --arg s "$1" '{deployments:[{uid:"dpl_alpha2",name:"alpha",state:"READY",created:1767312000000,meta:{}} + (if $s == "" then {} else {readySubstate:$s} end)]}' | { cat; echo 200; } > "$fx/$list"
}
staged() { lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | .staged // "-"'; }
checks() { lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | "\(.staged // "-"):\(.stagedChecks // "-")"'; }
fresh; alpha_new STAGED
expect "staged: the list says so; checks unreadable: none claimed" "$(staged):$(calls 'v7/deployments')" "dpl_alpha2:1"
printf '{"deployments":[{"uid":"dpl_alpha2","readySubstate":"STAGED","checks":{"deployment-alias":{"state":"failed"}}}]}\n200\n' > "$fx/$v7"
fresh; expect "staged: a failed deployment check is named" "$(checks)" "dpl_alpha2:failed"
printf '{"deployments":[{"uid":"dpl_alpha2","readySubstate":"STAGED","checksState":"running"}]}\n200\n' > "$fx/$v7"
fresh; expect "staged: checks still running" "$(checks)" "dpl_alpha2:pending"
# A deployment id of its own, so no other case reads these answers.
held() {  # held <more JSON fields>: the phase and state of a ready production build
  printf '{"id":"dpl_held","url":"alpha.example.app","readyState":"READY","target":"production",%s}\n200\n' "$1" > "$fx/GET_v13_deployments_dpl_held.json"
  fresh; lib 'vercel_status alpha dpl_held' | cut -f2,3 | tr '\t' '|'
}
expect "status: checks running, not over yet" "$(held '"readySubstate":"STAGED","checksState":"running"')" "building|READY, waiting for deployment checks"
expect "status: a failed check, built but not live" "$(held '"readySubstate":"STAGED","checksConclusion":"failed"')" "ready|READY, not live: a deployment check failed"
expect "status: promoted, the checks do not matter" "$(held '"readySubstate":"PROMOTED","checksConclusion":"failed"')" "ready|READY"
held '"readySubstate":"STAGED","checksConclusion":"failed"' >/dev/null
expect "status JSON for the app: the checks" "$(lib 'vercel_cli_status dpl_held' | jq -r .checks)" "failed"
out="$(PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" /bin/bash ./deploys watch vercel:alpha dpl_held --timeout 20s 2>&1 </dev/null)"; rc=$?
expect "watch: a held build warns and is not called Live" "$rc:$(echo "$out" | grep -c 'Live:'):$(echo "$out" | grep -c 'Warning: .*not live')" "0:0:1"
printf '{"deployments":[{"uid":"dpl_held","checksConclusion":"failed"}]}\n200\n' > "$fx/GET_v7_deployments_projectId_alpha_ids_dpl_held_limit_1.json"
fresh; lib 'vercel_cli_promote alpha dpl_held --dry-run' >/dev/null
expect "promote: warns about a failed check" "$(grep -c 'deployment check of dpl_held failed' "$tmp/err")" "1"
fresh; alpha_new PROMOTED
expect "rolled back (newest was promoted once): not staged" "$(staged):$(calls 'v7/deployments')" "-:0"
fresh; alpha_new ""; printf '{"deployments":[{"uid":"dpl_alpha2","readySubstate":"STAGED"}]}\n200\n' > "$fx/$v7"
expect "no substate in the list: asked once" "$(staged):$(calls 'v7/deployments')" "dpl_alpha2:1"
fresh; printf '{"deployments":[{"uid":"dpl_alpha2","readySubstate":"PROMOTED"}]}\n200\n' > "$fx/$v7"
expect "asked, promoted: no field" "$(lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | has("staged")')" "false"
printf '{"deployments":[{"uid":"dpl_alpha2","readySubstate":"STAGED"}]}\n200\n' > "$fx/$v7"
printf '{}\n201\n' > "$fx/POST_v10_projects_prj_alpha_promote_dpl_alpha2.json"
fresh; lib 'vercel_cli_promote alpha' >/dev/null; rc=$?
expect "promote without a terminal and without --yes: nothing sent" "$rc:$(calls '--method POST'):$(grep -c -- '--yes' "$tmp/err")" "1:0:1"
fresh; out="$(lib 'vercel_cli_promote alpha --dry-run')"
expect "promote --dry-run: names the build, sends nothing" "$(echo "$out" | grep -c dpl_alpha2):$(calls '--method POST')" "1:0"
fresh; lib 'vercel_cli_promote alpha --yes' >/dev/null; rc=$?
expect "promote --yes: one POST to the project id" "$rc:$(calls 'projects/prj_alpha/promote/dpl_alpha2.*--method POST')" "0:1"
# Through the CLI: --yes reaches promote (it was taken away before, so promote always refused).
fresh; PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" /bin/bash ./deploys vercel promote alpha dpl_alpha2 --yes </dev/null >/dev/null 2>&1; rc=$?
expect "deploys vercel promote --yes: sent" "$rc:$(calls 'projects/prj_alpha/promote/dpl_alpha2.*--method POST')" "0:1"
printf '{"deployments":[]}\n200\n' > "$fx/$v7"
fresh; lib 'vercel_cli_promote alpha --yes' >/dev/null; rc=$?
expect "promote: nothing staged, nothing sent" "$rc:$(calls '--method POST')" "1:0"
fresh; out="$(PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" DEPLOYS_READONLY=1 /bin/bash ./deploys vercel promote alpha --yes 2>&1)"; rc=$?
expect "promote in observer mode: refused" "$rc:$(echo "$out" | grep -c 'Observer mode'):$(calls '--method POST')" "1:1:0"
cp tests/fixtures/vercel/$list "$fx/"; rm -f "$fx/$v7" "$fx/POST_v10_projects_prj_alpha_promote_dpl_alpha2.json"

# --- resume a paused project ---
fresh
printf '{"id":"prj_alpha","name":"alpha","paused":true}\n200\n' > "$fx/GET_v9_projects_alpha.json"
printf '{}\n200\n' > "$fx/POST_v1_projects_prj_alpha_unpause.json"
lib 'vercel_cli_unpause alpha' >/dev/null; rc=$?
expect "unpause without a terminal and without --yes: nothing sent" "$rc:$(calls '--method POST')" "1:0"
fresh; lib 'vercel_cli_unpause alpha --yes' >/dev/null; rc=$?
expect "unpause --yes: one POST" "$rc:$(calls 'projects/prj_alpha/unpause.*--method POST')" "0:1"
fresh; out="$(lib 'DEPLOYS_JOURNAL="$DEPLOYS_CONFIG/j.jsonl"; vercel_cli_unpause alpha --yes >/dev/null; jq -r .result "$DEPLOYS_JOURNAL"')"
expect "unpause: journaled as a note, no deploy" "$out" "note"
printf '{"id":"prj_alpha","name":"alpha","paused":false}\n200\n' > "$fx/GET_v9_projects_alpha.json"
fresh; lib 'vercel_cli_unpause alpha --yes' >/dev/null
expect "not paused: nothing sent" "$(calls '--method POST')" "0"
cp tests/fixtures/vercel/GET_v9_projects_alpha.json "$fx/"

# --- rollback target and retention ---
fresh
printf '{"deployments":[{"uid":"dpl_alpha0","expiration":1767484800000}]}\n200\n' > "$fx/GET_v7_deployments_projectId_alpha_ids_dpl_alpha0_limit_1.json"
expect "expiry of a deploy, in seconds" "$(lib 'vercel_expires alpha dpl_alpha0')" "1767484800"
dry='vercel_rollback_target() { echo "{\"id\":\"dpl_alpha0\"}"; }; DEPLOYS_NOW=1767225600; date() { echo "$DEPLOYS_NOW"; }; rollback_dry vercel alpha alpha'
fresh; o="$(lib "$dry")"
expect "dry run: warns when the target is about to be removed" "$(echo "$o" | grep -c 'kept till 2026-01-04.*WARNING: gone in 3 days')" "1"
rm -f "$fx/GET_v7_deployments_projectId_alpha_ids_dpl_alpha0_limit_1.json"
fresh; o="$(lib "$dry")"
expect "dry run: no expiry, no line" "$(echo "$o" | grep -c 'kept till')" "0"

# --- the team is never dropped ---
fresh
out="$(DEPLOYS_VERCEL_TEAM="" VFAIL=/v2/teams lib 'vercel_call /v9/projects/alpha')"; rc=$?
expect "team unknown: no call without it" "$rc:$(grep -c 'v9/projects/alpha' "$CALLS")" "1:0"
expect "team unknown: the reason is the CLI's, not only \"log in\"" "$(grep -c 'fetch failed' "$tmp/err")" "1"
fresh
printf '{"teams":[{"id":"t1","slug":"a"},{"id":"t2","slug":"b"}]}\n200\n' > "$tmp/fx/vercel/GET_v2_teams.json"
DEPLOYS_VERCEL_TEAM="" lib 'vercel_off alpha' >/dev/null; rc=$?
expect "several teams: off stops, nothing sent" "$rc:$(grep -cE 'DELETE|/v9/projects/alpha' "$CALLS"):$(grep -c 'Several Vercel teams' "$tmp/err")" "1:0:1"
printf '{"error":{"code":"rate_limited"}}\n200\n' > "$tmp/fx/vercel/GET_v2_teams.json"
DEPLOYS_VERCEL_TEAM="" lib 'vercel_team' >/dev/null; rc=$?
expect "an answer without teams is not cached as \"no team\"" "$rc:$([ -e "$tmp/config/vercel-team" ] && echo cached || echo none)" "1:none"
rm -f "$tmp/fx/vercel/GET_v2_teams.json"

# --- off and on ---
fresh
printf '{"id":"prj_bb","name":"bb","link":{"type":"bitbucket","owner":"me","slug":"bb","productionBranch":"main"}}\n200\n' > "$tmp/fx/vercel/GET_v9_projects_bb.json"
lib 'vercel_off bb' >/dev/null; rc=$?
expect "repo not written down: stays connected" "$rc:$(grep -c 'DELETE' "$CALLS"):$(grep -c 'stays connected' "$tmp/err")" "1:0:1"
fresh
jq '. + {gl:{type:"gitlab", repo:"gitlab.com/grp/gl", projectId:7, ref:"main"}}' tests/fixtures/vercel/config/vercel-repos.json > "$tmp/config/vercel-repos.json"
printf '{}\n200\n' > "$tmp/fx/vercel/POST_v9_projects_gl_link.json"
# The body the stand-in was sent: the wrapper keeps it.
sed -i.bak 's|^exec "$(dirname "$0")/vercel-fake" "$@"|for a in "$@"; do [ "${p:-}" = --input ] \&\& cp "$a" "$CALLS.body"; p="$a"; done\nexec "$(dirname "$0")/vercel-fake" "$@"|' "$tmp/bin/vercel"
# main (#113): a GitLab link is connected again in Vercel's dashboard, nothing is POSTed.
: > "$CALLS"; out="$(lib 'vercel_on_one gl')"; rc=$?
expect "on: a GitLab project points to the dashboard" "$rc:$(grep -c 'Vercel dashboard' "$tmp/err"):$(calls 'POST')" "1:1:0"

# --- no `${x:-{\}}` anywhere here: under bash 3.2 that is the text {\} ---
expect "no \${x:-{\\}} default in providers/ or lib/githost.sh" \
  "$(grep -n ':-{\\}}' providers/*.sh lib/githost.sh | wc -l | tr -d ' ')" "0"

# --- PRV-020: 100 attempts of a busy project push the others out: further pages ---
fresh
fx="$tmp/fx/vercel"
jq -n '{deployments: [range(100) | {uid: "dpl_b\(.)", name: "beta", state: "READY", created: (1767312000000 - .), meta: {}}],
        pagination: {next: 1767000000000}}' | { cat; echo; echo 200; } > "$fx/GET_v6_deployments_limit_100_target_production.json"
printf '%s\n200\n' '{"deployments":[{"uid":"dpl_alpha9","name":"alpha","state":"BUILDING","created":1767200000000,"meta":{}},{"uid":"dpl_gamma9","name":"gamma","state":"READY","created":1767100000000,"meta":{}}],"pagination":{"next":null}}' \
  > "$fx/GET_v6_deployments_limit_100_target_production_until_1767000000000.json"
out="$(lib 'vercel_json')"
expect "a second page is read while a deployed project is missing" \
  "$(echo "$out" | jq -c '[.[] | select(.name == "alpha" or .name == "gamma") | [.name, .phase]]'):$(calls 'until=1767000000000')" '[["alpha","building"],["gamma","ready"]]:1'
printf '<html>sign in</html>\n200\n' > "$fx/GET_v6_deployments_limit_100_target_production_until_1767000000000.json"
fresh; out="$(lib 'vercel_json')"
expect "a follow page that is not a list: page one stays, partial" "$(echo "$out" | jq -c '[(.[] | select(.name == "beta") | .latestId), ([.[].partial] | unique)]')" '["dpl_b0",[true]]'
rm -f "$fx/GET_v6_deployments_limit_100_target_production_until_1767000000000.json"
fresh; out="$(lib 'vercel_json')"
expect "a follow page that fails: the list still comes, partial" "$(echo "$out" | jq -c '[length, ([.[].partial] | unique)]')" '[4,[true]]'
# A newest build whose commit Vercel does not name: not the commit of the live one (the Action would record the wrong commit).
printf '%s\n200\n' '{"deployments":[{"uid":"dpl_alpha9","name":"alpha","state":"READY","created":1767200000000,"meta":{}}]}' > "$fx/GET_v6_deployments_limit_100_target_production.json"
fresh; out="$(lib 'vercel_json')"
expect "latestSha: a newer build without a commit has none, the live one keeps its own" "$(echo "$out" | jq -c '.[] | select(.name == "alpha") | [.latestId, .latestSha, (.lastSha | type)]')" '["dpl_alpha9",null,"string"]'
cp tests/fixtures/vercel/GET_v6_deployments_limit_100_target_production.json "$fx/"
fresh; lib 'vercel_json' >/dev/null
expect "one page that is not full: no second one" "$(calls 'until=')" "0"

# --- Rolling Releases: asked only where the project has them set up ---
fresh
expect "no rolling release set up: not asked, no field" "$(lib 'vercel_json' | jq -c '[.[] | has("rollout")] | any'):$(calls 'rolling-release')" "false:0"
sed 's/"name": *"alpha"/&,"rollingRelease":{"target":"production"}/' tests/fixtures/vercel/GET_v10_projects_limit_100.json > "$fx/GET_v10_projects_limit_100.json"
rr="$fx/GET_v1_projects_alpha_rolling-release_state_ACTIVE.json"
printf '%s\n200\n' '{"rollingRelease":{"state":"ACTIVE","substate":null,"activeStage":{"index":0,"targetPercentage":10},"stages":[{},{},{}]}}' > "$rr"
fresh
expect "rolling release: percentage and stage on the row" "$(lib 'vercel_json' | jq -cS '.[] | select(.name == "alpha") | .rollout')" '{"paused":false,"percent":10,"stage":1,"stages":3}'
expect "rolling release: one read, no write" "$(calls 'rolling-release'):$(calls 'POST')" "1:0"
printf '%s\n200\n' '{"rollingRelease":null}' > "$rr"
fresh
expect "rolling release: none active, no field" "$(lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | has("rollout")')" "false"
fresh
expect "rolling release unreadable: said on the row" "$(VFAIL=rolling-release lib 'vercel_json' | jq -r '.[] | select(.name == "alpha") | .fetchWarn')" "rolling release could not be read"
cp tests/fixtures/vercel/GET_v10_projects_limit_100.json "$fx/"; rm -f "$rr"

# --- PRV-027: connected but not written down: shown, not deployable, nothing started ---
fresh
jq 'del(.alpha)' tests/fixtures/vercel/config/vercel-repos.json > "$tmp/config/vercel-repos.json"
expect "a live link alone is not deployable" "$(lib 'vercel_json' | jq -c '.[] | select(.name == "alpha") | [.deployable, .repoUnknown, .repo]')" '[false,true,"example/alpha"]'
expect "a written-down repo is not repoUnknown" "$(lib 'vercel_json' | jq -c '[.[] | select(.deployable) | .repoUnknown] | unique')" '[false]'
printf '%s\n200\n' '{"name":"alpha","link":{"type":"github","org":"example","repo":"alpha","repoId":42,"productionBranch":"trunk"}}' > "$fx/GET_v9_projects_alpha.json"
: > "$CALLS"; out="$(lib 'vercel_start alpha "" ""' 2>&1)"; rc=$?
expect "live link, nothing written down: refused, no POST" "$rc:$(grep -c 'no remembered repo' "$tmp/err"):$(calls 'POST')" "1:1:0"
cp tests/fixtures/vercel/GET_v9_projects_alpha.json "$fx/"

# --- FEA-110: autodeploy-on --dry-run lists what would be connected again, and writes nothing ---
fresh
out="$(lib 'vercel_on --all --dry-run --json')"; rc=$?
expect "FEA-110: --all --dry-run --json is a plan" "$rc:$(echo "$out" | jq -c '[.provider, .dryRun, (.items | type), (.on + .skipped == (.items | length))]')" '0:["vercel",true,"array",true]'
expect "FEA-110: only reads" "$(grep -cE -- '--method (POST|PATCH|PUT|DELETE)' "$CALLS")" 0
expect "FEA-110: each item says on, skip or already" "$(echo "$out" | jq -c '[.items[].action] | all(. == "on" or . == "skip" or . == "already")')" true
expect "FEA-110: _meta says onDryRun (older copies would really switch on)" "$(lib vercel_meta | jq .onDryRun)" true
out="$(lib 'vercel_on --all --dry-run')"
expect "FEA-110: the text form ends with nothing changed" "$(echo "$out" | tail -n 1)" "Dry run: nothing changed."

# --all connects only what was switched off here (offAt): a mapped or hand-disconnected project stays off.
fresh
out="$(lib 'vercel_projects() { echo "[{\"name\":\"ours\"},{\"name\":\"mine\"}]"; }; vercel_on_one() { echo "connect $1"; }
  printf "%s" "{\"ours\":{\"org\":\"me\",\"repo\":\"a\",\"offAt\":1},\"mine\":{\"org\":\"me\",\"repo\":\"b\"}}" > "$TMPDIR/r.json"; REPOS="$TMPDIR/r.json"; vercel_on --all
  vercel_on --all --dry-run --json')"
expect "on --all: only what was switched off here" "$(grep -o '^connect .*' <<< "$out" | tr '\n' ' '):$(grep -c 'mine stays off' <<< "$out")" "connect ours :1"
expect "on --all --dry-run: the same" "$(tail -n 1 <<< "$out" | jq -c '[.items[] | [.name, .action]]')" '[["ours","on"],["mine","skip"]]'

# --- FEA-042: a production build of a given commit must be on the remembered branch ---
# gh: compare <ref>...<sha> answers GHCMP (identical, behind, ahead, diverged); GHCMP=down fails.
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
echo "gh $*" >> "${CALLS:-/dev/null}"
case "$*" in *"/compare/"*) ;; *) exit 0 ;; esac   # the shared team file has its own gate (tests/team-tests.sh)
[ "${GHCMP:-}" != down ] || exit 1
[ "${GHCMP:-}" != 404 ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
echo "${GHCMP:-behind}"
SH
chmod +x "$tmp/bin/gh"
fresh
out="$(GHCMP=behind lib 'vercel_deploy_json alpha --sha abc1234def' | jq -r .id)"
expect "FEA-042: a commit on main is deployed" "$out:$(calls 'gh api repos/example/alpha/compare/main...abc1234def')" "dpl_alpha3:1"
fresh
GHCMP=diverged lib 'vercel_deploy_json alpha --sha abc1234def' >/dev/null; rc=$?
expect "FEA-042: a commit off the branch is refused, nothing sent" "$rc:$(calls '--method POST'):$(grep -c 'not on example/alpha main (diverged)' "$tmp/err")" "1:0:1"
fresh
out="$(GHCMP=ahead DEPLOYS_VERCEL_ANY_SHA=1 lib 'vercel_deploy_json alpha --sha abc1234def' | jq -r .id)"
expect "FEA-042: DEPLOYS_VERCEL_ANY_SHA=1 allows it, without asking" "$out:$(calls '/compare/')" "dpl_alpha3:0"
fresh
out="$(GHCMP=down lib 'vercel_deploy_json alpha --sha abc1234def' | jq -r .id)"
expect "FEA-042: GitHub not reachable: a warning, deployed" "$out:$(grep -c 'could not check' "$tmp/err")" "dpl_alpha3:1"
fresh
GHCMP=404 lib 'vercel_deploy_json alpha --sha abc1234def' >/dev/null; rc=$?
expect "FEA-042: a commit GitHub does not know there is refused" "$rc:$(calls '--method POST'):$(grep -c 'does not know abc1234' "$tmp/err")" "1:0:1"
fresh
GHCMP=diverged lib 'vercel_deploy_json alpha --preview --sha abc1234def' >/dev/null
expect "FEA-042: a preview is not checked" "$(calls '/compare/')" 0
rm -f "$tmp/bin/gh"

# --- rollback: the right base, the reason; cancel: the real state ---
RB="$tmp/fx/vercel/GET_v6_deployments_projectId_alpha_target_production_state_READY_limit_20.json"
fresh
printf '{"deployments":[{"uid":"dpl_n3","meta":{"githubCommitSha":"c3"}},{"uid":"dpl_alpha1","meta":{"githubCommitSha":"c2"}},{"uid":"dpl_o1","meta":{"githubCommitSha":"c1"}}]}\n200\n' > "$RB"
printf '{}\n200\n' > "$tmp/fx/vercel/POST_v1_projects_prj_alpha_rollback_dpl_o1.json"
out="$(lib 'vercel_rollback alpha')"; rc=$?
expect "rollback: relative to the live deployment, not the newest" "$rc:$(echo "$out" | jq -r .id)" "0:dpl_o1"
fresh
printf '{"deployments":[{"uid":"dpl_n3","meta":{"githubCommitSha":"c3"}},{"uid":"dpl_alpha1","meta":{"githubCommitSha":"c2"}},{"uid":"dpl_o1","createdAt":1700000000000,"isRollbackCandidate":true,"meta":{"githubCommitSha":"c1"}}]}\n200\n' > "$RB"
out="$(lib 'vercel_rollback_target alpha')"
expect "rollback target (--dry-run): the same one, nothing posted" "$(echo "$out" | jq -c '[.id, .sha, .createdAt, .wasLive, .liveId]'):$(calls '--method POST')" '["dpl_o1","c1",1700000000,true,"dpl_alpha1"]:0'
fresh
printf '{"deployments":[{"uid":"dpl_n3"},{"uid":"dpl_o1"}]}\n200\n' > "$RB"
lib 'vercel_rollback alpha' >/dev/null; rc=$?
expect "rollback: the live deployment is not in the list: refused, nothing posted" "$rc:$(calls '--method POST'):$(grep -c 'not among its 20 newest' "$tmp/err")" "1:0:1"
fresh
printf '{"deployments":[{"uid":"dpl_alpha1"},{"uid":"dpl_o1"}]}\n200\n' > "$RB"
printf '{"error":{"message":"Deployment is not promotable"}}\n400\n' > "$tmp/fx/vercel/POST_v1_projects_prj_alpha_rollback_dpl_o1.json"
lib 'vercel_rollback alpha' >/dev/null; rc=$?
expect "rollback: the API's reason is in the message" "$rc:$(grep -c 'not promotable' "$tmp/err")" "1:1"
# No answer from the rollback POST: it may have gone through, the lock stays; a clear refusal frees it.
fresh
printf '{"deployments":[{"uid":"dpl_alpha1"},{"uid":"dpl_o1"}]}\n200\n' > "$RB"
VFAIL=/rollback/ VFAIL_MSG="Error: HTTP 502" lib 'vercel_rollback alpha' >/dev/null 2>&1
expect "rollback: an unclear failure keeps the lock" "$(find "$tmp/config/locks" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | grep -c .)" 1
fresh
lib 'vercel_rollback alpha' >/dev/null 2>&1
expect "rollback: a clear refusal frees the lock" "$(find "$tmp/config/locks" -mindepth 1 -maxdepth 1 ! -name '.*' 2>/dev/null | grep -c .)" 0

fresh
printf '{"id":"dpl_x","readyState":"READY"}\n200\n' > "$tmp/fx/vercel/PATCH_v12_deployments_dpl_x_cancel.json"
lib 'vercel_cancel alpha dpl_x' >/dev/null; rc=$?
expect "cancel: an already finished deployment is not reported as canceled" "$rc:$(grep -c 'already READY' "$tmp/err")" "1:1"
printf '{"id":"dpl_x","readyState":"CANCELED"}\n200\n' > "$tmp/fx/vercel/PATCH_v12_deployments_dpl_x_cancel.json"
expect "cancel: a canceled one says so" "$(lib 'vercel_cancel alpha dpl_x')" '{"id":"dpl_x","state":"CANCELED","phase":"canceled"}'

# --- a project without any deployment: the contract's none line, and no 1970 date ---
fresh
printf '{"deployments":[]}\n200\n' > "$tmp/fx/vercel/GET_v6_deployments_app_delta_limit_1_target_production.json"
expect "latest: no deployment is none, none" "$(lib 'vercel_latest delta')" "$(printf 'none\t\tnone')"
expect "json: no production deploy has lastAt null" "$(lib 'vercel_json' | jq -c '.[] | select(.name == "delta") | .lastAt')" "null"

# --- the team check goes through vercel_run (token, time limit); names are encoded in queries ---
fresh
printf '{"id":"team_ok"}\n200\n' > "$tmp/fx/vercel/GET_v2_teams_team_ok.json"
expect "team: a known team is set" "$(lib 'vercel_cli_team team_ok'):$(cat "$tmp/config/vercel-team")" "Vercel team set to team_ok:team_ok"
printf '{"teams":[{"id":"t1","slug":"a","name":"Acme"},{"id":"team_ok","slug":"b"}]}\n200\n' > "$tmp/fx/vercel/GET_v2_teams_limit_100.json"
expect "team --list: every team, the chosen one marked, a missing name falls back to the slug" \
  "$(DEPLOYS_VERCEL_TEAM="" lib 'vercel_cli_team --list --json' | jq -c 'map([.id, .name, .current])')" '[["t1","Acme",false],["team_ok","b",true]]'
printf '{"error":{"code":"forbidden"}}\n200\n' > "$tmp/fx/vercel/GET_v2_teams_limit_100.json"
lib 'vercel_cli_team --list' >/dev/null 2>&1; rc=$?
expect "team --list: an answer without teams fails and keeps the choice" "$rc:$(cat "$tmp/config/vercel-team")" "1:team_ok"
lib 'vercel_latest "a&b"' >/dev/null
expect "latest: a name with & is encoded in the query" "$(grep -c 'app=a%26b&limit=1' "$CALLS")" "1"

# vercel_transient: a status in HTTP context is transient, a number that only looks like one is not (dpl_ab503cd, port 5432, 5000 ms)
for msg in "Error: HTTP 503 from the API" "status 429" "Error: fetch failed" "ECONNRESET"; do
  printf '%s\n' "$msg" > "$tmp/emsg"
  expect "transient: [$msg] is asked again" "$(lib 'vercel_transient 1 "'"$tmp"'/emsg" && echo yes || echo no')" "yes"
done
for msg in "Error: deployment dpl_ab503cd not found" "Error: could not bind port 5432" "Error: build took 5000 ms and failed" "Error: project prj_4291 is gone"; do
  printf '%s\n' "$msg" > "$tmp/emsg"
  expect "transient: [$msg] is not" "$(lib 'vercel_transient 1 "'"$tmp"'/emsg" && echo yes || echo no')" "no"
done

# An error answer is no list of variables; a project name with a slash never reaches the URL.
out="$(lib 'vercel_call() { echo "{\"error\":{\"code\":\"forbidden\"}}"; }; vercel_env_names prj_a; echo rc=$?; vercel_env_ages prj_a; echo rc=$?')"
expect "env names/ages: an error answer is a failure, not no variables" "$(echo "$out" | tr '\n' ' ')" "rc=1 rc=1 "
out="$(lib 'vercel_call() { echo "{\"envs\":[{\"key\":\"A\",\"target\":\"production\"}]}"; }; vercel_env_names prj_a | jq -c ".[0].targets"')"
expect "env names: a real list still reads" "$out" '["production"]'
out="$(lib 'vercel_cli_map "x/link" o/r --no-check; echo reached')"
expect "map: a name with a slash is refused" "$out:$(grep -c 'not a project name' "$tmp/err")" ":1"

: "$root"
echo; [ "$fails" = 0 ] && echo "All vercel tests passed." || { echo "$fails vercel tests failed."; exit 1; }
