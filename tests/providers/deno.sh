#!/bin/bash
# Tests for providers/deno.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/deno). Run: bash tests/providers/deno.sh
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
export DENO_DEPLOY_TOKEN="ddo_secret_token_123" DENO_DEPLOY_ORG=org-fixture
: > "$CALLS"
# shellcheck source=../../providers/deno.sh
. ./providers/deno.sh

expect "meta is one valid line with the token variable" "$(deno_meta | jq -c '[.id, .keyEnv[0], .defaultOn]')" '["deno","DENO_DEPLOY_TOKEN",false]'
expect "json: phases from the newest deployment" "$(deno_json | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"gamma":"failed"}'
expect "json: url, dashboard, sha, message" "$(deno_json | jq -r '.[] | select(.name == "alpha") | "\(.url) \(.dashboardUrl) \(.lastSha) \(.lastMsg)"')" "https://alpha.deno.dev https://dash.deno.com/projects/alpha aaaa333 Add page"
expect "json: a project without deployments is not deployable" "$(deno_json | jq -c '.[] | select(.name == "delta") | [.deployable, .fetchError]')" "[false,null]"
expect "json: nothing counts as auto" "$(deno_json | jq -c 'map(.auto) | unique')" "[null]"
expect "has: prints the name" "$(deno_has alpha)" "alpha"
expect "has: unknown is rc 1" "$(deno_has nope >/dev/null; echo $?)" "1"
expect "has: odd names never reach the API" "$(: > "$CALLS"; deno_has 'a/b' >/dev/null; grep -c '^curl' "$CALLS")" "0"

: > "$CALLS"
d="$(deno_deploy_json alpha)"
expect "deploy: redeploys the newest deployment" "$(echo "$d" | jq -c '[.id, .phase, .url]')" '["dpl-alpha-4","building","https://alpha.deno.dev"]'
expect "deploy: one POST, on the newest id" "$(grep -c '^curl POST .*/deployments/dpl-alpha-3/redeploy' "$CALLS")" "1"
# IDEAS 31: a preview branch's newer deployment never goes to production.
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"
f="$tmp/fx/deno/GET_v1_projects_alpha_deployments_limit_20_order_desc.json"
jq -c '[{"id":"dpl-alpha-9","status":"success","createdAt":"2026-03-05T10:00:00Z","relatedCommit":{"hash":"ffff999","branch":"feature/x"}}] + .' <(head -n 1 "$f") | { cat; echo 200; } > "$f.new" && mv "$f.new" "$f"
: > "$CALLS"; ( FIXTURES="$tmp/fx" deno_deploy_json alpha ) >/dev/null 2>&1
expect "deploy: the newest main deployment, not the preview branch's" "$(grep -c '^curl POST .*/deployments/dpl-alpha-3/redeploy' "$CALLS"):$(grep -c 'dpl-alpha-9' "$CALLS")" "1:0"
expect "latest: a preview branch's deployment is not the latest" "$(FIXTURES="$tmp/fx" deno_latest alpha | cut -f1)" "dpl-alpha-3"
expect "json: nor in the list" "$(FIXTURES="$tmp/fx" deno_json | jq -r '.[] | select(.name == "alpha") | "\(.latestId) \(.lastSha) \(.phase)"')" "dpl-alpha-3 aaaa333 ready"
expect "deploys deno latest: no preview branch either" "$(FIXTURES="$tmp/fx" deno_cli_latest alpha | jq -r '"\(.[0].id) \(map(select(.id == "dpl-alpha-9")) | length)"')" "dpl-alpha-3 0"
# A newer failed (or unfinished) deployment is named, not redeployed.
jq -c '[{"id":"dpl-alpha-8","status":"failed","createdAt":"2026-03-06T10:00:00Z","relatedCommit":{"hash":"eeee888","branch":"main"}}] + .' <(head -n 1 "$f") | { cat; echo 200; } > "$f.new" && cp "$f" "$f.keep" && mv "$f.new" "$f"
: > "$CALLS"; msg="$( (FIXTURES="$tmp/fx" deno_deploy_json alpha) 2>&1 >/dev/null )"
expect "deploy: the newest successful one, not the failed one" "$(grep -c '^curl POST .*/deployments/dpl-alpha-3/redeploy' "$CALLS"):$(grep -c 'dpl-alpha-8' "$CALLS")" "1:0"
has "deploy: says the newer one failed" "$msg" "the newer deployment dpl-alpha-8 failed; redeploying the newest successful one, dpl-alpha-3"
jq -c 'map(.status = "failed")' <(head -n 1 "$f") | { cat; echo 200; } > "$f.new" && mv "$f.new" "$f"
: > "$CALLS"; msg="$( (FIXTURES="$tmp/fx" deno_deploy_json alpha) 2>&1 )"
expect "deploy: nothing successful, no POST" "$(grep -c '^curl POST' "$CALLS")" "0"
has "deploy: and says why" "$msg" "no successful deployment"
mv "$f.keep" "$f"
mkdir -p "$DEPLOYS_CONFIG"; [ -f "$DEPLOYS_CONFIG/deno.json" ] && cp "$DEPLOYS_CONFIG/deno.json" "$tmp/deno.json.keep"
jq -n --slurpfile o <(cat "$DEPLOYS_CONFIG/deno.json" 2>/dev/null || echo '{}') '$o[0] + {branches:{alpha:"feature/x"}}' > "$tmp/d.json" && mv "$tmp/d.json" "$DEPLOYS_CONFIG/deno.json"
: > "$CALLS"; ( FIXTURES="$tmp/fx" deno_deploy_json alpha ) >/dev/null 2>&1
expect "deploy: branches in deno.json names the production branch" "$(grep -c '^curl POST .*/deployments/dpl-alpha-9/redeploy' "$CALLS")" "1"
if [ -f "$tmp/deno.json.keep" ]; then mv "$tmp/deno.json.keep" "$DEPLOYS_CONFIG/deno.json"; else rm -f "$DEPLOYS_CONFIG/deno.json"; fi
expect "deploy: a project without deployment sends no POST" "$(: > "$CALLS"; ( deno_deploy_json delta ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl POST' "$CALLS")")" "1:0"
for o in --sha --preview --no-cache; do
  : > "$CALLS"; msg="$( (deno_deploy_json alpha $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Deno Deploy cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "status: a finished deployment is ready" "$(deno_status alpha dpl-alpha-3 | cut -f2,3)" "$(printf 'ready\tsuccess')"
