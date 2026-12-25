#!/bin/bash
# Tests for providers/railway.sh. No network and no account: curl (a wrapper that logs the JSON
# body, then tests/lib/fake-curl.sh answers from tests/fixtures/railway), security and sleep are
# stand-ins. Run: bash tests/providers/railway.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
# The security stand-in reads stdin: never wait on a terminal.
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
bodies() { grep '^body ' "$CALLS" | sed 's/^body //'; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/real"
cp tests/lib/fake-curl.sh "$tmp/real/curl"
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
# Logs the body (the file behind --data-binary @file) and the arguments, then answers like fake-curl.
cfg="$(cat)"; prev=""; body=""
for a in "$@"; do [ "$prev" = --data-binary ] && body="$(cat "${a#@}")"; prev="$a"; done
echo "body $body" >> "$CALLS"; echo "args $*" >> "$CALLS"
# SWAP: a fixture that takes over once the redeploy mutation has gone out (the new deployment appears).
case "$body" in *serviceInstanceRedeploy*|*serviceInstanceDeployV2*|*deploymentRollback*) [ ! -f "${SWAP:-/nonexistent}" ] || cp "$SWAP" "$FIXTURES/railway/POST_graphql_v2.json" ;; esac
# PAGE2: the answer (body, newline, status) for a request that asks for the page after cursor c2.
case "$body" in *'"a":"c2"'*) [ ! -f "${PAGE2:-/nonexistent}" ] || { cat "$PAGE2"; exit 0; } ;; esac
# SVC2: the answer for the query that reads a project's services after the first page.
case "$body" in *'project(id:'*) [ ! -f "${SVC2:-/nonexistent}" ] || { cat "$SVC2"; exit 0; } ;; esac
# TRIG: the deployment triggers of the service (a file); deleting empties it, creating is noted in the log.
case "$body" in
  *deploymentTriggerDelete*) echo '{"data":{"deploymentTriggers":{"edges":[]}}}' > "$TRIG"; printf '%s\n200' '{"data":{"deploymentTriggerDelete":true}}'; exit 0 ;;
  *deploymentTriggerCreate*) printf '%s\n200' '{"data":{"deploymentTriggerCreate":{"id":"trig-new"}}}'; exit 0 ;;
  *'deploymentTriggers('*) [ ! -f "${TRIG:-/nonexistent}" ] || { cat "$TRIG"; printf '\n200'; exit 0; } ;;
