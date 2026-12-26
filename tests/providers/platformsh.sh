#!/bin/bash
# Tests for providers/platformsh.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/platformsh). Run: bash tests/providers/platformsh.sh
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
export PLATFORMSH_CLI_TOKEN="psh_secret_token_123" PLATFORMSH_AUTH=https://api.upsun.com
: > "$CALLS"
# shellcheck source=../../providers/platformsh.sh
. ./providers/platformsh.sh

expect "meta is one valid line with the token variables" "$(platformsh_meta | jq -c '[.id, .keyEnv[0], .keyEnv[1], .defaultOn, .caps.logs, .caps.sha]')" '["platformsh","PLATFORMSH_CLI_TOKEN","UPSUN_CLI_TOKEN",false,true,false]'
: > "$CALLS"; list="$(platformsh_json)"
expect "json: phases, across two pages of projects" "$(echo "$list" | jq -c 'map({(.name): .phase}) | add')" '{"Alpha":"ready","Beta":"building","Delta":null,"Gamma":"failed"}'
expect "json: the token is exchanged once per list" "$(grep -c '^curl POST .*/oauth2/token$' "$CALLS")" "1"
expect "the tokens are in no command line" "$(grep '^curl' "$CALLS" | grep -cE 'psh_secret_token_123|access_fixture')" "0"
expect "json: the live commit only after a successful deploy" "$(echo "$list" | jq -c 'map({(.name): (.lastSha != null)}) | add')" '{"Alpha":true,"Beta":false,"Delta":false,"Gamma":false}'
expect "json: the own domain, and paused" "$(echo "$list" | jq -c '[(.[] | select(.id == "alpha") | .domain), (.[] | select(.id == "delta") | .paused, .deployable)]')" '["alpha.example.com",true,false]'
: > "$CALLS"
expect "deploy: redeploys production" "$(platformsh_deploy_json alpha | jq -c '[.id, .phase]')" '["act4","queued"]'
expect "deploy: one POST besides the login" "$(grep '^curl POST' "$CALLS" | grep -vc 'oauth2/token')" "1"
expect "deploy: --sha is refused before any call" "$(: > "$CALLS"; ( platformsh_deploy_json alpha --sha abc1234 ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
expect "deploy: a paused project has nothing to redeploy" "$(: > "$CALLS"; ( platformsh_deploy_json delta ) >/dev/null 2>&1; echo $?:"$(grep -c '/redeploy$' "$CALLS")")" "1:0"
# A redeploy whose answer is unclear (502) may have started: the lock stays, a second start is refused.
pg="$tmp/fx"; mkdir -p "$pg"; cp -R "$PWD/tests/fixtures/platformsh" "$pg/platformsh"
printf '{}\n502\n' > "$pg/platformsh/POST_projects_alpha_environments_main_redeploy.json"
# The locks are the CLI's own, so this one goes through deploys.
cli() { DEPLOYS_LIB=1 HOME="$tmp" NO_COLOR=1 /bin/bash -c '. ./deploys; set +e; platformsh_deploy_json alpha' >/dev/null 2>&1; }
rm -rf "$DEPLOYS_CONFIG"; mkdir -p "$DEPLOYS_CONFIG"; cp "$pg/platformsh/config/providers.json" "$DEPLOYS_CONFIG/"
msg="$(FIXTURES="$pg" DEPLOYS_LIB=1 HOME="$tmp" NO_COLOR=1 /bin/bash -c '. ./deploys; set +e; platformsh_deploy_json alpha' 2>&1)"
expect "deploy: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
rm -rf "$DEPLOYS_CONFIG/locks"
FIXTURES="$pg" cli
: > "$CALLS"; cli; rc=$?
expect "deploy: after an unclear failure a second start is refused, nothing sent" "$rc:$(grep -c '^curl POST' "$CALLS")" "1:0"
: > "$CALLS"
expect "cancel: a running activity" "$(platformsh_cancel alpha act3 | jq -r .phase)" "canceled"
expect "cancel: the cancel link is used" "$(grep -c '^curl POST .*/projects/alpha/activities/act3/cancel$' "$CALLS")" "1"
expect "cancel: a finished one is refused" "$(: > "$CALLS"; ( platformsh_cancel alpha act2 ) >/dev/null 2>&1; echo $?:"$(grep -c '/cancel$' "$CALLS")")" "1:0"
expect "logs: the lines of the activity" "$(platformsh_logs alpha 200 act3)" "$(printf 'Building application\nDeploying environment')"
expect "links: only the path of a link is followed" "$(platformsh_path 'https://elsewhere.example.com/a?x[0]=1')" '/a?x%5B0%5D=1'
has "history: the trigger" "$(table() { cat; }; platformsh_history alpha 3)" "redeploy"
# --- errors ---
out="$( (CURLSTUB=401 platformsh_json) 2>&1 )"
has "a refused token names the fix" "$out" "set-key"
expect "set-key: a refused token is not saved" "$(: > "$CALLS"; echo bad_token | ( CURLSTUB=401 platformsh_set_key ) >/dev/null 2>&1; echo $?:"$(grep -c 'security -i' "$CALLS")")" "1:0"

echo
[ "$fails" = 0 ] && echo "All Platform.sh tests passed." || { echo "$fails failed."; exit 1; }
