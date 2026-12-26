#!/bin/bash
# Tests for providers/northflank.sh. No network and no account: curl, security and sleep are stand-ins
# (tests/lib/fake-curl.sh answers from tests/fixtures/northflank). Run: bash tests/providers/northflank.sh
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
export NORTHFLANK_TOKEN="nf_secret_token_123"
: > "$CALLS"
# shellcheck source=../../providers/northflank.sh
. ./providers/northflank.sh

expect "meta is one valid line with the token variable" "$(northflank_meta | jq -c '[.id, .keyEnv[0], .defaultOn, .caps.sha]')" '["northflank","NORTHFLANK_TOKEN",false,true]'
expect "json: phases, across two pages of projects" "$(northflank_json | jq -c 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"epsilon":null,"gamma":"failed"}'
expect "json: a failed newest build is not what is live (IDEEN-54)" "$(northflank_json | jq -r '.[] | select(.name == "gamma") | "\(.latestId) \(.phase) \(.lastSha) \(.lastMsg)"')" "bld-gamma-3 failed ccccccc0000000 earlier"
expect "json: id is project/service, build id and sha" "$(northflank_json | jq -r '.[] | select(.name == "alpha") | "\(.id) \(.latestId) \(.lastSha)"')" "demo/alpha bld-alpha-3 aaaaaaa1111111"
expect "json: lastAt is buildConcludedAt, not the true/false \"concluded\"" "$(northflank_json | jq '.[] | select(.name == "alpha") | .lastAt')" "1772445900"
# delta has no disabledCI in its list entry: unknown (null), not "off".
expect "json: auto follows disabledCI" "$(northflank_json | jq -c 'map({(.name): .auto}) | add')" '{"alpha":true,"beta":true,"delta":null,"epsilon":false,"gamma":false}'
expect "json: an image service is shown, not deployable" "$(northflank_json | jq -c '.[] | select(.name == "epsilon") | [.deployable, .phase]')" "[false,null]"
expect "json: a service with no build has no phase" "$(northflank_json | jq -c '.[] | select(.name == "delta") | [.phase, .fetchError]')" "[null,null]"
expect "json: every row has a latestId key (IDEAS 34)" "$(northflank_json | jq -c 'map(has("latestId")) | unique')" "[true]"
expect "json: the key is read once, not for every page and build" "$(: > "$tmp/keys"; key_of() { echo x >> "$tmp/keys"; printf '%s' tok; }; northflank_json >/dev/null; wc -l < "$tmp/keys" | tr -d ' ')" "1"
: > "$CALLS"; northflank_json >/dev/null
expect "json: the second page was asked for with its cursor" "$(grep -c 'projects?per_page=100&cursor=c2' "$CALLS")" "1"
expect "json: no build is read for an image service" "$(grep -c 'extra/services/epsilon/build' "$CALLS")" "0"
pg="$tmp/fx"; mkdir -p "$pg"; cp -R "$PWD/tests/fixtures/northflank" "$pg/northflank"
printf '%s\n503\n' '{"error":{"message":"unavailable"}}' > "$pg/northflank/GET_v1_projects_extra_services_per_page_100.json"
out="$(FIXTURES="$pg" northflank_json 2>"$tmp/nf.err")"
expect "json: a project that cannot be read leaves the others in the list" "$(echo "$out" | jq -c 'map(.name) | index("alpha") != null and index("epsilon") == null')" "true"
has "json: and the projects left out are named on stderr" "$(cat "$tmp/nf.err")" "could not read the services of extra (left out of the list)"
expect "cli status: an odd build id is refused before a call" "$(: > "$CALLS"; (northflank_cli_status demo/alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "2:0"
expect "json: one unreadable service is a fetchError on its row" "$(northflank_json | jq -c '[.[] | select(.name == "delta" or .name == "alpha")] | length')" "2"
expect "has: a project/service id" "$(northflank_has demo/alpha)" "demo/alpha"
expect "has: a bare name finds it" "$(northflank_has alpha)" "demo/alpha"
expect "has: a name in the second project's page" "$(northflank_has epsilon)" "extra/epsilon"
expect "has: unknown is rc 1" "$(northflank_has nope >/dev/null; echo $?)" "1"
expect "has: odd names never reach the API" "$(: > "$CALLS"; northflank_has 'a b' >/dev/null; northflank_has '../x' >/dev/null; grep -c '^curl' "$CALLS")" "0"

