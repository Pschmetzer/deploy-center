#!/bin/bash
# Tests for providers/render.sh beyond the shared contract: a 429 waits as long as Render's
# Retry-After says (at most 30 s), a name is looked up once a minute, not on every command.
# No network: curl is tests/lib/fake-curl.sh behind a wrapper. Run: bash tests/providers/render.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cp tests/lib/fake-curl.sh "$tmp/bin/curl-fake"
# The wrapper: R429=<path part> answers that call once with 429 and the header "Retry-After: $RA"
# (none when RA is empty), written where -D asks. Every other call goes to the stand-in.
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
hdr=""; prev=""; for a in "$@"; do [ "$prev" = -D ] && hdr="$a"; prev="$a"; done
url="${*: -1}"
if [ -n "${R429:-}" ] && [ ! -f "$RSTATE" ] && case "$url" in *"$R429"*) true;; *) false;; esac; then
  cat > /dev/null; : > "$RSTATE"; echo "curl 429 $url" >> "${CALLS:-/dev/null}"
  [ -z "$hdr" ] || { printf 'HTTP/2 429\r\n'; [ -z "${RA:-}" ] || printf 'retry-after: %s\r\n' "$RA"; printf '\r\n'; } > "$hdr"
  printf '%s\n429' '{"message":"rate limited"}'; exit 0
fi
exec "$(dirname "$0")/curl-fake" "$@"
SH
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\necho "sleep $*" >> "$CALLS"\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" RSTATE="$tmp/rstate" RENDER_API_KEY=rnd_fixture
STUBPATH="$tmp/bin:/usr/bin:/bin"

lib() {  # lib <shell code>: the code with deploys sourced, under /bin/bash (bash 3.2 on macOS)
  rm -f "$RSTATE"; : > "$CALLS"
  ( PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 \
      /bin/bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null )
}
mkdir -p "$tmp/config"

# --- PRV-032: Retry-After ---
out="$(R429=/services/srv-a RA=12 lib 'render_call GET /services/srv-a | jq -r .id')"
expect "429 waits as long as Retry-After says" "$out:$(grep '^sleep' "$CALLS")" "srv-a:sleep 12"
out="$(R429=/services/srv-a RA=45 lib 'render_call GET /services/srv-a | jq -r .id')"
expect "Retry-After up to 60 s is waited out (not cut to 30 s)" "$out:$(grep '^sleep' "$CALLS")" "srv-a:sleep 45"
: > "$CALLS"
out="$(R429=/services/srv-a RA=600 lib 'render_call GET /services/srv-a 2>&1' | grep -c 'HTTP 429')"
expect "Retry-After over 60 s: no waiting, the 429 is reported" "$out:$(grep -c '^sleep' "$CALLS")" "1:0"
out="$(R429=/services/srv-a RA='' lib 'render_call GET /services/srv-a | jq -r .id')"
case "$(grep '^sleep' "$CALLS")" in "sleep 3"|"sleep 4"|"sleep 5") w=ok ;; *) w="$(grep '^sleep' "$CALLS")" ;; esac
expect "no Retry-After: 3 s plus up to 2 s of jitter" "$out:$w" "srv-a:ok"
R429=/deploys RA=7 lib 'render_json' > "$tmp/list.json"
# Eight run at once, so more than one may see the 429: every wait is the 7 s asked for.
expect "the list's parallel reads wait for Retry-After too" "$(grep '^sleep' "$CALLS" | sort -u):$(jq -r 'map(select(.fetchError != null)) | length' "$tmp/list.json")" "sleep 7:0"

# --- a service without deploys: the contract's none line ---
expect "latest: no deploy is none, none" "$(lib 'render_latest srv-b')" "$(printf 'none\t\tnone')"

# --- environment variable names: keys only, never a value; one environment, so no env-diff ---
out="$(lib 'render_env_names srv-a')"
expect "env names: the keys as production names" "$(echo "$out" | jq -c 'map([.key, .targets[0]])')" '[["DATABASE_URL","production"],["API_TOKEN","production"]]'
case "$out" in *postgres*|*s3cret*|*value*) fail "env names: no value in the answer" "$out" ;; *) ok "env names: no value in the answer" ;; esac
expect "env names: an odd id is refused before a call" "$(lib '(render_env_names "a/b") >/dev/null 2>&1; echo $?:$(grep -c "^curl" "$CALLS")')" "1:0"
expect "env diff: Render has one environment, so env-diff does not compare it" "$(lib 'envdiff_supported render && echo yes || echo no')" "no"

