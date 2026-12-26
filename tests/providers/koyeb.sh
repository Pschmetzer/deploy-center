#!/bin/bash
# Tests for providers/koyeb.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/koyeb). Run: bash tests/providers/koyeb.sh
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
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $* STDIN[$(cat)]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
export KOYEB_TOKEN="kyb_secret_token_123"
: > "$CALLS"
# shellcheck source=../../providers/koyeb.sh
. ./providers/koyeb.sh

expect "meta is one valid line with the token variable" "$(koyeb_meta | jq -c '[.id, .keyEnv[0], .defaultOn]')" '["koyeb","KOYEB_TOKEN",false]'
expect "json: phases from the newest deployment" "$(koyeb_json | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: id, dashboard and the newest deployment" "$(koyeb_json | jq -r '.[] | select(.name == "alpha") | "\(.id) \(.dashboardUrl) \(.latestId)"')" "svc-alpha https://app.koyeb.com/services/svc-alpha dep-alpha-3"
expect "json: a service without a state has no phase" "$(koyeb_json | jq -c '.[] | select(.name == "delta") | [.phase, .fetchError]')" "[null,null]"
expect "json: a service without any deployment is not deployable" "$(koyeb_json | jq -c 'map({(.name): .deployable}) | add')" '{"alpha":true,"beta":true,"delta":false,"gamma":true}'
expect "json: lastSha is the active deployment, not a failed newest one" "$(koyeb_json | jq -c '.[] | select(.name == "gamma") | [.lastSha, .lastMsg, .latestId, .liveId, .fetchError]')" '["900d001","good change","dep-gamma-2","dep-gamma-1",null]'
expect "json: an active deployment that cannot be read is no sha and says so" "$(koyeb_json | jq -c '.[] | select(.name == "alpha") | [.lastSha, .fetchError]')" '[null,"could not read which deployment is live"]'
expect "json: repository and branch from the definition; none when it pins a commit or has no Git source" "$(koyeb_json | jq -c 'map({(.name): [.repo, .ref]}) | add | [.alpha, .beta, .gamma]')" '[["example/alpha","main"],[null,null],[null,null]]'
expect "json: nothing counts as auto" "$(koyeb_json | jq -c 'map(.auto) | unique')" "[null]"
expect "json: the app's domain, a custom one first, the route's path" "$(koyeb_json | jq -c 'map({(.name): [.domain, .url]}) | add')" \
  '{"alpha":["www.example.com","https://www.example.com"],"beta":[null,null],"delta":[null,null],"gamma":["gamma-acme.koyeb.app","https://gamma-acme.koyeb.app/api"]}'
expect "json: apps that cannot be read leave no address and say so" \
  "$(koyeb_apps() { return 1; }; koyeb_json | jq -c '.[] | select(.name == "alpha") | [.domain, .url, .fetchWarn]')" '[null,null,"public domains could not be read"]'
# A service with an odd id is not asked about, and its row says so.
koyeb_services() { echo '{"services":[{"id":"a/b","name":"odd","status":"HEALTHY"}]}'; }
: > "$CALLS"
expect "json: an odd service id is a row with an error, nothing is sent" "$(koyeb_json | jq -c '.[0] | [.name, .fetchError, .phase]'):$(grep -c '^curl' "$CALLS")" '["odd","odd service id; not asked",null]:0'
unset -f koyeb_services; . ./providers/koyeb.sh
expect "has: prints the id" "$(koyeb_has alpha)" "svc-alpha"
expect "has: unknown is rc 1" "$(koyeb_has nope >/dev/null; echo $?)" "1"
expect "has: odd names never reach the API" "$(: > "$CALLS"; koyeb_has 'a/b' >/dev/null; grep -c '^curl' "$CALLS")" "0"

: > "$CALLS"
d="$(koyeb_deploy_json svc-alpha)"
expect "deploy: redeploys the service" "$(echo "$d" | jq -c '[.id, .phase]')" '["dep-alpha-4","building"]'
expect "deploy: one POST, the redeploy of the service" "$(grep -c '^curl POST .*/services/svc-alpha/redeploy' "$CALLS")" "1"
expect "deploy: a bad id sends no POST" "$(: > "$CALLS"; ( koyeb_deploy_json "a/b" ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl POST' "$CALLS")")" "1:0"
for o in --sha --preview --no-cache; do
  : > "$CALLS"; msg="$( (koyeb_deploy_json svc-alpha $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Koyeb cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "status: a finished deployment is ready" "$(koyeb_status svc-alpha dep-alpha-3 | cut -f2,3)" "$(printf 'ready\tHEALTHY')"