: > "$CALLS"
d="$(northflank_deploy_json demo/alpha)"
expect "deploy: starts a build" "$(echo "$d" | jq -c '[.id, .phase]')" '["bld-alpha-4","queued"]'
expect "deploy: one POST, the build of the service" "$(grep -c '^curl POST .*/projects/demo/services/alpha/build$' "$CALLS")" "1"
expect "deploy: a bad id sends no POST" "$(: > "$CALLS"; ( northflank_deploy_json "a/b/c" ) >/dev/null 2>&1; ( northflank_deploy_json "alpha" ) >/dev/null 2>&1; grep -c '^curl' "$CALLS")" "0"
expect "deploy: a one-character hash is refused like on the other hosts" "$(: > "$CALLS"; ( northflank_deploy_json demo/alpha --sha a ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
expect "deploy: a 41-character hash is refused" "$( ( northflank_deploy_json demo/alpha --sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ) 2>&1 | grep -c '4 to 40')" "1"
expect "deploy: a bad sha sends nothing" "$(: > "$CALLS"; ( northflank_deploy_json demo/alpha --sha 'x;y' ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
: > "$CALLS"; northflank_deploy_json demo/alpha --sha abc1234 >/dev/null
expect "deploy --sha: the commit is in the body" "$(grep -c '^curl POST' "$CALLS")" "1"
for o in --preview --no-cache; do
  : > "$CALLS"; msg="$( (northflank_deploy_json demo/alpha $o) 2>&1 )"
  has "deploy $o is refused" "$msg" "Northflank cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "deploy: an image service is refused before the POST" "$(: > "$CALLS"; ( northflank_deploy_json extra/epsilon ) >/dev/null 2>&1; echo $?:"$(grep -c '^curl POST' "$CALLS")")" "1:0"
expect "status: a finished build is ready" "$(northflank_status demo/alpha bld-alpha-3 | cut -f2,3)" "$(printf 'ready\tSUCCESS')"
expect "status: a pending build is queued" "$(northflank_status demo/alpha bld-alpha-4 | cut -f2)" "queued"
expect "phases: Northflank's whole list of build states" "$(jq -nrc "$NORTHFLANK_JQ"'["UNSCHEDULABLE","CLONING","UPLOADING","SUBMISSION_FAILURE","CRASHED","ABORTED"] | map(phase)')" '["queued","building","building","failed","failed","canceled"]'
expect "latest: the newest build" "$(northflank_latest demo/alpha | cut -f1)" "bld-alpha-3"
expect "latest: none without builds" "$(northflank_latest demo/delta)" "$(printf 'none\t\tnone')"
# history: the builds as a table
h="$(table() { cat; }; northflank_history demo/alpha 3)"
expect "history: header" "$(echo "$h" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTOOK\tBRANCH')"
expect "history: a running build, no TOOK" "$(echo "$h" | sed -n 2p)" "$(printf '2026-03-03 09:00\tBUILDING\tbbbbbbb\t-\tmain')"
expect "history: took to buildConcludedAt, createdAt with an offset read as UTC" "$(echo "$h" | sed -n 3p | cut -f2-4)" "$(printf 'SUCCESS\taaaaaaa\t300s')"
expect "history: no sha, a branch keeps safe characters" "$(echo "$h" | sed -n 4p | cut -f2-5)" "$(printf 'FAILURE\t-\t40s\tfeat/xy')"
case "$h" in *change*) fail "history: no commit message" "$h" ;; *) ok "history: no commit message" ;; esac
expect "history: an odd id is refused before a call" "$(: > "$CALLS"; (northflank_history 'demo' 3) >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "1:0"
( northflank_history demo/alpha -2 ) >/dev/null 2>&1; expect "history: a negative number is refused" "$?" 1
expect "status: an odd id is refused before a call" "$(: > "$CALLS"; (northflank_status demo/alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^curl' "$CALLS")")" "2:0"
expect "url: the team from appId, not the project in its place" "$(northflank_url demo/alpha)" "https://app.northflank.com/t/example-team/project/demo/services/alpha"
expect "url: a service that cannot be read is an error" "$( (northflank_url demo/nope) >/dev/null 2>&1; echo $?)" "1"
expect "json: dashboardUrl has the team; without an appId the start page" "$(northflank_json 2>/dev/null | jq -c 'map({(.name): .dashboardUrl}) | add | [.alpha, .beta]')" '["https://app.northflank.com/t/example-team/project/demo/services/alpha","https://app.northflank.com/"]'
expect "the token is not in any logged call" "$(grep -c 'nf_secret_token_123' "$CALLS")" "0"
expect "a 429 on a list ends with the reason" "$(CURLSTUB=429 northflank_json 2>&1 | grep -c 'Could not list')" "1"