# --- a keychain key with a quote never reaches curl's config ---
out="$(lib 'unset RENDER_API_KEY; security() { printf "%s\n" "ab\"c"; }; render_call GET /services/srv-a')"; rc=$?
expect "a key with a quote is refused before curl" "$rc:$(grep -c '^curl' "$CALLS"):$(grep -c 'cannot be in a key' "$tmp/err")" "1:0:1"

# --- PRV-033: names are kept for a minute ---
rm -f "$tmp/config/render-names.json"
lib 'render_id_of web; render_id_of web' > "$tmp/ids"
expect "a name is looked up once, then kept" "$(tr '\n' ' ' < "$tmp/ids"):$(grep -c 'services?limit=100' "$CALLS")" "srv-a srv-a :1"
expect "the kept list holds only ids and names, 0600" "$(jq -c '.[0] | keys' "$tmp/config/render-names.json"):$(stat -c %a "$tmp/config/render-names.json" 2>/dev/null || stat -f %Lp "$tmp/config/render-names.json")" '["id","name"]:600'
echo '[{"id":"srv-old","name":"other"}]' > "$tmp/config/render-names.json"
expect "a name missing from the kept list is asked for again" "$(lib 'render_id_of web')" "srv-a"
echo '[{"id":"srv-old","name":"web"}]' > "$tmp/config/render-names.json"
expect "DEPLOYS_RENDER_NAME_TTL=0 never keeps it" "$(DEPLOYS_RENDER_NAME_TTL=0 lib 'render_id_of web')" "srv-a"
lib 'render_json' >/dev/null
expect "the list itself always asks Render" "$(grep -c 'services?limit=100' "$CALLS")" "1"

# --- FEA-110: autodeploy-on --dry-run lists the services that would build on push again ---
echo '{"srv-a":1,"crn-c":1,"srv-d":1}' > "$tmp/config/render-off.json"
out="$(lib 'render_on --all --dry-run --json')"; rc=$?
expect "FEA-110: --all --dry-run --json: the services that are off" "$rc:$(echo "$out" | jq -c '[.provider, .dryRun, [.items[].id], .on]')" '0:["render",true,["srv-a","crn-c","srv-d"],3]'
expect "FEA-110: only reads" "$(grep -c '^curl \(POST\|PATCH\|PUT\|DELETE\)' "$CALLS")" 0
out="$(lib 'render_on srv-a --dry-run --json')"
expect "FEA-110: one service" "$(echo "$out" | jq -c '[.items[] | [.name, .action]]')" '[["web","on"]]'
out="$(PATH="$STUBPATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys render autodeploy-on --all --dry-run --json 2>"$tmp/err" </dev/null)"
expect "FEA-110: through deploys render autodeploy-on" "$(echo "$out" | jq -c .on 2>&1)" 3

echo '{"srv-a":1}' > "$tmp/config/render-off.json"
out="$(lib 'render_on --all --dry-run --json')"
expect "--all leaves what this tool never turned off" "$(echo "$out" | jq -c '[.on, [.items[] | select(.action == "skip") | .id]]')" '[1,["crn-c","srv-d"]]'
rm -f "$tmp/config/render-off.json"

