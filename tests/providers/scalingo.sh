#!/bin/bash
# Tests for providers/scalingo.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/scalingo). Run: bash tests/providers/scalingo.sh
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
export SCALINGO_API_TOKEN="tk-us-secret123" SCALINGO_AUTH=https://api.osc-fr1.scalingo.com/v1
: > "$CALLS"
# shellcheck source=../../providers/scalingo.sh
. ./providers/scalingo.sh
fresh() { : > "$CALLS"; rm -rf "$tmp/config/locks"; }
writes() { grep -v '/tokens/exchange' "$CALLS" | grep -cE '^curl (POST|PUT|PATCH|DELETE) '; }

# --- success ---
j="$(scalingo_json)"
expect "json: own and organization apps, with phases" "$(echo "$j" | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: repo, branch, live commit, canonical domain" "$(echo "$j" | jq -c '.[] | select(.name == "alpha") | [.repo, .ref, .lastSha[0:7], .auto, .domain]')" '["acme/alpha-app","main","aaaaaaa",true,"www.example.com"]'
expect "json: a failed newest deployment keeps the live commit" "$(echo "$j" | jq -c '.[] | select(.name == "gamma") | [.lastSha[0:7], .latestId, .latestSha[0:7], .paused]')" '["ccccccc","dpl-gamma-2","ddddddd",true]'
expect "json: no linked repository is not deployable" "$(echo "$j" | jq -c '.[] | select(.name == "delta") | [.deployable, .auto, .repo]')" '[false,false,null]'
expect "status" "$(scalingo_status alpha dpl-alpha-3)" "$(printf 'dpl-alpha-3\tbuilding\tbuilding')"
expect "latest" "$(scalingo_latest alpha | cut -f1,2)" "$(printf 'dpl-alpha-3\tready')"
expect "latest: none without deployments" "$(scalingo_latest delta)" "$(printf 'none\t\tnone')"
fresh; d="$(scalingo_deploy_json alpha)"
expect "deploy: a manual deployment of the linked branch" "$(echo "$d" | jq -c '[.id, .phase]'):$(grep -c '^curl POST .*/apps/alpha/scm_repo_link/manual_deploy' "$CALLS")" '["dpl-alpha-4","queued"]:1'
fresh; msg="$(scalingo_off alpha)"
expect "off: one PATCH" "$(grep -c '^curl PATCH .*/apps/alpha/scm_repo_link' "$CALLS")" "1"
has "off: says so" "$msg" "no longer deploys on push"
fresh; msg="$(scalingo_off --all 2>&1)"
expect "off --all: those that are on; beta manual, delta unlinked" "$(grep -c '^curl PATCH ' "$CALLS")" "2"
has "off --all: skips an app without a repository" "$msg" "delta has no linked repository"
expect "logs: the deployment's output, no escape characters" "$(scalingo_logs alpha 2 dpl-alpha-3 | tr '\n' '|')" "Building[2J|Done|"
expect "history" "$( (table() { cat; }; scalingo_history alpha 3) | sed -n 2p | cut -f2-5)" "$(printf 'success\taaaaaaa\t-\t95s')"
expect "doctor: the token works" "$(scalingo_doctor | jq -c '[.keyOk, .apps]')" '[true,4]'
expect "url" "$(scalingo_url alpha)" "https://alpha.osc-fr1.scalingo.io"

# --- errors ---
fresh; msg="$( (scalingo_deploy_json delta) 2>&1 )"; rc=$?
expect "deploy: no linked repository starts nothing" "$rc:$(writes)" "1:0"
has "deploy: and says why" "$msg" "git push"
for o in --sha --preview --no-cache; do
  fresh; msg="$( (scalingo_deploy_json alpha $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Scalingo cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
for f in "scalingo_rollback alpha" "scalingo_cancel alpha dpl-alpha-3"; do
  fresh; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Scalingo cannot"
done
# A start that fails without a clear "no" (only the start itself fails here, not the sign-in) keeps its lock.
cp "$tmp/bin/curl" "$tmp/curl.fake"
printf '#!/bin/bash\ncase "$*" in *manual_deploy*) cat >/dev/null; printf "{}\\n502"; exit 0 ;; esac\nexec bash "%s/curl.fake" "$@"\n' "$tmp" > "$tmp/bin/curl"
fresh; msg="$(DEPLOYS_LIB=1 bash -c '. ./deploys; set +e; (scalingo_deploy_json alpha)' 2>&1)"; rc=$?
expect "deploy: an unclear failure keeps the start lock" "$rc:$(find "$tmp/config/locks" -type f 2>/dev/null | grep -c .)" "1:1"
has "deploy: says it may have started" "$msg" "may have started"
expect "deploy: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
cp "$tmp/curl.fake" "$tmp/bin/curl"
# The log address comes from the API: the bearer token goes nowhere else.
mkdir -p "$tmp/fx"; cp -R tests/fixtures/scalingo "$tmp/fx/scalingo"
for u in https://evil.example.com/x https://scalingo.com.evil.example/x https://a@evil.example/x.scalingo.com http://api.scalingo.com/x; do
  printf '{"deployment":{"id":"dpl-alpha-3","status":"success","links":{"output":"%s"}}}\n200\n' "$u" > "$tmp/fx/scalingo/GET_v1_apps_alpha_deployments_dpl-alpha-3.json"
  fresh; FIXTURES="$tmp/fx" bash -c '. ./providers/scalingo.sh; scalingo_logs alpha 5 dpl-alpha-3' >/dev/null 2>&1; rc=$?
  expect "logs: $u is not asked" "$rc:$(grep -c 'evil\|^curl GET http:' "$CALLS")" "1:0"
done
for f in "scalingo_status alpha ../x" "scalingo_latest a/b" "scalingo_logs alpha 5 a?b" "scalingo_off ../x"; do
  fresh; ( $f ) >/dev/null 2>&1; rc=$?
  expect "$f: refused without a call" "$([ "$rc" != 0 ] && echo fails):$(grep -c '^curl' "$CALLS")" "fails:0"
done
fresh; msg="$( (CURLSTUB=401 scalingo_latest alpha) 2>&1 )"; rc=$?
expect "latest: a refused token is an error" "$rc" "1"
has "latest: names the fix" "$msg" "SCALINGO_API_TOKEN"
expect "doctor: a refused key is reported" "$(CURLSTUB=401 scalingo_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"
expect "the token is not in any logged call" "$(grep -c 'tk-us-secret123\|jwt.fixture' "$CALLS")" "0"

fresh
expect "set-key saves a working token" "$(printf 'tk-us-new\n' | scalingo_set_key 2>&1 | tail -n 1)" "Scalingo token saved and working."
expect "set-key: on security's stdin, in no argument" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-scalingo -w "tk-us-new"\]' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c tk-us-new)" "1:0"

echo
[ "$fails" = 0 ] && echo "All Scalingo tests passed." || { echo "$fails failed."; exit 1; }