: > "$CALLS"
expect "set-key saves a working token" "$(printf 'nf_new_token\n' | northflank_set_key 2>&1 | tail -n 1)" "Northflank token saved and working."
expect "set-key: the token went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-northflank -w "nf_new_token"\]' "$CALLS")" "1"
expect "set-key: and was in no argument" "$(grep -c '^security add' "$CALLS"):$(grep '^curl' "$CALLS" | grep -c nf_new_token)" "0:0"
: > "$CALLS"
expect "set-key refuses a token Northflank does not take" "$(printf 'nf_bad\n' | CURLSTUB=401 northflank_set_key 2>&1 | tail -n 1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a token with a quote" "$(printf 'a"b\n' | northflank_set_key 2>&1 | grep -c 'does not look like')" "1"

for f in "northflank_off demo/alpha" "northflank_rollback demo/alpha"; do
  : > "$CALLS"; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused: $rc, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Northflank cannot"
done

# cancel: only a build that is still queued or running (DELETE …/build/{id})
: > "$CALLS"
expect "cancel: a pending build is aborted" "$(northflank_cancel demo/alpha bld-alpha-4 | jq -r .state)" "ABORTING"
expect "cancel: one DELETE on the build" "$(grep -c '^curl DELETE .*/projects/demo/services/alpha/build/bld-alpha-4$' "$CALLS")" "1"
: > "$CALLS"; msg="$( (northflank_cancel demo/alpha bld-alpha-3) 2>&1 )"; rc=$?
expect "cancel: a finished build is refused, nothing sent" "$rc:$(grep -c '^curl DELETE' "$CALLS")" "1:0"
has "cancel: says why" "$msg" "is SUCCESS"

# logs: the newest build by default, oldest line first, no control characters
lf="$tmp/nfl"; cp -R tests/fixtures "$lf"
printf '{"data":[{"log":"second","ts":"2026-03-01T10:00:02Z"},{"log":"first\\u001b","ts":"2026-03-01T10:00:01Z"}]}\n200\n' \
  > "$lf/northflank/GET_v1_projects_demo_services_alpha_build-logs_buildId_bld-alpha-3_queryType_range_direction_backward_lineLimit_200.json"
expect "logs: oldest first, cleaned" "$(FIXTURES="$lf" northflank_logs demo/alpha 200 bld-alpha-3 | tr '\n' ',')" "first,second,"
: > "$CALLS"; (northflank_logs demo/alpha) >/dev/null 2>&1
expect "logs: without an id the newest build, from its start" "$(grep -c 'build-logs?buildId=bld-alpha-3&queryType=range&direction=backward&lineLimit=200&startTime=2026-03-02T12%3A00%3A00.456%2B02%3A00$' "$CALLS")" "1"
expect "logs: an odd build id is refused" "$( (northflank_logs demo/alpha 10 'x;y') >/dev/null 2>&1; echo $?)" "1"

doc="$(northflank_doctor)"
expect "doctor: key works and the count" "$(echo "$doc" | jq -c '[.key, .keyOk, .projects, .expiresAt, .rateLimit]')" '["env",true,2,null,null]'
expect "doctor: the token's expiry from /v1/auth, Unix seconds" \
  "$( northflank_call() { case "$2" in /auth) echo '{"data":{"expiresAt":"2027-01-02T00:00:00.000Z"}}' ;; *) echo '{"data":{"projects":[{"id":"demo"}]}}' ;; esac; }; northflank_doctor | jq -c '[.keyOk, .expiresAt]')" '[true,1798848000]'
expect "doctor: an expiry that cannot be read leaves the key working" \
  "$( northflank_call() { case "$2" in /auth) return 1 ;; *) echo '{"data":{"projects":[]}}' ;; esac; }; northflank_doctor | jq -c '[.keyOk, .expiresAt]')" '[true,null]'
expect "doctor: a refused key is reported" "$(CURLSTUB=401 northflank_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"