# --- FEA-022/FEA-093: --runtime reads the running service's log (type=app), oldest first ---
out="$(lib 'render_logs srv-a 5 --runtime')"
expect "runtime log: the app's lines, oldest first, colours removed" "$out" "$(printf 'listening on 10000\nGET / 200')"
expect "runtime log: type=app, no deploy window" "$(grep -c 'type=app&limit=5&direction=backward$' "$CALLS")" 1
# Pagination edges: the last row has no cursor, a page is not a list, a host that repeats forever.
full100='[{"cursor":"c0","service":{"id":"srv-0"}}'; for i in $(seq 1 99); do full100="$full100,{\"cursor\":\"c$i\",\"service\":{\"id\":\"srv-$i\"}}"; done; full100="$full100]"
nocur="$(printf '%s' "$full100" | jq -c '.[-1] |= del(.cursor)')"
out="$(lib "render_call() { echo '$nocur'; }; render_services | jq length")"
expect "services: no cursor on the last row ends the read, no loop" "$out" 100
out="$(lib "render_call() { echo '{\"message\":\"x\"}'; }; render_services; echo rc=\$?")"
expect "services: a page that is not a list is an error" "$(grep -c 'not a list' "$tmp/err"):$(echo "$out" | tail -1)" "1:rc=1"
out="$(lib "render_call() { echo '$full100'; }; render_services 2>&1 >/dev/null | grep -c 'repeats a page'")"
expect "services: a host that repeats a page is a reason, not a loop" "$out" 1
expect "meta says runtimeLogs" "$(lib 'render_meta' | jq .runtimeLogs)" true

# --- the build log without a deploy id: the newest deploy's time window (the log API alone covers one hour) ---
bl='render_id_of() { echo srv-a; }; render_owner_of() { echo own-a; }
render_call() { case "$2" in
  "/services/srv-a/deploys?limit=1") echo "[{\"deploy\":{\"id\":\"dep-old\"}}]" ;;
  */deploys/dep-old) echo "{\"status\":\"live\",\"createdAt\":\"2026-01-02T00:00:00Z\",\"finishedAt\":\"2026-01-02T00:03:00Z\"}" ;;
  /logs*) echo "$2" >> "$CALLS"; echo "{\"logs\":[{\"message\":\"built\"}]}" ;;
esac; }
'
out="$(lib "$bl"'render_logs api 5')"
expect "build log without an id: the newest deploy's window" "$out:$(grep -c 'type=build.*startTime=2026-01-02T00%3A00%3A00Z&endTime=2026-01-02T00%3A03%3A00Z' "$CALLS")" "built:1"

# --- a failed pre-deploy command: its output from the app log, without the running instances' lines ---
pd='render_id_of() { echo srv-a; }; render_owner_of() { echo own-a; }
render_call() { case "$2" in
  */deploys/dep-x) echo "{\"status\":\"pre_deploy_failed\",\"createdAt\":\"2026-01-02T00:00:00Z\",\"finishedAt\":\"2026-01-02T00:03:00Z\"}" ;;
  */events*) echo "[{\"event\":{\"type\":\"pre_deploy_started\",\"timestamp\":\"2026-01-02T00:02:00Z\",\"details\":{\"deployId\":\"dep-x\"}}}]" ;;
  /logs*) echo "$2" >> "$CALLS"; echo "$LOGS" ;;
  /services/srv-a) echo "{\"serviceDetails\":{\"envSpecificDetails\":{\"preDeployCommand\":\"npm run migrate\"}}}" ;;
esac; }
'
export LOGS='{"logs":[{"message":"Error: P3018","labels":[{"name":"type","value":"app"}]},{"message":"request 200","labels":[{"name":"instance","value":"srv-a-1"}]},{"message":"Starting pre-deploy","labels":[]}]}'
out="$(lib "$pd"'render_logs api 200 dep-x')"
expect "pre-deploy log: its lines only, oldest first" "$out" "$(printf 'Starting pre-deploy\nError: P3018')"
expect "pre-deploy log: from the command's start, app log" "$(grep -c 'type=app.*startTime=2026-01-02T00%3A02%3A00Z' "$CALLS")" "1"
export LOGS='{"logs":[]}'
out="$(lib "$pd"'render_logs api 200 dep-x')"
expect "pre-deploy log: nothing there gives the command" "$out" "$(printf 'Pre-Deploy-Befehl fehlgeschlagen (Exit 1), Log nicht abrufbar\npreDeployCommand: npm run migrate')"
unset LOGS