expect "latest: the newest deployment" "$(koyeb_latest svc-alpha | cut -f1)" "dep-alpha-3"
expect "latest: none without deployments" "$(koyeb_latest svc-delta)" "$(printf 'none\t\tnone')"
expect "status: an odd id is refused before a call" "$(: > "$CALLS"; (koyeb_status svc-alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "2:0"
# history: the deployments as a table
h="$(table() { cat; }; koyeb_history svc-alpha 3)"
expect "history: header" "$(echo "$h" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK')"
expect "history: a running push, no TOOK" "$(echo "$h" | sed -n 2p)" "$(printf '2026-03-03 10:00\tSTARTING\tabcdef1\tgit\t-')"
expect "history: an offset time read as UTC, took to succeeded" "$(echo "$h" | sed -n 3p)" "$(printf '2026-03-02 11:00\tHEALTHY\t-\tresync\t120s')"
expect "history: an error, took to terminated, no metadata" "$(echo "$h" | sed -n 4p | cut -f2-5)" "$(printf 'ERROR\t-\t-\t15s')"
expect "history: an odd id is refused before a call" "$(: > "$CALLS"; (koyeb_history '../x' 3) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
( koyeb_history svc-alpha x ) >/dev/null 2>&1; expect "history: a non-number is refused" "$?" 1
# More than 100 services: the second page is read with offset=100 and both are listed.
pg="$tmp/pg"; mkdir -p "$pg"; cp -R "$PWD/tests/fixtures/koyeb" "$pg/koyeb"
jq -n '{services:[range(0;100) | {id:"svc-p\(.)", name:"p\(.)", status:"HEALTHY", latest_deployment_id:"dep-x"}]}' > "$pg/p1.json"
{ cat "$pg/p1.json"; echo; echo 200; } > "$pg/koyeb/GET_v1_services_limit_100.json"
{ echo '{"services":[{"id":"svc-last","name":"last","status":"HEALTHY","latest_deployment_id":"dep-x"}]}'; echo 200; } > "$pg/koyeb/GET_v1_services_limit_100_offset_100.json"
: > "$CALLS"
expect "list: a second page past 100 services is read" "$(FIXTURES="$pg" koyeb_services | jq '.services | length')" "101"
expect "list: the second page asked with offset=100" "$(grep -c 'services?limit=100&offset=100' "$CALLS")" "1"
expect "has: finds a service on the second page" "$(FIXTURES="$pg" koyeb_has last)" "svc-last"
expect "url" "$(koyeb_url svc-alpha)" "https://app.koyeb.com/services/svc-alpha"
expect "the token is not in any logged call" "$(grep -c 'kyb_secret_token_123' "$CALLS")" "0"

: > "$CALLS"
expect "set-key saves a working token" "$(printf 'kyb_new_token\n' | koyeb_set_key 2>&1 | tail -n 1)" "Koyeb token saved and working."
expect "set-key: the token went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-koyeb -w "kyb_new_token"\]' "$CALLS")" "1"
expect "set-key: and was in no argument" "$(grep -c '^security add' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c kyb_new_token)" "0:0"
: > "$CALLS"
expect "set-key refuses a token Koyeb does not take" "$(printf 'kyb_bad\n' | CURLSTUB=401 koyeb_set_key 2>&1 | tail -n 1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a token with a quote" "$(printf 'a"b\n' | koyeb_set_key 2>&1 | grep -c 'does not look like')" "1"

for f in "koyeb_off alpha" "koyeb_rollback alpha"; do
  : > "$CALLS"; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused: $rc, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Koyeb cannot"
done