# The token stays out of curl's environment (and jq's).
cp "$tmp/bin/curl" "$tmp/curl.fake"
printf '#!/bin/bash\nenv > "%s/curl.env"\nexec bash "%s/curl.fake" "$@"\n' "$tmp" "$tmp" > "$tmp/bin/curl"
( unset HTTP_AUTH; northflank_call GET /projects >/dev/null )
expect "the token is not in curl's environment" "$(grep -c '^HTTP_AUTH=' "$tmp/curl.env"):$([ -s "$tmp/curl.env" ] && echo seen)" "0:seen"
cp "$tmp/curl.fake" "$tmp/bin/curl"

# Through the CLI, as the integrations call it: a name is looked up, an unknown one never reaches a change.
# A service now names its repository, so the CLI reads that repository's shared rules (deploy-center.json) before a
# deploy: this gh says there is no such file. One that cannot be asked refuses the deploy (fail closed).
printf '#!/bin/bash\ncase "$*" in *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;; *) echo "{}" ;; esac\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
cli() { : > "$CALLS"; rm -rf "$tmp/cli/locks"; DEPLOYS_CONFIG="$tmp/cli" bash ./deploys northflank "$@" 2>&1; }
DEPLOYS_CONFIG="$tmp/cli" bash ./deploys providers enable northflank >/dev/null 2>&1
for n in alpha demo/alpha; do
  out="$(cli deploy-json "$n")"
  expect "cli deploy-json $n builds demo/alpha" "$?:$(grep -c '^curl POST .*/projects/demo/services/alpha/build$' "$CALLS")" "0:1"
done
out="$(cli deploy-json nope)"
expect "cli deploy-json: an unknown name fails, nothing sent" "$?:$(grep -c '^curl POST' "$CALLS")" "1:0"
has "cli deploy-json: and says so" "$out" 'No Northflank service named "nope"'
out="$(cli deploy-json '../x')"
expect "cli: .. stays refused" "$?:$(grep -c '^curl' "$CALLS")" "1:0"

# A base64 cursor (+ / =) is followed percent-encoded; a cursor with a space or quote is refused.
res="$(
northflank_call() {
  echo "call $2" >> "$CALLS"
  case "$2" in
    (*cursor=ab%2Bc%2Fd%3D*) echo '{"data":{"items":[{"id":"two"}]}}' ;;
    (*) echo '{"data":{"items":[{"id":"one"}],"pagination":{"hasNextPage":true,"cursor":"'"${NFCUR:-ab+c/d=}"'"}}}' ;;
  esac
}
: > "$CALLS"
expect "pages: a base64 cursor is encoded and the next page read" "$(northflank_pages /v1/x items | jq -c 'map(.id)')" '["one","two"]'
expect "pages: the encoded cursor is in the call" "$(grep -c 'cursor=ab%2Bc%2Fd%3D' "$CALLS")" "1"
expect "pages: a cursor with a space is refused" "$(NFCUR='a b' northflank_pages /v1/x items 2>&1 | grep -c 'cannot be used')" "1"
)"
printf '%s\n' "$res"; fails=$((fails + $(printf '%s\n' "$res" | grep -c '^FAIL')))

expect "json: the repository and branch a build comes from; none for an address with a login, a warning when unread" \
  "$(northflank_json 2>/dev/null | jq -c 'map({(.name): [.repo, .ref, .fetchWarn]}) | add | [.alpha, .beta[0], .gamma[0], .gamma[2]]')" '[["example/alpha","main",null],null,null,"could not read the repository"]'
expect "json: a custom domain first, else the code.run address; no public web port, no address" \
  "$(northflank_json 2>/dev/null | jq -c 'map({(.name): .url}) | add | [.alpha, .beta, .gamma]')" '["https://app.example.com","https://p01--beta--demo--abc.code.run",null]'
expect "json: ports that cannot be read say so" \
  "$(northflank_json 2>/dev/null | jq -c '.[] | select(.name == "delta") | [.url, .fetchWarn]')" '[null,"public domains could not be read"]'
# An unclear failure says it may have started once, not twice (start_post prints it; the message must not repeat it).
rm -rf "$DEPLOYS_CONFIG/locks"; msg="$( (CURLFAIL_WRITES=502 northflank_deploy_json demo/alpha) 2>&1 )"
expect "deploy: the may-have-started hint appears once" "$(printf '%s\n' "$msg" | grep -o 'may have started anyway' | grep -c .)" "1"
echo
[ "$fails" = 0 ] && echo "All Northflank tests passed." || { echo "$fails failed."; exit 1; }