# --- cancel, rollback, status, off, list, forget-key: render_call is a stand-in that logs method, path and body ---
# Nothing reaches Render: the answers are made-up deploys (dep-new live now, dep-old live before, one failed between).
cat > "$tmp/rstub.sh" <<'SH'
render_call() {
  echo "call $1 $2 ${3:-}" >> "$CALLS"
  case "$1 $2" in
    "GET /services?limit=100") sed '$d' "$FIXTURES/render/GET_v1_services_limit_100.json" ;;
    "GET /services/srv-a/deploys?limit=100") cat "$RDEPLOYS" ;;
    "POST /services/srv-a/rollback") echo '{"id":"dep-rb","status":"created"}' ;;
    "POST /services/srv-a/deploys/dep-new/cancel") echo '{"id":"dep-new","status":"canceled"}' ;;
    "GET /services/srv-a/deploys/dep-new") echo '{"id":"dep-new","status":"build_in_progress"}' ;;
    "PATCH /services/srv-a") echo '{}' ;;
    *) echo "no stand-in for $1 $2" >&2; return 1 ;;
  esac
}
SH
export RDEPLOYS="$tmp/deploys20.json"
cat > "$RDEPLOYS" <<'JSON'
[{"deploy":{"id":"dep-new","status":"live","commit":{"id":"ccc3333"},"createdAt":"2026-03-03T10:00:00Z","finishedAt":"2026-03-03T10:02:00.5Z"}},
 {"deploy":{"id":"dep-fail","status":"build_failed","commit":{"id":"bbb2222"},"createdAt":"2026-03-02T10:00:00Z"}},
 {"deploy":{"id":"dep-same","status":"deactivated","commit":{"id":"ccc3333"},"createdAt":"2026-03-01T12:00:00Z"}},
 {"deploy":{"id":"dep-old","status":"deactivated","commit":{"id":"aaa1111"},"createdAt":"2026-03-01T10:00:00Z","finishedAt":"2026-03-01T10:03:00Z"}}]
JSON
rlib() { lib ". '$tmp/rstub.sh'; $1"; }
rm -f "$tmp/config/render-names.json"
out="$(rlib 'render_rollback_target web')"
expect "rollback target: the newest earlier live deploy of another commit (not a failed one, not the same commit)" \
  "$(echo "$out" | jq -c '[.id, .sha, .wasLive, .liveId]')" '["dep-old","aaa1111",true,"dep-new"]'
expect "rollback target: its time in epoch seconds (finishedAt first)" "$(echo "$out" | jq .createdAt)" "$(jq -n '"2026-03-01T10:03:00Z" | fromdateiso8601')"
expect "rollback target: only reads" "$(grep -c '^call \(POST\|PATCH\|PUT\|DELETE\)' "$CALLS")" 0
out="$(rlib 'render_rollback web')"
expect "rollback: goes back to that deploy" "$(grep -c '^call POST /services/srv-a/rollback {"deployId":"dep-old"}$' "$CALLS")" 1
expect "rollback: answers id, service and state" "$(echo "$out" | jq -c .)" '{"id":"dep-rb","serviceId":"srv-a","state":"created","phase":"queued"}'
echo '[{"deploy":{"id":"dep-new","status":"live","commit":{"id":"ccc3333"}}},{"deploy":{"id":"dep-same","status":"deactivated","commit":{"id":"ccc3333"}}}]' > "$RDEPLOYS"
out="$(rlib '(render_rollback web); echo rc=$?')"
expect "rollback: nothing earlier of another commit is an error, nothing is posted" \
  "$(grep -c 'No earlier live deploy' "$tmp/err"):$(grep -c '^call POST' "$CALLS"):$(echo "$out" | tail -n 1)" "1:0:rc=1"
echo '[{"deploy":{"id":"dep-broken","status":"deactivated","commit":{"id":"ddd4444"}}},{"deploy":{"id":"dep-old","status":"deactivated","commit":{"id":"aaa1111"}}}]' > "$RDEPLOYS"
out="$(rlib '(render_rollback web); echo rc=$?')"
expect "rollback: no live deploy among the newest 100 is refused, nothing is posted" \
  "$(grep -c 'not among the newest 100' "$tmp/err"):$(grep -c '^call POST' "$CALLS"):$(echo "$out" | tail -n 1)" "1:0:rc=1"