expect "latest: the newest deployment" "$(deno_latest alpha | cut -f1)" "dpl-alpha-3"
expect "latest: none without deployments" "$(deno_latest delta)" "$(printf 'none\t\tnone')"
# history: the deployments as a table
: > "$CALLS"
h="$(table() { cat; }; deno_history alpha 2)"
expect "history: n asked as the limit" "$(grep -c 'deployments?limit=2&order=desc$' "$CALLS")" 1
expect "history: rows, newest first" "$(echo "$h" | sed 1d | tr '\t\n' ' |')" "2026-03-02 10:00 success aaaa333 main|2026-03-01 10:00 success aaaa222 main|"
expect "history: header" "$(echo "$h" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tBRANCH')"
case "$h" in *"Add page"*) fail "history: no commit message" "$h" ;; *) ok "history: no commit message" ;; esac
expect "history: an odd id is refused before a call" "$(: > "$CALLS"; (deno_history '../x' 2) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
( deno_history alpha 0 ) >/dev/null 2>&1; expect "history: 0 is refused" "$?" 1
expect "status: an odd id is refused before a call" "$(: > "$CALLS"; (deno_status alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
# More than 100 projects: page 2 is read; an API that ignores page does not loop.
pg="$tmp/pg"; mkdir -p "$pg"; cp -R "$PWD/tests/fixtures/deno" "$pg/deno"
jq -n '[range(0;100) | {name:"p\(.)"}]' > "$pg/p1.json"
{ cat "$pg/p1.json"; echo 200; } > "$pg/deno/GET_v1_organizations_org-fixture_projects_limit_100.json"
{ echo '[{"name":"last"}]'; echo 200; } > "$pg/deno/GET_v1_organizations_org-fixture_projects_limit_100_page_2.json"
: > "$CALLS"
expect "list: a second page past 100 projects is read" "$(FIXTURES="$pg" deno_projects | jq 'length')" "101"
expect "list: page 2 asked with page=2" "$(grep -c 'projects?limit=100&page=2' "$CALLS")" "1"
{ cat "$pg/p1.json"; echo 200; } > "$pg/deno/GET_v1_organizations_org-fixture_projects_limit_100_page_2.json"
expect "list: an API that ignores page ends the read" "$(FIXTURES="$pg" deno_projects | jq 'length')" "100"
expect "url" "$(deno_url alpha)" "https://alpha.deno.dev"
expect "the token is not in any logged call" "$(grep -c 'ddo_secret_token_123' "$CALLS")" "0"