esac
printf '%s' "$cfg" | "$REAL_CURL" "$@"
CURL
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $* STDIN[$(cat)]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/* "$tmp/real"/*
export PATH="$tmp/bin:$PATH" REAL_CURL="$tmp/real/curl" FIXTURES="$tmp/fx" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
cp -R tests/fixtures "$tmp/fx"
export RAILWAY_API_TOKEN="rw_secret_token_123"
: > "$CALLS"
# shellcheck source=../../providers/railway.sh
. ./providers/railway.sh

W=a0000000-0000-4000-8000-000000000002; E=7e3b1d20-2222-4c4d-8e1f-1a2b3c4d5e6f; ID="$W:$E"

expect "meta: one line, the token variable, a push switch" "$(railway_meta | jq -c '[.id, .keyEnv[0], .defaultOn, .caps.off, .caps.sha, .caps.rollback]')" '["railway","RAILWAY_API_TOKEN",false,true,true,true]'
j="$(railway_json)"
expect "json: phases" "$(echo "$j" | jq -cS 'map({(.name): .phase}) | add')" '{"api":null,"cron":"failed","demo/web":"ready","other/web":"ready","worker":"building"}'
expect "json: the production environment is used, not the first one" "$(echo "$j" | jq -r '.[] | select(.name == "worker") | .id')" "$ID"
out="$(RAILWAY_ENVIRONMENT=prodution railway_json 2>&1)"; rc=$?
expect "environment: a name no project has stops, no other one is taken" "$rc|$(printf '%s' "$out" | grep -q 'no project has an environment' && echo said)" "1|said"
expect "json: a name two projects share gets the project in front" "$(echo "$j" | jq -c '[.[].name | select(test("web"))] | sort')" '["demo/web","other/web"]'
expect "json: sha only for what is live, message first line, repo and ref" "$(echo "$j" | jq -c '.[] | select(.name == "demo/web") | [.lastSha, .lastMsg, .repo, .ref, .auto]')" '["1a2b3c4d5e6f7a8b9c0d","feat: add cart","example/shop","main",true]'
expect "json: while a build runs, the live commit stays" "$(echo "$j" | jq -c '.[] | select(.name == "worker") | .lastSha')" '"2b3c4d5e6f7a8b9c0d1e"'
expect "json: a service without a deployment is not deployable, the others are (IDEAS 38)" "$(echo "$j" | jq -cS 'map({(.name): .deployable}) | add')" '{"api":false,"cron":true,"demo/web":true,"other/web":true,"worker":true}'
expect "json: a service without a deployment is not failed" "$(echo "$j" | jq -c '.[] | select(.name == "api") | [.phase, .lastState, .url, .auto]')" '[null,null,null,false]'
expect "json: the timestamp with fractions is read" "$(echo "$j" | jq -c '.[] | select(.name == "worker") | .lastAt')" "1772445600"
expect "has: name and id both give the id" "$(railway_has worker):$(railway_has "$ID")" "$ID:$ID"
expect "has: a plain name that two projects share is not unique" "$(railway_has web >/dev/null; echo $?)" "1"
expect "has: project/name works" "$(railway_has demo/web)" "a0000000-0000-4000-8000-000000000001:$E"

# A second page of projects (pageInfo) is read too.
p1="$tmp/fx/railway/POST_graphql_v2.json"; cp "$p1" "$tmp/page1.orig"
{ jq -c '.data.projects.pageInfo = {hasNextPage:true,endCursor:"c2"}' <(head -n 1 "$p1"); echo 200; } > "$p1.new"
{ echo '{"data":{"projects":{"pageInfo":{"hasNextPage":false,"endCursor":null},"edges":[{"node":{"id":"5f1c2a9e-9999-4a3b-9c2d-0a1b2c3d4e5f","name":"extra","environments":{"edges":[{"node":{"id":"7e3b1d20-9999-4c4d-8e1f-1a2b3c4d5e6f","name":"production"}}]},"services":{"edges":[{"node":{"id":"a0000000-0000-4000-8000-000000000099","name":"late","serviceInstances":{"edges":[]}}}]}}}]}}}'; echo 200; } > "$tmp/page2.json"
mv "$p1.new" "$p1"
: > "$CALLS"
expect "items: both pages are read" "$(PAGE2="$tmp/page2.json" railway_items | jq -r 'map(.sname) | index("late") != null')" "true"
expect "items: the second request carries the cursor" "$(bodies | grep -c '"a":"c2"')" "1"
cp "$tmp/page1.orig" "$p1"

# A project with more services than the first page: the rest is read for that project.
{ jq -c '.data.projects.edges[0].node.services.pageInfo = {hasNextPage:true,endCursor:"s2"}' <(head -n 1 "$p1"); echo 200; } > "$p1.new"; mv "$p1.new" "$p1"
pid0="$(head -n 1 "$tmp/page1.orig" | jq -r '.data.projects.edges[0].node.id')"
e0="$(head -n 1 "$tmp/page1.orig" | jq -r '.data.projects.edges[0].node.environments.edges[] | select(.node.name == "production") | .node.id' | head -n 1)"
{ echo '{"data":{"project":{"services":{"pageInfo":{"hasNextPage":false,"endCursor":null},"edges":[{"node":{"id":"a0000000-0000-4000-8000-000000000098","name":"later","serviceInstances":{"edges":[{"node":{"environmentId":"'"$e0"'","latestDeployment":null}}]}}}]}}}}'; echo 200; } > "$tmp/svc2.json"
: > "$CALLS"
items="$(SVC2="$tmp/svc2.json" railway_items 2>"$tmp/svc.err")"
expect "items: the services after the first page of a project are read" "$(printf '%s' "$items" | jq -r 'map(.sname) | index("later") != null')" "true"
expect "items: the page request names the project and the cursor" "$(bodies | grep 'project(id:' | jq -c '[.variables.p, .variables.a]')" "[\"$pid0\",\"s2\"]"
expect "items: no warning once every service is read" "$(grep -c 'not listed completely' "$tmp/svc.err")" "0"
cp "$tmp/page1.orig" "$p1"

# One query goes out as a POST with variables in the body.
: > "$CALLS"; railway_status "$ID" dep-live-3 >/dev/null
expect "status: the ids are variables in the JSON body, not in the query text" "$(bodies | jq -c '[.variables.s, .variables.e, (.query | contains("a0000000") | not)]')" "[\"$W\",\"$E\",true]"
expect "status: a final line" "$(railway_status "$ID" dep-live-3 | cut -f2,3)" "$(printf 'ready\tSUCCESS')"
expect "status: a deployment that is not among the newest is an error" "$( (railway_status "$ID" dep-gone) >/dev/null 2>&1; echo $?)" "1"
expect "latest: the newest" "$(railway_latest "$ID" | cut -f1)" "dep-live-3"
expect "ids that are not <service>:<env> never reach the API" "$(: > "$CALLS"; (railway_latest 'x y' ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"

# gh: the branch's newest commit is $HEAD_SHA; without it gh fails, as when it is not signed in.
printf '#!/bin/bash\n[ -n "${HEAD_SHA:-}" ] && echo "$HEAD_SHA" || exit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
# deploy: one redeploy mutation; the fixture answers with the same newest deployment, so no new one is seen.
: > "$CALLS"
d="$(railway_deploy_json "$ID" 2>/dev/null)"
expect "deploy: one redeploy mutation" "$(grep '^body ' "$CALLS" | grep -c serviceInstanceRedeploy)" "1"
expect "deploy: not yet listed is queued with no id" "$(echo "$d" | jq -c '[.id, .phase]')" '[null,"queued"]'
for o in --preview --no-cache; do
  : > "$CALLS"; msg="$( (railway_deploy_json "$ID" $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Railway cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
# A new deployment appears after the redeploy: the answer names it.
printf '%s\n200\n' "$(head -n 1 tests/fixtures/railway/POST_graphql_v2.json | jq -c '.data.deployments.edges |= ([{"node":{"id":"dep-new-4","status":"INITIALIZING","createdAt":"2026-03-02T11:00:00Z","staticUrl":null,"meta":{}}}] + .)')" > "$tmp/swap.json"
SWAP="$tmp/swap.json" railway_deploy_json "$ID" > "$tmp/dj" 2>/dev/null
expect "deploy: the new deployment is named" "$(jq -c '[.id, .phase, .state]' "$tmp/dj")" '["dep-new-4","queued","INITIALIZING"]'
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"
# A commit: the given one, else the branch's newest, is what Railway is asked to build, not a redeploy.
new_sha=cccccccccccccccccccccccccccccccccccccccc
: > "$CALLS"; msg="$( (railway_deploy_json "$ID" --sha abc1234) 2>&1 )"
has "deploy --sha: a short id is refused" "$msg" "full 40-character"
expect "deploy --sha short sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
printf '%s\n200\n' "$(head -n 1 tests/fixtures/railway/POST_graphql_v2.json | jq -c '.data.serviceInstanceDeployV2 = "dep-v2"')" > "$tmp/fx/railway/POST_graphql_v2.json"
: > "$CALLS"; d="$(railway_deploy_json "$ID" --sha "$new_sha" 2>/dev/null)"
expect "deploy --sha: one DeployV2 with that commit, no redeploy" "$(grep -c "serviceInstanceDeployV2.*$new_sha" "$CALLS"):$(grep -c serviceInstanceRedeploy "$CALLS")" "1:0"
expect "deploy --sha: not yet listed keeps Railway's deployment id" "$(echo "$d" | jq -c '[.id, .phase]')" '["dep-v2","queued"]'
# Once it is live the row carries that commit: it equals the branch head, so it is not waiting any more.
printf '%s\n200\n' "$(head -n 1 "$tmp/fx/railway/POST_graphql_v2.json" | jq -c --arg s "$new_sha" '.data.deployments.edges |= ([.[0] | .node.id = "dep-v2" | .node.status = "SUCCESS" | .node.meta.commitHash = $s] + .)')" > "$tmp/swap-v2.json"
: > "$CALLS"; HEAD_SHA="$new_sha" SWAP="$tmp/swap-v2.json" railway_deploy_json "$ID" >/dev/null 2>&1
expect "deploy: without --sha the branch head is built" "$(grep -c "serviceInstanceDeployV2.*$new_sha" "$CALLS"):$(grep -c serviceInstanceRedeploy "$CALLS")" "1:0"
expect "deploy: afterwards the row's live commit is the head" "$(railway_json | jq -r --arg id "$ID" '.[] | select(.id == $id) | .lastSha' 2>/dev/null)" "$new_sha"
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"

# cancel and rollback
: > "$CALLS"
expect "cancel" "$(railway_cancel "$ID" dep-worker-2 | jq -c '[.id, .phase]')" '["dep-worker-2","canceled"]'
# A deployment that is already done is refused and nothing is sent.
for fin in dep-live-3 dep-old-1 dep-old-2; do
  : > "$CALLS"; msg="$( (railway_cancel "$ID" "$fin") 2>&1 )"
  has "cancel: $fin is finished and refused" "$msg" "not running"
  expect "cancel: $fin sends no mutation" "$(grep -c '^body .*deploymentCancel' "$CALLS")" "0"
done
: > "$CALLS"; railway_cancel "$ID" dep-worker-2 >/dev/null
expect "cancel: the id is a variable" "$(bodies | jq -r 'select(.query | test("deploymentCancel")) | .variables.d')" "dep-worker-2"
: > "$CALLS"
# The live deployment runs a newer commit than the one before it (rollbacks skip older deploys of the live commit).
f="$tmp/fx/railway/POST_graphql_v2.json"
printf '%s\n200\n' "$(head -n 1 "$f" | jq -c '.data.deployments.edges[0].node.meta.commitHash = "9f8e7d6c5b4a39281706"')" > "$f.new" && mv "$f.new" "$f"
t="$(railway_rollback_target "$ID")"
expect "rollback target: the same one, read only" "$(echo "$t" | jq -c '[.id, .wasLive, .liveId, .sha[0:7]]'):$(bodies | grep -c deploymentRollback)" '["dep-old-2",true,"dep-live-3","2b3c4d5"]:0'
: > "$CALLS"
expect "rollback: the newest earlier deployment Railway can go back to, never as the id to watch" "$(railway_rollback "$ID" 2>/dev/null | jq -c '[.id, .target, .phase]')" '[null,"dep-old-2","building"]'
expect "rollback: the mutation names it" "$(bodies | grep deploymentRollback | jq -r '.variables.d')" "dep-old-2"
cp "$f" "$tmp/before-rb.json"
expect "rollback: the new deployment is the one to watch" "$(SWAP="$tmp/swap.json" railway_rollback "$ID" dep-old-2 | jq -c '[.id, .target, .phase]')" '["dep-new-4","dep-old-2","queued"]'
cp "$tmp/before-rb.json" "$f"
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"
expect "logs: the end of the build log" "$(railway_logs "$ID" 2 | tr '\n' '|')" "Step 2/4: build|Step 3/4: ship|"
expect "logs: lines must be a number" "$( (railway_logs "$ID" x) >/dev/null 2>&1; echo $?)" "2"
expect "logs: 0 lines is refused, not the whole log" "$( (railway_logs "$ID" 0) >/dev/null 2>&1; echo $?)" "1"
expect "logs: 08 is eight, not a base error" "$(railway_logs "$ID" 08 | wc -l | tr -d ' ')" "$(railway_logs "$ID" 8 | wc -l | tr -d ' ')"
expect "phase: a sleeping service is live (ready)" "$(jq -nr "$RAILWAY_JQ"'"SLEEPING" | phase')" "ready"
expect "url" "$(railway_url "$ID")" "https://worker-production-3c4d.up.railway.app"
has "url --dashboard" "$(railway_url "$ID" --dashboard)" "https://railway.com/project/5f1c2a9e-1111-4a3b-9c2d-0a1b2c3d4e5f/service/$W?environmentId=$E"
api="$(echo "$j" | jq -r '.[] | select(.name == "api") | .id')"
expect "url: a service without a domain gets its page at Railway, not a project path made of its ids" "$(railway_url "$api")" "$(echo "$j" | jq -r '.[] | select(.name == "api") | .dashboardUrl')"
expect "url: an unknown service is an error, not an empty line" "$( (railway_url "$W:0000") >/dev/null 2>&1; echo $?)" "1"
expect "url: an id that is not <service>:<env> never reaches the API" "$(: > "$CALLS"; (railway_url 'x y') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
expect "status: an odd deployment id is refused before a call" "$(: > "$CALLS"; (railway_status "$ID" '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "2:0"
expect "cli status: a deployment that is not listed is an error, not an empty answer" "$( (railway_cli_status "$ID" dep-nope) >/dev/null 2>&1; echo $?)" "1"
export TRIG="$tmp/triggers.json"
echo '{"data":{"deploymentTriggers":{"edges":[{"node":{"id":"trig-1","provider":"github","repository":"example/shop","branch":"main","checkSuites":true}}]}}}' > "$TRIG"
: > "$CALLS"
out="$(railway_off "$ID" 2>&1)"; rc=$?
expect "off: exit 0" "$rc" 0
has "off: says so and how to undo it" "$out" "does not deploy on push any more"
expect "off: the trigger is deleted by its id" "$(bodies | jq -r 'select(.query | test("deploymentTriggerDelete")) | .variables.id')" "trig-1"
expect "off: what was there is noted first" "$(jq -c --arg i "$ID" '.[$i]' "$DEPLOYS_CONFIG/railway-triggers.json")" '[{"provider":"github","repository":"example/shop","branch":"main","checkSuites":true}]'
expect "off: the list says auto false" "$(railway_json 2>/dev/null | jq -r --arg i "$ID" '.[] | select(.id == $i) | .auto')" false
has "off again: already off" "$(railway_off "$ID" 2>&1)" "already does not deploy on push"
: > "$CALLS"
out="$(railway_on "$ID" --dry-run 2>&1)"
has "on --dry-run: says what it would do" "$out" "would turn on"
expect "on --dry-run: nothing sent" "$(bodies | wc -l | tr -d ' ')" 0
out="$(railway_on "$ID" 2>&1)"; rc=$?
expect "on: exit 0" "$rc" 0
expect "on: the trigger is made again" "$(bodies | jq -c 'select(.query | test("deploymentTriggerCreate")) | .variables.i | [.repository, .branch, .checkSuites, .serviceId]')" "[\"example/shop\",\"main\",true,\"$W\"]"
expect "on: the note is gone" "$(jq -c 'keys' "$DEPLOYS_CONFIG/railway-triggers.json")" "[]"
has "on a service never switched off: nothing to do" "$(railway_on "$ID" 2>&1)" "was not switched off by this tool"
echo '{"errors":[{"message":"Not Authorized"}]}' > "$TRIG"
( railway_off "$ID" ) >/dev/null 2>&1; expect "off: an error from Railway exits 1" "$?" 1
rm -f "$TRIG" "$DEPLOYS_CONFIG/railway-triggers.json"

# history: the deployments as a table
: > "$CALLS"
h="$(table() { cat; }; railway_history "$ID" 5)"
expect "history: header" "$(echo "$h" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK')"
expect "history: one row per deployment" "$(echo "$h" | sed 1d | wc -l | tr -d ' ')" "3"
expect "history: when, state, short commit" "$(echo "$h" | sed -n 2p | cut -f1-3)" "$(printf '2026-03-02 10:00\tSUCCESS\t2b3c4d5')"
expect "history: n goes into the query" "$(bodies | jq -r 'select(.query | test("first: 5,")) | .variables.s' | head -n 1)" "$W"
( railway_history "$ID" 0 ) >/dev/null 2>&1; expect "history: 0 is refused" "$?" 1
expect "history: an odd id never reaches the API" "$(: > "$CALLS"; (railway_history 'x y' 5) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"

# Every page of projects is read, there is no page limit: it ends where Railway says no page follows.
( railway_gql() { local c; c=$(( $(cat "$tmp/pages" 2>/dev/null || echo 0) + 1 )); echo "$c" > "$tmp/pages"
    printf '{"projects":{"pageInfo":{"hasNextPage":%s,"endCursor":"c%s"},"edges":[]}}' "$([ "$c" -lt 25 ] && echo true || echo false)" "$c"; }
  railway_items >/dev/null 2>&1 )
expect "list: all pages are read" "$(cat "$tmp/pages")" "25"

# A GraphQL error comes with HTTP 200: it is an error here.
cp "$tmp/fx/railway/errors.json" "$tmp/fx/railway/POST_graphql_v2.json"
msg="$( (railway_json) 2>&1 )"; rc=$?
expect "a GraphQL error is an error" "$rc:$(echo "$msg" | grep -c 'Not Authorized')" "1:1"
expect "an error never reads as a deploy" "$( (railway_deploy_json "$ID") >/dev/null 2>&1; echo $?)" "1"
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"

# The token: never in an argument, always on stdin.
expect "the token is in no logged argument or body" "$(grep -c 'rw_secret_token_123' "$CALLS")" "0"
: > "$CALLS"; railway_json >/dev/null
expect "curl got no token in its arguments" "$(grep '^args ' "$CALLS" | grep -c rw_secret_token_123)" "0"
expect "the call is a POST, once per read" "$(grep -c '^curl POST ' "$CALLS")" "3"

# set-key
: > "$CALLS"
expect "set-key saves a working token" "$(printf 'rw_new\n' | railway_set_key 2>&1 | tail -n 1)" "Railway token saved and working."
expect "set-key: the token went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-railway -w "rw_new"\]' "$CALLS")" "1"
: > "$CALLS"
expect "set-key refuses a token Railway does not take" "$(printf 'rw_bad\n' | CURLSTUB=401 railway_set_key 2>&1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a space or a quote" "$(printf 'a b\n' | railway_set_key 2>&1 | grep -c 'does not look like'):$(printf 'a"b\n' | railway_set_key 2>&1 | grep -c 'does not look like')" "1:1"
doc="$(railway_doctor)"
expect "doctor" "$(echo "$doc" | jq -c '[.key, .keyOk, .services, .expiresAt, .rateLimit]')" '["env",true,5,null,null]'
expect "doctor: a refused token is reported" "$(CURLSTUB=401 railway_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

# Through the CLI, as the integrations call it: a name is looked up, a shared one is never picked.
cli() { : > "$CALLS"; rm -rf "$tmp/cli/locks"; FIXTURES="$PWD/tests/fixtures" DEPLOYS_RAILWAY_POLLS=1 DEPLOYS_NO_GITHUB=1 DEPLOYS_CONFIG="$tmp/cli" bash ./deploys railway "$@" 2>&1; }
DEPLOYS_CONFIG="$tmp/cli" bash ./deploys providers enable railway >/dev/null 2>&1
out="$(cli deploy-json worker)"
expect "cli deploy-json by name redeploys that service" "$?:$(grep -c "serviceInstanceRedeploy.*$W" "$CALLS")" "0:1"
out="$(cli deploy-json demo/web)"
expect "cli deploy-json by project/service" "$?:$(grep -c 'serviceInstanceRedeploy.*a0000000-0000-4000-8000-000000000001' "$CALLS")" "0:1"
out="$(cli deploy-json web)"
expect "cli deploy-json: a shared name fails, nothing sent" "$?:$(grep -c 'mutation' "$CALLS")" "1:0"
has "cli deploy-json: and says which to use" "$out" "Several Railway services are named"
out="$(cli rollback nope)"
expect "cli rollback: an unknown name fails, nothing sent" "$?:$(grep -c 'mutation' "$CALLS")" "1:0"
has "cli rollback: and says so" "$out" 'No Railway service named "nope"'

echo
[ "$fails" = 0 ] && echo "All Railway tests passed." || { echo "$fails failed."; exit 1; }