expect "latest: a service id with a slash never reaches the API" "$(rlib '(render_latest "../x"); echo rc=$?' | tail -n 1):$(grep -c '\.\./x' "$CALLS")" "rc=1:0"
out="$(rlib '(render_rollback nope); echo rc=$?')"
expect "rollback: an unknown service says so and asks nothing else" \
  "$(grep -c 'No Render service named "nope"' "$tmp/err"):$(grep -c 'deploys?limit=100\|^call POST' "$CALLS"):$(echo "$out" | tail -n 1)" "1:0:rc=1"
expect "rollback target: an unknown service too" "$(rlib '(render_rollback_target nope); echo rc=$?' | tail -n 1):$(grep -c 'deploys?limit=100' "$CALLS")" "rc=1:0"
expect "deploy: an unknown service starts nothing and says why" "$(rlib '(render_deploy_json nope); echo rc=$?' | tail -n 1):$(grep -c 'No Render service named "nope"' "$tmp/err"):$(grep -c '^call \(POST\|GET /services/ \)' "$CALLS")" "rc=1:1:0"
expect "status: an unknown service too" "$(rlib '(render_cli_status nope dep-new); echo rc=$?' | tail -n 1):$(grep -c '/deploys/' "$CALLS")" "rc=1:0"
out="$(rlib 'render_cancel srv-a dep-new')"
expect "cancel: posts to the deploy, says its state" "$(grep -c '^call POST /services/srv-a/deploys/dep-new/cancel {}$' "$CALLS"):$(echo "$out" | jq -c .)" '1:{"id":"dep-new","state":"canceled","phase":"canceled"}'
expect "cancel: a deploy id is needed" "$(rlib '(render_cancel srv-a) && echo rc=0 || echo failed' | tail -n 1):$(grep -c '^call' "$CALLS")" "failed:0"
out="$(rlib 'render_cli_status web dep-new')"
expect "status: id and state of one deploy, by service name" "$(echo "$out" | jq -c .)" '{"id":"dep-new","state":"build_in_progress","phase":"building"}'
rm -f "$tmp/config/render-off.json"
out="$(rlib 'render_off_one srv-a web')"
expect "off: turns auto-deploy off" "$(grep -c '^call PATCH /services/srv-a {"autoDeployTrigger":"off"}$' "$CALLS"):$out" "1:Render: web no longer deploys on push"
t1="$(jq '."srv-a"' "$tmp/config/render-off.json")"
expect "off: remembers when, in a private file" "$([ "$t1" -gt 1700000000 ] && echo yes):$(stat -c %a "$tmp/config/render-off.json" 2>/dev/null || stat -f %Lp "$tmp/config/render-off.json")" "yes:600"
echo '{"srv-a":1000}' > "$tmp/config/render-off.json"; rlib 'render_off_one srv-a web' >/dev/null
expect "off: a second time keeps the first time" "$(jq '."srv-a"' "$tmp/config/render-off.json")" "1000"
out="$(lib 'render_cli_list')"
expect "list: a table of the services" "$(head -n 1 <<<"$out" | tr -s ' ')" "NAME TYPE AUTO-DEPLOY STATE"
expect "list: auto-deploy as Render says it" "$(grep '^web ' <<<"$out" | tr -s ' ')" "web web_service off active"
# forget-key: `security` is a stand-in that only logs; the key in the environment is left alone and named.
printf '#!/bin/bash\necho "security $*" >> "$CALLS"\n[ "$5" = deploy-center-render ]\n' > "$tmp/bin/security"
printf '#!/bin/bash\necho "gh $*" >> "$CALLS"\necho diverged\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
out="$(lib '(render_deploy_json srv-a --sha abc1234); echo rc=$?')"
expect "deploy --sha: a commit that is not on the branch starts nothing" "$(echo "$out" | tail -n 1):$(grep -c 'compare/main...abc1234' "$CALLS"):$(grep -c '^call POST' "$CALLS")" "rc=1:1:0"
out="$(lib 'render_cli_forget_key')"
expect "forget-key: both keychain names are asked" "$(grep -c '^security delete-generic-password -a .* -s \(deploy-center-render\|render-api-key\)$' "$CALLS")" 2
expect "forget-key: says it was removed, and that the variable is still set" "$(echo "$out" | tr '\n' '|')" "Render key removed from the keychain.|RENDER_API_KEY is still set in the environment.|"
printf '#!/bin/bash\necho "security $*" >> "$CALLS"\nexit 44\n' > "$tmp/bin/security"
expect "forget-key: nothing in the keychain" "$(RENDER_API_KEY='' lib 'render_cli_forget_key')" "No Render key was in the keychain."