# cancel: only a deployment that is still being made; one POST
: > "$CALLS"; c="$(koyeb_cancel svc-alpha dep-alpha-4)"
expect "cancel: a pending deployment is cancelled" "$(echo "$c" | jq -c '[.id, .phase]'):$(grep -c '^curl POST .*/deployments/dep-alpha-4/cancel' "$CALLS")" '["dep-alpha-4","canceled"]:1'
: > "$CALLS"; msg="$( (koyeb_cancel svc-alpha dep-alpha-3) 2>&1 )"; rc=$?
expect "cancel: a healthy deployment is refused, nothing posted" "$rc:$(grep -c '^curl POST' "$CALLS")" "1:0"
has "cancel: says why" "$msg" "HEALTHY"
expect "cancel: odd ids never reach the API" "$( : > "$CALLS"; (koyeb_cancel svc-alpha '../x') >/dev/null 2>&1; echo "$?:$(grep -c '^curl' "$CALLS")")" "1:0"
# logs: the newest deployment's build log, oldest line first, control characters gone; --runtime for the service's own
expect "logs: build log, oldest first, no escape characters" "$(koyeb_logs svc-alpha 200 | tr '\n' '|')" "Step 1: clone[2J|Step 2: build|"
expect "logs: --runtime reads the service's log" "$(koyeb_logs svc-alpha 200 --runtime)" "listening on 8000"
: > "$CALLS"; koyeb_logs svc-alpha 200 dep-alpha-3 >/dev/null 2>&1
expect "logs: a named deployment is read from when it was made, not the API's last 15 minutes" "$(grep -c 'logs/query?type=build&deployment_id=dep-alpha-3&start=2026-03-02T10%3A00%3A00Z&' "$CALLS")" "1"
expect "logs: an odd deployment id is refused before a call" "$( : > "$CALLS"; (koyeb_logs svc-alpha 10 'a/b') >/dev/null 2>&1; echo "$?:$(grep -c '^curl' "$CALLS")")" "1:0"

doc="$(koyeb_doctor)"
expect "doctor: key works and the count" "$(echo "$doc" | jq -c '[.key, .keyOk, .services, .expiresAt, .rateLimit]')" '["env",true,4,null,null]'
expect "doctor: a refused key is reported" "$(CURLSTUB=401 koyeb_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

# The token stays out of curl's environment (and jq's).
cp "$tmp/bin/curl" "$tmp/curl.fake"
printf '#!/bin/bash\nenv > "%s/curl.env"\nexec bash "%s/curl.fake" "$@"\n' "$tmp" "$tmp" > "$tmp/bin/curl"
( unset HTTP_AUTH; koyeb_services >/dev/null )
expect "the token is not in curl's environment" "$(grep -c '^HTTP_AUTH=' "$tmp/curl.env"):$([ -s "$tmp/curl.env" ] && echo seen)" "0:seen"
cp "$tmp/curl.fake" "$tmp/bin/curl"

# Through the CLI, as the integrations call it: a name is looked up, an unknown one never reaches a change.
# A service now names its repository, so the CLI reads that repository's shared rules (deploy-center.json) before a
# deploy: this gh says there is no such file. One that cannot be asked refuses the deploy (fail closed).
printf '#!/bin/bash\ncase "$*" in *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;; *) echo "{}" ;; esac\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
cli() { : > "$CALLS"; rm -rf "$tmp/cli/locks"; DEPLOYS_CONFIG="$tmp/cli" bash ./deploys koyeb "$@" 2>&1; }
DEPLOYS_CONFIG="$tmp/cli" bash ./deploys providers enable koyeb >/dev/null 2>&1
out="$(cli deploy-json alpha)"
expect "cli deploy-json by name redeploys that service" "$?:$(grep -c '^curl POST .*/services/svc-alpha/redeploy' "$CALLS")" "0:1"
expect "cli deploy-json by id still works" "$(cli deploy-json svc-alpha >/dev/null; echo $?:"$(grep -c '^curl POST .*/services/svc-alpha/redeploy' "$CALLS")")" "0:1"
out="$(cli deploy-json nope)"
expect "cli deploy-json: an unknown name fails, nothing sent" "$?:$(grep -c '^curl POST' "$CALLS")" "1:0"
has "cli deploy-json: and says so" "$out" 'No Koyeb service named "nope"'

# An unclear failure says it may have started once, not twice (start_post prints it; the message must not repeat it).
rm -rf "$DEPLOYS_CONFIG/locks"; msg="$( (CURLFAIL_WRITES=502 koyeb_deploy_json svc-alpha) 2>&1 )"
expect "deploy: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
echo
[ "$fails" = 0 ] && echo "All Koyeb tests passed." || { echo "$fails failed."; exit 1; }