: > "$CALLS"
expect "set-key saves a working token" "$(printf 'ddo_new_token\n' | deno_set_key 2>&1 | tail -n 1)" "Deno Deploy token saved and working."
expect "set-key: the token went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-deno -w "ddo_new_token"\]' "$CALLS")" "1"
expect "set-key: and was in no argument" "$(grep -c '^security add' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c ddo_new_token)" "0:0"
: > "$CALLS"
expect "set-key refuses a token Deno Deploy does not take" "$(printf 'ddo_bad\n' | CURLSTUB=401 deno_set_key 2>&1 | tail -n 1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a token with a quote" "$(printf 'a"b\n' | deno_set_key 2>&1 | grep -c 'does not look like')" "1"

# rollback: the earlier successful deployment of the production branch goes live again
expect "rollback target: the one before the live deployment" "$(deno_rollback_target alpha | jq -c '[.id, .sha, .liveId, .wasLive]')" '["dpl-alpha-2","aaaa222","dpl-alpha-3",true]'
: > "$CALLS"; r="$(deno_rollback alpha)"
expect "rollback: redeploys the earlier one as production" "$(echo "$r" | jq -r '.id'):$(grep -c '^curl POST .*/deployments/dpl-alpha-2/redeploy' "$CALLS")" "dpl-alpha-5:1"
: > "$CALLS"; ( deno_rollback alpha dpl-alpha-2 ) >/dev/null 2>&1
expect "rollback: a given id is read first, then promoted" "$(grep -c '^curl GET .*/deployments/dpl-alpha-2$' "$CALLS"):$(grep -c '^curl POST .*/deployments/dpl-alpha-2/redeploy' "$CALLS")" "1:1"
: > "$CALLS"; msg="$( (deno_rollback alpha dpl-alpha-4) 2>&1 )"; rc=$?
expect "rollback: a deployment that is not successful is refused, no POST" "$rc:$(grep -c '^curl POST' "$CALLS")" "1:0"
: > "$CALLS"; msg="$( (deno_rollback alpha dpl-x-1) 2>&1 )"; rc=$?
expect "rollback: an id of another project is refused, no POST" "$rc:$(grep -c '^curl POST' "$CALLS"):$(grep -c 'does not belong to alpha' <<< "$msg")" "1:0:1"
: > "$CALLS"; ( deno_rollback alpha 'a/b' ) >/dev/null 2>&1
expect "rollback: an odd id sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
: > "$CALLS"; msg="$( (deno_rollback delta) 2>&1 )"; rc=$?
expect "rollback: a project without an earlier deployment is refused, no POST" "$rc:$(grep -c '^curl POST' "$CALLS")" "1:0"
expect "logs: the build log of the newest deployment, a JSON line or a plain one, no escape characters" "$(deno_logs alpha 10 | tr '\n' '|')" "Cloning[0m|plain line|Done|"
expect "logs: only the last lines" "$(deno_logs alpha 1)" "Done"
for f in "deno_off alpha" "deno_cancel alpha x"; do
  : > "$CALLS"; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused: $rc, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Deno Deploy cannot"
done

doc="$(deno_doctor)"
expect "doctor: key works, org and count" "$(echo "$doc" | jq -c '[.key, .keyOk, .org, .projects, .expiresAt, .rateLimit]')" '["env",true,"org-fixture",4,null,null]'
expect "doctor: a refused key is reported" "$(CURLSTUB=401 deno_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"
expect "no organization is said, not guessed" "$(DENO_DEPLOY_ORG='' deno_org 2>&1 | grep -c 'no organization')" "1"
expect "a bad organization id is refused" "$(DENO_DEPLOY_ORG='a/b' deno_org 2>&1)" 'Deno Deploy: "a/b" is not an organization id'

# Turning it on says that Deno is ending this API, also when a token is already there.
out="$(DEPLOYS_CONFIG="$tmp/enable" ./deploys providers enable deno 2>&1)"
has "enable: says the API is ending" "$out" "shuts down on 20 July 2026"

echo
[ "$fails" = 0 ] && echo "All Deno Deploy tests passed." || { echo "$fails failed."; exit 1; }