# failReason of an update_failed service is read in the parent (the children of the list have no events call).
out="$(lib 'render_call() { echo "[{\"event\":{\"type\":\"deploy_ended\",\"details\":{\"deployId\":\"dep-9\",\"reason\":{\"failure\":{\"nonZeroExit\":137}}}}}]"; }
render_fail_reasons "{\"srv-a\":{\"lastState\":\"update_failed\",\"latestId\":\"dep-9\"},\"srv-b\":{\"lastState\":\"live\",\"latestId\":\"dep-8\"}}"')"
expect "list: failReason of the update_failed service only" "$(echo "$out" | jq -c '[.["srv-a"].failReason, .["srv-b"].failReason]')" '["oom (exit 137)",null]'
echo
# --- previews: the instances Render makes per pull request ---
pstub='render_id_of() { echo srv-a; }
render_services() { echo "[{\"id\":\"srv-a\",\"name\":\"web\"},{\"id\":\"srv-p1\",\"name\":\"web PR #7\",\"branch\":\"feature\",\"createdAt\":\"2026-11-01T10:00:00Z\",\"serviceDetails\":{\"url\":\"https://web-pr-7.example.test\",\"parentServer\":{\"id\":\"srv-a\"}}},{\"id\":\"srv-p2\",\"name\":\"other PR #9\",\"serviceDetails\":{\"parentServer\":{\"id\":\"srv-z\"}}}]"; }
render_call() { echo "[{\"deploy\":{\"status\":\"live\",\"finishedAt\":\"2026-11-01T10:05:00.5Z\"}}]"; }'
out="$(lib "$pstub; render_cli_previews web")"
expect "previews: only this service's instances, with PR, branch, address and phase" \
  "$(echo "$out" | jq -c 'map([.id, .pr, .branch, .url, .phase])')" '[["srv-p1",7,"feature","https://web-pr-7.example.test","ready"]]'
out="$(lib "$pstub; render_call() { return 1; }; (render_cli_previews web) >/dev/null 2>&1; echo \$?")"
expect "previews: a preview that cannot be read is an error, not an empty list" "$out" 1

# --- Blueprints and environment groups ---
bstub='render_call() { case "$1 $2" in
  "GET /blueprints?limit=100") echo "[{\"blueprint\":{\"id\":\"exs-1\",\"name\":\"shop\",\"autoSync\":true,\"branch\":\"main\",\"repo\":\"https://github.com/example/shop\",\"status\":\"in_sync\"},\"cursor\":\"c\"}]" ;;
  "GET /env-groups?limit=100") echo "[{\"envGroup\":{\"id\":\"evg-1\",\"name\":\"common\",\"serviceLinks\":[{\"name\":\"web\"}]},\"cursor\":\"c\"}]" ;;
  PATCH*) echo "patch $2 $3" >> "$CALLS" ;; *) return 1 ;; esac; }'
expect "blueprints: listed" "$(lib "$bstub; render_cli_blueprints --json" | jq -c 'map([.name, .autoSync])')" '[["shop",true]]'
expect "env groups: names of the services, nothing else" "$(lib "$bstub; render_cli_env_groups --json" | jq -c .)" '[{"id":"evg-1","name":"common","services":["web"]}]'
lib "$bstub; render_cli_blueprint_sync_off shop" >/dev/null
expect "auto-sync off without --yes changes nothing" "$(grep -c '^patch' "$CALLS")" 0
lib "$bstub; render_cli_blueprint_sync_off shop --yes" >/dev/null
expect "auto-sync off with --yes" "$(grep '^patch' "$CALLS")" 'patch /blueprints/exs-1 {"autoSync":false}'
expect "an unknown Blueprint is refused" "$(lib "$bstub; (render_cli_blueprint_sync_off nope --yes) >/dev/null 2>&1; echo \$?")" 1

[ "$fails" = 0 ] && echo "All Render tests passed." || { echo "$fails Render test(s) failed."; exit 1; }
