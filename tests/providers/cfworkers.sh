#!/bin/bash
# Tests for providers/cfworkers.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/cfworkers). Run: bash tests/providers/cfworkers.sh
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
export CFWORKERS_TOKEN="cfw_secret_token_123" CLOUDFLARE_ACCOUNT_ID=acc1
: > "$CALLS"
# shellcheck source=../../providers/cfworkers.sh
. ./providers/cfworkers.sh
fresh() { : > "$CALLS"; rm -rf "$tmp/config/locks"; }
posts() { grep -cE '^curl (POST|PUT|PATCH|DELETE) ' "$CALLS"; }

# --- success ---
j="$(cfworkers_json)"
expect "json: phases" "$(echo "$j" | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: the live commit is the one of the build that made the live deployment" "$(echo "$j" | jq -c '.[] | select(.name == "alpha") | [.lastSha[0:7], .repo, .ref, .lastMsg, .latestId]')" \
  '["aaaaaaa","acme/worker-app","main","change bld-alpha-2","dpl-alpha-2"]'
expect "json: a failed build leaves the live deployment's commit unknown" "$(echo "$j" | jq -c '.[] | select(.name == "gamma") | [.lastSha, .repo, .latestId, .latestSha[0:7]]')" '[null,null,"bld-gamma-2","ddddddd"]'
expect "json: deployable with one production trigger" "$(echo "$j" | jq -c 'map({(.name): .deployable}) | add')" '{"alpha":true,"beta":true,"delta":false,"gamma":true}'
expect "json: custom domain first, then workers.dev, else none" "$(echo "$j" | jq -c 'map({(.name): .domain}) | add')" '{"alpha":"api.example.com","beta":"beta.acme.workers.dev","delta":null,"gamma":"gamma.acme.workers.dev"}'
expect "json: a build's environment variables are not in the list" "$(echo "$j" | grep -c 'do-not-print')" "0"
expect "status: a build's environment variables are never printed" "$(cfworkers_call GET /accounts/acc1/builds/builds/bld-alpha-2 | grep -c 'do-not-print')" "0"
expect "status: a deployment id" "$(cfworkers_status alpha dpl-alpha-1)" "$(printf 'dpl-alpha-1\tready\tdeployed')"
expect "status: a build id" "$(cfworkers_status alpha bld-alpha-9)" "$(printf 'bld-alpha-9\tbuilding\trunning')"
expect "latest: none without deployments or builds" "$(cfworkers_latest delta)" "$(printf 'none\t\tnone')"
fresh; d="$(cfworkers_deploy_json alpha --sha 0123456)"
expect "deploy: a build of the production trigger" "$(echo "$d" | jq -c '[.id, .phase]'):$(posts)" '["bld-alpha-10","queued"]:1'
expect "rollback target: the other version that served before" "$(cfworkers_rollback_target alpha | jq -c '[.id, .liveId, .versionId]')" '["dpl-alpha-1","dpl-alpha-2","ver-a1"]'
fresh; r="$(cfworkers_rollback alpha)"
expect "rollback: one new deployment" "$(echo "$r" | jq -c '[.id, .phase]'):$(grep -c '^curl POST .*/scripts/alpha/deployments$' "$CALLS")" '["dpl-alpha-3","ready"]:1'
fresh; c="$(cfworkers_cancel alpha bld-alpha-9)"
expect "cancel: a running build" "$(echo "$c" | jq -r .phase):$(grep -c '^curl PUT .*/builds/bld-alpha-9/cancel' "$CALLS")" "canceled:1"
expect "logs: every page, no escape characters" "$(cfworkers_logs alpha 10 | tr '\n' '|')" "Cloning repository|Uploading worker[2J|Success|"
expect "url: the custom domain" "$(cfworkers_url alpha)" "https://api.example.com"
expect "history: builds with their commit" "$( (table() { cat; }; cfworkers_history alpha 3) | sed -n 2p | cut -f2-5)" "$(printf 'success\taaaaaaa\tpush\t180s')"
doc="$(cfworkers_doctor)"
expect "doctor: the token works and its end" "$(echo "$doc" | jq -c '[.keyOk, .workers, .expiresAt]')" '[true,4,1798761600]'

# --- errors ---
fresh; msg="$( (cfworkers_deploy_json delta) 2>&1 )"; rc=$?
expect "deploy: a worker without a trigger starts nothing" "$rc:$(posts)" "1:0"
has "deploy: and says why" "$msg" "no Workers Builds trigger"
for o in --preview --no-cache; do
  fresh; msg="$( (cfworkers_deploy_json alpha $o) 2>&1 )"
  has "deploy $o is refused" "$msg" "Cloudflare Workers cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "deploy: a bad sha sends nothing" "$(fresh; (cfworkers_deploy_json alpha --sha 'x;y') >/dev/null 2>&1; echo "$?:$(grep -c '^curl' "$CALLS")")" "2:0"
# Under deploys (which has the start lock): an unclear failure keeps it.
fresh; CURLFAIL_WRITES=502 DEPLOYS_LIB=1 bash -c '. ./deploys; set +e; (cfworkers_deploy_json alpha)' >/dev/null 2>&1
expect "deploy: an unclear failure keeps the start lock" "$(find "$tmp/config/locks" -type f 2>/dev/null | grep -c .)" "1"
fresh; msg="$( (cfworkers_rollback beta) 2>&1 )"; rc=$?
expect "rollback: nothing earlier, nothing sent" "$rc:$(posts)" "1:0"
has "rollback: says why" "$msg" "no earlier deployment"
fresh; msg="$( (cfworkers_cancel alpha bld-alpha-2) 2>&1 )"; rc=$?
expect "cancel: a finished build is refused, nothing sent" "$rc:$(posts)" "1:0"
has "cancel: says why" "$msg" "stopped"
for f in "cfworkers_status alpha ../x" "cfworkers_latest a/b" "cfworkers_logs alpha 5 a?b" "cfworkers_rollback ../x"; do
  fresh; ( $f ) >/dev/null 2>&1; rc=$?
  expect "$f: refused without a call" "$([ "$rc" != 0 ] && echo fails):$(grep -c '^curl' "$CALLS")" "fails:0"
done
fresh; msg="$( (CURLSTUB=401 cfworkers_latest alpha) 2>&1 )"; rc=$?
expect "latest: a refused token is an error" "$rc" "1"
has "latest: names the fix" "$msg" "CFWORKERS_TOKEN"
expect "doctor: a refused key is reported" "$(CURLSTUB=401 cfworkers_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"
expect "the token is not in any logged call" "$(grep -c 'cfw_secret_token_123' "$CALLS")" "0"

fresh
expect "set-key saves a working token" "$(printf 'cfw_new\n' | cfworkers_set_key 2>&1 | tail -n 1)" "Cloudflare token saved and working."
expect "set-key: on security's stdin, in no argument" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-cfworkers -w "cfw_new"\]' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c cfw_new)" "1:0"

echo
[ "$fails" = 0 ] && echo "All Cloudflare Workers tests passed." || { echo "$fails failed."; exit 1; }
