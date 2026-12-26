#!/bin/bash
# shellcheck disable=SC1090  # later ". \"$deploys_src\"" on purpose, see below
# Tests for the rules in `deploys` that decide what has changes and what waits.
# No network: `gh` is a stand-in that answers from the cases below. Run: tests/script-tests.sh
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
cd "$(dirname "$0")/.." || exit 1
# Stubs read stdin (the security stand-in does): never wait on a terminal or a pipe.
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1
unset DEPLOYS_AUTOFIX_PER_PROJECT DEPLOYS_AUTOFIX_PER_DAY   # a cap set in the caller's environment must not leak into the tests
# A stand-in for gh: commits, a comparison, open PRs, the rate limit.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
args="$*"
case "$args" in
  *rate_limit*) echo '{"limit":5000,"remaining":4000,"reset":0}' | jq "${@: -1}" 2>/dev/null || echo '{"limit":5000,"remaining":4000,"reset":0}' ;;
  *"repos/me/app/commits/main"*) echo '{"sha":"bbbb","commit":{"message":"feat: two (#12)","committer":{"date":"2026-01-02T00:00:00Z"}}}' ;;
  *"repos/me/app/compare/aaaa...main"*) echo '{"ahead_by":3,"status":"ahead","html_url":"https://x","commits":[
      {"sha":"c1","commit":{"message":"fix: one (#11)","committer":{"date":"2026-01-01T00:00:00Z"}},"author":{"type":"User","login":"ann"}},
      {"sha":"c2","commit":{"message":"Merge pull request #12 from me/b","committer":{"date":"2026-01-01T01:00:00Z"}},"author":{"type":"Bot","login":"dependabot[bot]"}},
      {"sha":"c3","commit":{"message":"docs: rebase merged","committer":{"date":"2026-01-02T00:00:00Z"}},"author":{"type":"User","login":"ben"}}]}' ;;
  *"repos/me/app/compare/mono...main"*) echo '{"ahead_by":1,"status":"ahead","commits":[{"sha":"m1","commit":{"message":"web: header (#30)","committer":{"date":"2026-01-01T00:00:00Z"}}}],"files":[{"filename":"apps/web/header.tsx"},{"filename":"apps/web/new.tsx","previous_filename":"apps/web/old.tsx"}]}' ;;
  *"repos/me/app/compare/shared...main"*) echo '{"ahead_by":1,"status":"ahead","commits":[{"sha":"s1","commit":{"message":"ui: button (#31)","committer":{"date":"2026-01-01T00:00:00Z"}}}],"files":[{"filename":"packages/ui/button.tsx"}]}' ;;
  *"commits/c3/pulls"*) echo 13 ;;
  # GitHub lists 250 commits of a comparison at most: here 1 of 300.
  *"compare/many...main"*) echo '{"ahead_by":300,"status":"ahead","commits":[{"sha":"c1","commit":{"message":"feat: one (#1)","committer":{"date":"2026-01-02T00:00:00Z"}},"author":{"type":"User"}}]}' ;;
  # A branch commit of the 2nd, merged on the 8th; a1 reached main on the 5th. Waiting since the 5th.
  *"compare/live...main"*) echo '{"ahead_by":3,"status":"ahead","base_commit":{"commit":{"committer":{"date":"2026-01-01T00:00:00Z"}}},"commits":[{"sha":"b1","parents":[{"sha":"live"}],"commit":{"message":"on a branch","committer":{"date":"2026-01-02T00:00:00Z"}}},{"sha":"a1","parents":[{"sha":"live"}],"commit":{"message":"on main","committer":{"date":"2026-01-05T00:00:00Z"}}},{"sha":"m1","parents":[{"sha":"a1"},{"sha":"b1"}],"commit":{"message":"Merge pull request #7 from me/b","committer":{"date":"2026-01-08T00:00:00Z"}}}]}' ;;
  *"compare/dead...main"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"compare/rate...main"*) echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1 ;;
  *"pulls?state=open"*) echo '[{"draft":true,"user":{"type":"User"}},{"draft":false,"user":{"type":"Bot"}},{"draft":false,"user":{"type":"Bot"}},{"draft":false,"user":{"type":"User"}}]' ;;
  # No shared deploy-center.json: a 404 for the file, and a listing that proves the repo can be read.
  *"repos/me/"*"/contents/"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"repos/me/"*"/contents"*) echo '[]' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
# shellcheck source=../deploys
. ./deploys
# Later sourcings go through a variable: shellcheck inlines every literal ". ./deploys" when
# both files are checked together, and a dozen copies made that one call take over 20 minutes in CI.
deploys_src=./deploys
# The script turns on set -e; these tests look at failures, so they must not end on one.
set +e

# --- robustness: Render calls, names, remembered repos, doctor, set-key ---
# curl and security stand in for Render and the keychain. CURLSTUB picks the answer; every
# call is logged, so "asked three times" and "saved nothing" can be checked.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
cat >/dev/null
m=GET; prev=""; for a in "$@"; do [ "$prev" = -X ] && m="$a"; prev="$a"; done
echo "curl $m ${*: -1}" >> "$CALLS"
case "${CURLSTUB:-ok}" in
  503) printf '%s\n503' '{"message":"unavailable"}' ;;
  down) echo "curl: (28) Operation timed out" >&2; exit 28 ;;
  401) printf '%s\n401' '{"message":"unauthorized"}' ;;
  *) printf '%s\n200' '[]' ;;
esac
CURL
printf '#!/bin/bash\necho "security $*" >> "$CALLS"; cat >/dev/null; exit 0\n' > "$tmp/bin/security"
# The Vercel token is not looked up in the (stand-in) keychain here: those calls would be counted.
# tests/cli-misc-tests.sh covers that lookup.
export DEPLOYS_VERCEL_NO_KEYCHAIN=1
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export CALLS="$tmp/calls.log"
calls() { grep -c "$1" "$CALLS" 2>/dev/null || true; }

: > "$CALLS"
out="$(RENDER_API_KEY=k CURLSTUB=503 render_call GET /services 2>&1)"; rc=$?
expect "Render 503 on a read is asked three times" "$(calls 'curl GET')" "3"
expect "Render 503 ends in a clear error" "$rc:$(echo "$out" | grep -c 'HTTP 503 (Render had a problem')" "1:1"
: > "$CALLS"
(RENDER_API_KEY=k CURLSTUB=503 render_call POST /services/srv-1/deploys '{}' >/dev/null 2>&1)
expect "Render 503 on a POST is not repeated (it may have started a build)" "$(calls 'curl POST')" "1"
: > "$CALLS"
out="$(RENDER_API_KEY=k CURLSTUB=down render_call GET /services 2>&1)"; rc=$?
expect "no network: an error naming it, not a silent stop" "$rc:$(echo "$out" | grep -c 'HTTP 000 (no answer')" "1:1"
out="$(RENDER_API_KEY=k CURLSTUB=401 render_call GET /services 2>&1)"
expect "401 with the key from the environment points there" "$(echo "$out" | grep -c 'check RENDER_API_KEY')" "1"

out="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" RENDER_API_KEY=k CURLSTUB=401 /bin/bash ./deploys render autodeploy-off --all 2>&1)"; rc=$?
expect "autodeploy-off --all: a list that cannot be read is an error, not \"Done\"" "$rc:$(echo "$out" | grep -c Done)" "1:0"

render_services() { echo '[{"id":"srv-a","name":"api"},{"id":"srv-b","name":"api"},{"id":"srv-c","name":"web"}]'; }
out="$(render_id_of api 2>&1)"; rc=$?
expect "two services with one name: an error, not two ids" "$rc:$(echo "$out" | grep -c 'Several Render services')" "1:1"
expect "one service with the name: its id" "$(render_id_of web)" "srv-c"
unset -f render_services

mkdir -p "$DEPLOYS_CONFIG"; echo '{"web":{"org":"me","repo":"app","ref":"main","offAt":100}}' > "$REPOS"
remember_repo '{"web":{"org":"me","repo":"app2","ref":"main","offAt":999},"new":{"org":"me","repo":"n","ref":"main","offAt":5},"none":{"repo":null}}'
expect "remember_repo keeps the first offAt, adds new ones, skips empty" \
  "$(jq -c '{w:.web.offAt, r:.web.repo, n:.new.offAt, none:has("none")}' "$REPOS")" '{"w":100,"r":"app2","n":5,"none":false}'

d="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" RENDER_API_KEY=k /bin/bash ./deploys doctor)"
expect "doctor: key from the environment counts, versions shown" \
  "$(echo "$d" | jq -c '{renderKey, renderKeySource, jq:(.jqVersion | length > 0), bash:.bashVersion}')" \
  "{\"renderKey\":true,\"renderKeySource\":\"environment\",\"jq\":true,\"bash\":\"${BASH_VERSION%%(*}\"}"

: > "$CALLS"
echo rnd_wrong | env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" CURLSTUB=401 /bin/bash ./deploys render set-key >/dev/null 2>&1; rc=$?
expect "set-key: a key Render refuses is not saved" "$rc:$(calls security)" "1:0"
echo rnd_good | env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" /bin/bash ./deploys render set-key >/dev/null 2>&1; rc=$?
expect "set-key: a working key is saved" "$rc:$(calls 'security -i')" "0:1"

# --- the rule for "changed" ---
rule() { echo "$1" | jq -c "$CHANGED_RULE | .[0] | {changed, building}"; }
expect "new commit on GitHub is a change" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b"}]')" '{"changed":true,"building":false}'
expect "same commit is not" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"a"}]')" '{"changed":false,"building":false}'
expect "the app handles every state of its providers" "$(bash tests/providers/app-states.sh >/dev/null && echo yes || echo no)" "yes"
# The rule reads only the shared phase; how each platform's states map to it is checked in
# tests/providers/contract.sh (from fixtures).
expect "building is not ticked" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","lastState":"READY","latestState":"BUILDING","phase":"building"}]')" '{"changed":false,"building":true}'
expect "queued is not ticked" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","lastState":"created","phase":"queued"}]')" '{"changed":false,"building":true}'
expect "a raw state alone does not count as building" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","lastState":"build_in_progress"}]')" '{"changed":true,"building":false}'
expect "a failed newest attempt still counts the change" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","lastState":"build_failed","phase":"failed"}]')" '{"changed":true,"building":false}'
expect "paused is not" \
  "$(rule '[{"deployable":true,"paused":true,"lastSha":"a","headSha":"b"}]')" '{"changed":false,"building":false}'
expect "not deployable is not" \
  "$(rule '[{"deployable":false,"lastSha":"a","headSha":"b"}]')" '{"changed":false,"building":false}'
expect "no head known is not" \
  "$(rule '[{"deployable":true,"lastSha":"a"}]')" '{"changed":false,"building":false}'
expect "without commits, a newer head time is" \
  "$(rule '[{"deployable":true,"lastAt":100,"headAt":200}]')" '{"changed":true,"building":false}'
expect "a live deploy that could not be read is not a change" \
  "$(rule '[{"deployable":true,"headSha":"b","headAt":200,"fetchError":"HTTP 429"}]')" '{"changed":false,"building":false}'
expect "a branch behind what is live is not a change" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","compareStatus":"behind"}]')" '{"changed":false,"building":false}'
expect "a diverged branch is a change" \
  "$(rule '[{"deployable":true,"lastSha":"a","headSha":"b","compareStatus":"diverged"}]')" '{"changed":true,"building":false}'
expect "unknown: no head, or a fetch error" \
  "$(echo '[{"name":"a","deployable":true,"headSha":"b"},{"name":"b","deployable":true},{"name":"c","deployable":true,"headSha":"b","fetchError":"x"},{"name":"d","deployable":false}]' | jq -c "$UNKNOWN_RULE | map(.name)")" '["b","c"]'

# --- only a 404 means the branch was rewritten ---
pd="$tmp/pend"; mkdir -p "$pd"
pending_of me/app dead main "$pd"
expect "compare 404 is a rewritten branch" "$(cat "$pd"/me_app_dead_main.json 2>/dev/null | jq -c .value)" '{"rewritten":true}'
pending_of me/app rate main "$pd"
expect "compare rate limit is not" "$(find "$pd" -name '*rate*' | wc -l | tr -d ' ')" "0"
pending_of me/app aaaa main "$pd"
expect "compare status is kept" "$(jq -r .value.status "$pd"/me_app_aaaa_main.json)" "ahead"
pending_of me/app live main "$pd"
expect "waiting since: when the oldest change reached the branch, not a branch commit's own date" \
  "$(jq -r '.value.oldestAt | todate' "$pd"/me_app_live_main.json)" "2026-01-05T00:00:00Z"
pending_of me/app many main "$pd"
expect "compare past 250 commits: the count is the whole one, the PRs a floor" \
  "$(jq -c '.value | [.commits, .prs, .partial]' "$pd"/me_app_many_main.json)" '[300,1,true]'

# --- what waits: commits, PRs (squash, merge, rebase), open PRs ---
out="$(with_heads '[{"name":"app","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' | jq -c '.[0] | {changed, pendingCommits, pendingPRs, openPRs, openDrafts, openBots, pendingPartial}')"
expect "with_heads counts commits and PRs, open PRs split" \
  "$out" '{"changed":true,"pendingCommits":3,"pendingPRs":3,"openPRs":4,"openDrafts":1,"openBots":2,"pendingPartial":false}'

expect "who is waiting: newest first, no bot" \
  "$(with_heads '[{"name":"app","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' | jq -c '.[0].pendingAuthors')" '["ben","ann"]'

# --- monorepos: a project with a root folder waits only for commits under it, or for shared code ---
mono() { with_heads "[{\"name\":\"web\",\"repo\":\"me/app\",\"ref\":\"main\",\"deployable\":true,\"lastSha\":\"$1\",\"rootDir\":\"apps/web/\"},{\"name\":\"api\",\"repo\":\"me/app\",\"ref\":\"main\",\"deployable\":true,\"lastSha\":\"$1\",\"rootDir\":\"./apps/api\"}]" | jq -c 'map({(.name): [.changed, (if has("rootUntouched") then .rootUntouched else null end)]}) | add'; }
expect "monorepo: only the project whose folder the commits touch waits" "$(mono mono)" '{"web":[true,false],"api":[false,true]}'
expect "monorepo: shared code (under no project's folder) counts for both" "$(mono shared)" '{"web":[true,false],"api":[true,false]}'
expect "monorepo: without a root folder nothing changes" "$(with_heads '[{"name":"app","repo":"me/app","ref":"main","deployable":true,"lastSha":"mono"}]' | jq -c '.[0] | [.changed, has("rootUntouched")]')" '[true,false]'
pending_of me/app mono main "$pd"
expect "monorepo: the paths of the compare are kept, a rename at both" "$(jq -c '.value | [.paths, .pathsAll]' "$pd"/me_app_mono_main.json)" '[["apps/web/header.tsx","apps/web/new.tsx","apps/web/old.tsx"],true]'
expect "monorepo: rootnorm" "$(jq -nc "$ROOT_DEF"'["apps/web/", "./x", "/", ".", null, ""] | map(rootnorm)')" '["apps/web","x",null,null,null,null]'
# Across hosts, with whole commands: shop-web and shop-docs on Vercel, shop-api on Render, one repo (Render spells it
# differently). SHOP is the live commit: "web" waits for apps/web only, "shared" for packages/ui.
shop="$tmp/shop"; mkdir -p "$shop/bin" "$shop/config"
echo '{"shop-web":{"org":"example","repo":"shop","ref":"main"},"shop-docs":{"org":"example","repo":"shop","ref":"main"}}' > "$shop/config/vercel-repos.json"
cat > "$shop/bin/vercel" <<'VC'
#!/bin/bash
echo "vercel $*" >> "$E2E/calls.log"
[ "${VSTUB:-}" = down ] && { echo "Error: You are not logged in" >&2; exit 1; }
one() { printf '{"name":"%s","rootDirectory":%s,"link":null,"targets":{"production":{"id":"dpl_1","alias":[],"createdAt":1000,"readyState":"READY","meta":{"githubCommitSha":"%s"}}}}' "$1" "$2" "$SHOP"; }
case "$*" in
  "api /v10/projects"*) w='"apps/web"'; [ -z "${WEBROOT:-}" ] || w="$WEBROOT"
    printf '{"projects":[%s,%s],"pagination":{}}\n' "$(one shop-web "$w")" "$(one shop-docs '"apps/docs"')" ;;
  "api /v6/deployments"*) echo '{"deployments":[]}' ;;
  *) exit 1 ;;
esac
VC
cat > "$shop/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$E2E/calls.log"
r="$(printf '%s' "$*" | tr 'ES' 'es')"
cmp() { printf '{"ahead_by":1,"status":"ahead","commits":[{"sha":"m1","commit":{"message":"Add the order page (#3)","committer":{"date":"2026-01-01T00:00:00Z"}}}],"files":[{"filename":"%s"}]}\n' "$1"; }
case "$r" in
  *rate_limit*) echo '{"limit":5000,"remaining":4000,"reset":0}' ;;
  *"repos/example/shop/commits/main"*) echo '{"sha":"head","commit":{"message":"Add the order page (#3)","committer":{"date":"2026-01-02T00:00:00Z"}}}' ;;
  *"compare/web...main"*) cmp apps/web/page.tsx ;;
  *"compare/shared...main"*) cmp packages/ui/button.tsx ;;
  *"pulls?state=open"*) echo '[]' ;;
  *"/contents/"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"/contents"*) echo '[]' ;;
  *) exit 1 ;;
esac
GH
cat > "$shop/bin/curl" <<'CURL'
#!/bin/bash
cat >/dev/null; m=GET; prev=""; for a in "$@"; do [ "$prev" = -X ] && m="$a"; prev="$a"; done
echo "curl $m ${*: -1}" >> "$E2E/calls.log"
case "$m ${*: -1}" in
  "GET https://api.render.com/v1/services?limit=100"*) printf '%s\n200' '[{"cursor":"c1","service":{"id":"srv-1","name":"shop-api","type":"web_service","suspended":"not_suspended","repo":"https://github.com/Example/Shop","branch":"main","autoDeployTrigger":"off","rootDir":"apps/api"}}]' ;;
  "GET https://api.render.com/v1/services/srv-1/deploys?limit=10") printf '%s\n200' '[{"deploy":{"id":"dep-1","status":"live","commit":{"id":"'"$SHOP"'","message":"old"},"createdAt":"2026-01-01T00:00:00Z","finishedAt":"2026-01-01T00:01:00Z"}}]' ;;
  *) printf '%s\n404' '{}' ;;
esac
CURL
printf '#!/bin/bash\nexit 44\n' > "$shop/bin/security"
chmod +x "$shop/bin"/*
shop() { env -u DEPLOYS_LIB PATH="$shop/bin:/usr/bin:/bin" E2E="$shop" SHOP="${SHOP:-web}" DEPLOYS_CONFIG="$shop/config" DEPLOYS_VERCEL_TEAM=team_test RENDER_API_KEY=rnd_test HOME="$shop" NO_COLOR=1 /bin/bash ./deploys "$@" 2>/dev/null; }
shop_names() { shop "$@" | jq -c 'map(select(.changed) | .name) | sort'; }
shop_forget() { rm -f "$shop/config/names.json"; }
expect "roots across hosts: changed leaves out Render's project too, on the first read" "$(shop_names changed --json)" '["shop-web"]'
expect "roots across hosts: the paths kept for the second look are not in the output" "$(SHOP=shared shop status --json | jq -c 'map(has("rootPaths")) | any')" 'false'
expect "roots across hosts: shared code still counts for all three" "$(SHOP=shared shop_names changed --json)" '["shop-api","shop-docs","shop-web"]'
expect "roots across hosts: one host alone uses the remembered folders" "$(shop_names render json)" '[]'
expect "roots across hosts: changed --platform too" "$(shop_names changed --platform render --json)" '[]'
: > "$shop/calls.log"; shop render json --one shop-api >/dev/null
expect "roots across hosts: the other host is not asked for them" "$(grep -c '^vercel' "$shop/calls.log")" "0"
expect "roots: --one knows the folders of the other projects" "$(shop vercel json --one shop-docs | jq -c 'map([.name, .changed, .rootUntouched])')" '[["shop-docs",false,true]]'
expect "roots: explain says the same as changed" "$(for n in shop-web shop-docs shop-api; do shop explain "$n" | cut -d: -f1; done | paste -sd, -)" "yes,no,no"
shop_forget
expect "roots: --one needs nothing remembered for its own host" "$(shop_names vercel json --one shop-docs)" '[]'
shop_forget
expect "roots: another host never read: its folders are unknown, nobody is left out" "$(shop_names render json)" '["shop-api"]'
expect "roots: a host that cannot be read and was never read leaves nobody out" "$(VSTUB=down shop_names changed --json)" '["shop-api"]'
shop vercel json >/dev/null
expect "roots: a host that cannot be read now counts with what is remembered" "$(VSTUB=down shop_names changed --json)" '[]'
jq 'map(if .rootAt then .rootAt -= 90000 else . end)' "$shop/config/names.json" > "$shop/n" && mv "$shop/n" "$shop/config/names.json"
expect "roots: remembered folders older than a day do not count" "$(shop_names render json)" '["shop-api"]'
shop vercel json >/dev/null
expect "roots: a folder that is no project's any more is shared code, whatever is remembered" "$(WEBROOT=null shop_names changed --json)" '["shop-api","shop-docs","shop-web"]'
shop vercel json >/dev/null; echo '{"enabled":["render"]}' > "$shop/config/providers.json"
expect "roots: a host that is off does not count" "$(shop_names render json)" '["shop-api"]'
rm -f "$shop/config/providers.json"; echo 'BROKEN "rootDir"[' > "$shop/config/names.json"
expect "roots: a broken names.json leaves nobody out" "$( (CONFIG_DIR="$shop/config"; roots_cached) )" '[]'
expect "roots: no build was started" "$(grep -c 'POST' "$shop/calls.log")" "0"

# --- commands for a person: usage lines, help, version, ignore, costs, completion ---
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
cli() { env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys "$@" $(yes_for "$@") 2>&1; }
expect "a missing name is a usage line" "$(cli logs; echo "rc=$?")" $'Error: Usage: deploys logs <project> [lines] [--id <deploy>] [--follow] [--errors]\nrc=2'
expect "--help lists history and exits 0" "$(cli --help | grep -c 'deploys history'; cli --help >/dev/null; echo $?)" $'1\n0'
expect "--version is the VERSION file" "$(cli --version)" "$(cat VERSION)"
expect "costs refuses a word" "$(cli costs abc | grep -c 'days a number')" "1"
mkdir -p "$DEPLOYS_CONFIG"; printf 'api\nweb\n' > "$DEPLOYS_CONFIG/names"
expect "ignore refuses a name never seen" "$(cli ignore wbe | grep -c 'was seen yet')" "1"
cli ignore web >/dev/null
expect "ignore --list shows it" "$(cli ignore --list)" "web"
cli ignore web --undo >/dev/null
expect "ignore --undo removes it" "$(cli ignore --list)" ""
expect "zsh completion loads compinit when needed" "$(cli completion zsh | grep -c 'autoload -Uz compinit')" "1"
expect "unknown deploy option is refused" "$(cli vercel deploy web --prod | grep -c 'Unknown option --prod')" "1"

# --- the Render live commit comes from the last live deploy, not a failed newer one ---
live="$(echo '[{"deploy":{"status":"build_failed","commit":{"id":"new"},"createdAt":"2026-01-02T00:00:00Z"}},
               {"deploy":{"status":"live","commit":{"id":"old"},"createdAt":"2026-01-01T00:00:00Z"}}]' \
  | jq -r '[.[].deploy] as $d | (($d | map(select(.status=="live")) | .[0]) // {}) | .commit.id')"
expect "Render: live commit skips a failed newer deploy" "$live" "old"

# --- whole commands, with stand-ins for vercel, gh, curl (Render) and the keychain ---
# PATH holds only the stand-ins and the system: no real vercel, gh or Render call can happen.
# Every stand-in writes what it was asked to calls.log, so a test can say "nothing was started".
e2e="$tmp/e2e"; mkdir -p "$e2e/bin" "$e2e/config"
echo '{"web":{"org":"me","repo":"app","ref":"main"}}' > "$e2e/config/vercel-repos.json"
cat > "$e2e/bin/vercel" <<'VC'
#!/bin/bash
echo "vercel $*" >> "$E2E/calls.log"
prev=""; for a in "$@"; do [ "$prev" = --input ] && cat "$a" >> "$E2E/bodies.log"; prev="$a"; done
[ "${VSTUB:-}" = down ] && { echo "Error: You are not logged in" >&2; exit 1; }
case "$*" in
  "api /v13/deployments"*POST*) echo '{"id":"dpl_new","url":"web-new.vercel.app","readyState":"QUEUED"}' ;;
  "api /v10/projects"*) echo '{"projects":[{"name":"web","link":null,"targets":{"production":{"id":"dpl_old","alias":'"${ALIAS:-[]}"',"createdAt":1000,"readyState":"READY","creator":{"username":"ada"},"source":"git","meta":{"githubCommitSha":"'"${LIVE:-aaaa}"'"}}}}],"pagination":{}}' ;;
  "api /v9/projects/web"*) echo '{"id":"prj_web","name":"web","targets":{"production":{"id":"dpl_old","alias":["web.example.test"]}}}' ;;
  "api /v6/deployments?projectId=web"*) echo '{"deployments":[{"uid":"dpl_old","meta":{"githubCommitSha":"bbbb"}},{"uid":"dpl_prev","meta":{"githubCommitSha":"aaaa"}}]}' ;;
  "api /v1/projects/prj_web/rollback/dpl_prev"*POST*) echo '{}' ;;
  "api /v13/deployments/dpl_old"*) echo '{"id":"dpl_old","readyState":"READY","target":"production","readySubstate":"PROMOTED"}' ;;
  "api /v6/deployments?app=web"*) [ "${WSTUB:-}" = down ] && exit 1; echo '{"deployments":[{"uid":"dpl_old","state":"READY","created":1767225600000,"target":"production"}]}' ;;
  "api /v6/deployments"*) if [ -n "${TRIG:-}" ]; then echo "$TRIG"; else echo '{"deployments":[]}'; fi ;;
  "api /v1/billing"*) [ -n "${BILL:-}" ] || exit 1; echo "$BILL" ;;
  *) exit 1 ;;
esac
VC
cat > "$e2e/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$E2E/calls.log"
[ "${GSTUB:-}" = down ] && { echo "gh: HTTP 401: Bad credentials" >&2; exit 1; }
case "$*" in
  *rate_limit*) echo '{"limit":5000,"remaining":4000,"reset":0}' ;;
  *"repos/me/app/commits/main"*) hn="$(cat "$E2E/head.n" 2>/dev/null || echo 0)"; echo $((hn + 1)) > "$E2E/head.n"; hs=bbbb
    [ -n "${HEAD2:-}" ] && [ "$hn" -ge 1 ] && hs="$HEAD2"
    printf '{"sha":"%s","commit":{"message":"feat: new","committer":{"date":"2026-01-02T00:00:00Z"}}}\n' "$hs" ;;
  # The PRs a start takes live (lib/x-shipped.sh): the live commit against the commit that is built.
  *"compare/aaaa...bbbb"*) [ -n "${BIG:-}" ] && { cat "$BIG"; exit 0; }; echo '{"ahead_by":2,"commits":[{"sha":"c1","commit":{"message":"Add the login page (#21)"}},{"sha":"bbbb","commit":{"message":"Merge pull request #22 from me/fix\n\nFix the footer"}}]}' ;;
  *"compare/aaaa...main"*) [ -n "${BIG:-}" ] && { cat "$BIG"; exit 0; }
                           echo '{"status":"ahead","ahead_by":1,"behind_by":0,"commits":[{"sha":"bbbb","commit":{"message":"feat: new\n\nCo-Authored-By: Some Agent <agent@example.test>","committer":{"date":"2026-01-02T00:00:00Z"}},"author":{"type":"User"}}]}' ;;
  *"pulls?state=open"*) echo '{"key":"me/app","value":{"all":0,"drafts":0,"bots":0}}' ;;
  # CI of the head commit. CI picks the answer; "slow" runs for two rounds, then passes.
  *"commits/bbbb/status"*)
    case "${CI:-green}" in
      none) echo '{"state":"pending","total_count":0,"statuses":[]}' ;;
      *) echo '{"state":"success","total_count":1,"statuses":[{"context":"lint","state":"success"}]}' ;;
    esac ;;
  *"commits/bbbb/check-runs"*)
    st=completed; co=success
    case "${CI:-green}" in
      red) co=failure ;;
      none) echo '{"total_count":0,"check_runs":[]}'; exit 0 ;;
      pending) st=in_progress; co=null ;;
      slow) n=$(( $(cat "$E2E/ci" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$E2E/ci"; [ "$n" -le 4 ] && { st=queued; co=null; } ;;
    esac
    [ "$co" = null ] || co="\"$co\""
    echo '{"total_count":1,"check_runs":[{"name":"test","status":"'"$st"'","conclusion":'"$co"'}]}' ;;
  # No shared deploy-center.json: a 404 for the file, and a listing that proves the repo can be read.
  *"repos/me/"*"/contents/"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"repos/me/"*"/contents"*) echo '[]' ;;
  *) exit 1 ;;
esac
GH
# curl as render_call and render_last_of use it: the body, a newline, the HTTP status.
cat > "$e2e/bin/curl" <<'CURL'
#!/bin/bash
cat >/dev/null   # the key comes on stdin
m=GET; for a in "$@"; do [ "$prev" = -X ] && m="$a"; prev="$a"; done; url="${*: -1}"
echo "curl $m $url" >> "$E2E/calls.log"
case "$m $url" in
  "GET https://api.render.com/v1/services?limit=100"*)
    # RIMAGE adds a service built from an image (no repo) and one from Bitbucket.
    more=""; [ -n "${RIMAGE:-}" ] && more=',{"cursor":"c2","service":{"id":"srv-2","name":"img","type":"web_service","suspended":"not_suspended","repo":null,"branch":null,"autoDeployTrigger":"off"}},{"cursor":"c3","service":{"id":"srv-3","name":"bb","type":"web_service","suspended":"not_suspended","repo":"https://git.example.test/me/bb","branch":"main","autoDeployTrigger":"off"}}'
    printf '%s\n200' '[{"cursor":"c1","service":{"id":"srv-1","name":"api","type":"web_service","suspended":"not_suspended","repo":"https://github.com/me/app","branch":"main","autoDeployTrigger":"off"}}'"$more"']' ;;
  "GET https://api.render.com/v1/services/srv-"[23]"/deploys?limit=10")
    printf '%s\n200' '[{"deploy":{"id":"dep-x","status":"live","commit":{"id":"cccc","message":"old"},"createdAt":"2026-01-01T00:00:00Z","finishedAt":"2026-01-01T00:01:00Z"}}]' ;;
  "GET https://api.render.com/v1/services/srv-1") printf '%s\n200' '{"id":"srv-1","name":"api","repo":"https://github.com/me/app","branch":"main"}' ;;
  "GET https://api.render.com/v1/services/srv-1/deploys?limit=10")
    [ "${RSTUB:-}" = 429 ] && { printf '%s\n429' '{"message":"rate limit"}'; exit 0; }
    printf '%s\n200' '[{"deploy":{"id":"dep-1","status":"live","commit":{"id":"aaaa","message":"old"},"createdAt":"2026-01-01T00:00:00Z","finishedAt":"2026-01-01T00:01:00Z"}}]' ;;
  "GET https://api.render.com/v1/services/srv-1/deploys?limit=1")
    # Building for the first two questions, then live.
    n=$(( $(cat "$E2E/polls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$E2E/polls"
    if [ "$n" -le 2 ]; then printf '%s\n200' '[{"deploy":{"id":"dep-2","status":"build_in_progress"}}]'
    else printf '%s\n200' '[{"deploy":{"id":"dep-2","status":"live"}}]'; fi ;;
  "POST https://api.render.com/v1/services/srv-1/deploys") printf '%s\n201' '{"id":"dep-2","status":"created"}' ;;
  "GET https://api.render.com/v1/services/srv-1/deploys/dep-2") printf '%s\n200' '{"id":"dep-2","status":"live"}' ;;
  # The site, as verify asks it (-o /dev/null -w '%{http_code}': only the status). SITE picks the answer.
  "GET https://web.example.test"*)
    case "${SITE:-ok}" in
      down) printf 503 ;;
      gone) printf 000; exit 28 ;;
      notfound) printf 404 ;;
      flaky) n=$(( $(cat "$E2E/site" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$E2E/site"; [ "$n" = 1 ] && printf 502 || printf 200 ;;
      pathy) case "${*: -1}" in */bad) printf 503 ;; */moved) printf 301 ;; *) printf 200 ;; esac ;;
      args) printf '%s\n' "$*" >> "$E2E/site-args"; printf 200 ;;   # keeps the options verify passed
      *) printf 200 ;;
    esac ;;
  "POST http://ai.test/v1/messages")   # deploys ai: keep the body it was given
    p=""; for a in "$@"; do [ "$p" = --data ] && cp "${a#@}" "$E2E/ai-body"; p="$a"; done
    printf '%s\n200' '{"content":[{"type":"text","text":"Risk: low."}],"stop_reason":"end_turn","usage":{"input_tokens":5,"output_tokens":3}}' ;;
  *) printf '%s\n404' '{}' ;;
esac
CURL
printf '#!/bin/bash\nexit 44\n' > "$e2e/bin/security"
# sleep returns at once and counts; CANCEL stands in for Ctrl-C during verify's countdown.
printf '#!/bin/bash\necho "sleep $1" >> "$E2E/sleeps.log"\n[ -z "${OPENWIN:-}" ] || { rm -f "$E2E/config/window.json"; echo "[\\"web\\"]" > "$E2E/config/ignored.json"; }\n[ "$1" = 1 ] && [ -n "${CANCEL:-}" ] && kill -INT "$PPID"\nexit 0\n' > "$e2e/bin/sleep"
printf '#!/bin/bash\nexit 0\n' > "$e2e/bin/clear"
chmod +x "$e2e/bin"/*
run() {  # run <stdout file> <stderr file> deploys args... ; prints the exit code
  local o="$1" e="$2"; shift 2
  # A suite started with & (or by a CI step that ignores SIGINT) hands SIGINT-ignored to its children, and a
  # signal ignored on entry cannot be trapped: perl resets it first, so the Ctrl-C test means the same everywhere.
  local reset=(); [ -x /usr/bin/perl ] && reset=(/usr/bin/perl -e '$SIG{INT}="DEFAULT"; exec @ARGV')
  # shellcheck disable=SC2046  # yes_for prints several words or none
  env -u DEPLOYS_LIB PATH="$e2e/bin:/usr/bin:/bin" E2E="$e2e" DEPLOYS_CONFIG="$e2e/config" DEPLOYS_VERCEL_TEAM=team_test \
    HOME="$e2e" NO_COLOR=1 ${reset[@]+"${reset[@]}"} /bin/bash ./deploys "$@" $(yes_for "$@") > "$o" 2> "$e" </dev/null
  echo $?
}
fresh() { : > "$e2e/calls.log"; : > "$e2e/bodies.log"; : > "$e2e/sleeps.log"; rm -rf "$e2e/config/locks" "$e2e/ci" "$e2e/site" "$e2e/head.n"; }
O="$e2e/out"; E="$e2e/err"

fresh; export RENDER_API_KEY=rnd_test
expect "everything readable: both changed" "$(run "$O" "$E" changed --json; jq -c 'map(.name) | sort' "$O")" $'0\n["api","web"]'
expect "changed --platform render --json keeps the filter" "$(run "$O" "$E" changed --platform render --json; jq -c 'map(.name)' "$O")" $'0\n["api"]'
expect "changed --json --platform vercel too" "$(run "$O" "$E" changed --json --platform vercel; jq -c 'map(.name)' "$O")" $'0\n["web"]'
expect "changed --min-age 10y leaves out what has not waited that long" "$(run "$O" "$E" changed --json --min-age 3650d; jq -c 'length' "$O")" $'0\n0'
expect "changed --since keeps only what got a commit in that time" "$(run "$O" "$E" changed --json --since 1m; jq -c 'length' "$O")" $'0\n0'
expect "changed --sort name keeps every project" "$(run "$O" "$E" changed --json --sort name; jq -c 'map(.name)' "$O")" $'0\n["api","web"]'
expect "changed --sort bogus is refused" "$(run "$O" "$E" changed --sort bogus; head -c 30 "$E")" $'2\nError: --sort takes age, commi'

# Everything live: `vercel json` must still answer (with nothing to compare, it used to fail).
fresh; unset RENDER_API_KEY
expect "all current: vercel json answers" "$(LIVE=bbbb run "$O" "$E" vercel json; jq -c 'map(.changed)' "$O")" $'0\n[false]'
expect "vercel json: who started the live deploy, and how" "$(LIVE=bbbb run "$O" "$E" vercel json; jq -c 'map([.lastBy, .lastSource])' "$O")" $'0\n[["ada","git"]]'
expect "vercel json --one keeps the answer for that project" "$(LIVE=bbbb run "$O" "$E" vercel json --one web; jq -c 'map(.name)' "$O")" $'0\n["web"]'
expect "all current: Nothing to deploy" "$(LIVE=bbbb run "$O" "$E" changed; cat "$O")" $'0\nNothing to deploy: every project is on its newest commit.'
export RENDER_API_KEY=rnd_test

# Render answers 429 for the live deploy: the service is unknown, never "changed", never built.
fresh; export RSTUB=429
rc="$(run "$O" "$E" deploy-changed --yes)"
expect "Render 429: deploy-changed --yes exits non-zero" "$rc" "1"
expect "Render 429: no Render build started" "$(grep -c 'POST https://api.render.com/v1/services/srv-1/deploys' "$e2e/calls.log")" "0"
expect "Render 429: the service is named" "$(grep -c 'render api: HTTP 429' "$E")" "1"
expect "Render 429: the known Vercel change still starts" "$(grep -c 'Vercel: web started' "$O")" "1"
unset RSTUB

# Vercel not logged in, no Render key: an error, not "Nothing to deploy".
fresh; unset RENDER_API_KEY; export VSTUB=down
rc="$(run "$O" "$E" changed)"
expect "Vercel down: changed exits non-zero" "$rc" "1"
expect "Vercel down: no \"Nothing to deploy\"" "$(grep -c 'Nothing to deploy' "$O")" "0"
expect "Vercel down: the reason is shown" "$(grep -c 'could not read vercel' "$E")" "1"
rc="$(run "$O" "$E" deploy-changed --yes)"
expect "Vercel down: deploy-changed --yes starts nothing" "$rc:$(grep -c POST "$e2e/calls.log")" "1:0"
unset VSTUB

# The vercel CLI not on PATH (launchd) while projects are remembered: an error, not silence.
fresh; mv "$e2e/bin/vercel" "$e2e/vercel.off"
rc="$(run "$O" "$E" changed)"
expect "vercel CLI missing: changed exits non-zero and says why" "$rc:$(grep -c 'could not read vercel' "$E")" "1:1"
rc="$(RENDER_API_KEY=rnd_test run "$O" "$E" list --platform render --json)"
expect "list --platform: another platform that cannot be read does not fail it" "$rc:$(jq -r '[.[].platform] | unique | join(",")' "$O"):$(grep -c 'could not read vercel' "$E")" "0:render:0"
mv "$e2e/vercel.off" "$e2e/bin/vercel"

# gh not logged in: every head is unknown, so nothing is known to be current.
fresh; export GSTUB=down
rc="$(run "$O" "$E" changed)"
expect "GitHub down: changed exits non-zero, no \"Nothing to deploy\"" "$rc:$(grep -c 'Nothing to deploy' "$O")" "1:0"
expect "GitHub down: the project is named" "$(grep -c 'vercel web: branch head unknown' "$E")" "1"
unset GSTUB

# A service without a git repo (an image) or on a host deploys cannot read (Bitbucket) has no head:
# it is "no repo", never "state unknown", so changed does not fail on every run because of it.
fresh
rc="$(RENDER_API_KEY=rnd_test RIMAGE=1 run "$O" "$E" changed)"
expect "no repo: changed exits 0 and names nothing unknown" "$rc:$(grep -c 'state unknown' "$E")" "0:0"
expect "no repo: the real changes are still found" "$(grep -c 'api' "$O"):$(grep -c 'img\|bb ' "$O")" "1:0"
expect "changed table: open PRs, age and risk columns" "$(grep -c 'PRS  *OPEN  *AGE  *RISK  *NEWEST COMMIT' "$O")" "1"
RENDER_API_KEY=rnd_test RIMAGE=1 run "$O" "$E" render json >/dev/null
expect "no repo: render json says why" "$(jq -c 'map({(.name): .noRepo}) | add' "$O")" \
  '{"api":null,"bb":"the git host of git.example.test/me/bb is not supported","img":"no git repo"}'

# A locked keychain (launchd, SSH: security exits 36) is not "no Render key": an error, not
# "Nothing to deploy" with exit 0. Linux (no security at all) and "no such item" (44) stay silent.
fresh; unset RENDER_API_KEY; printf '#!/bin/bash\nexit 36\n' > "$e2e/bin/security"
rc="$(run "$O" "$E" changed)"
expect "keychain locked: changed exits non-zero, no \"Nothing to deploy\"" "$rc:$(grep -c 'Nothing to deploy' "$O")" "1:0"
expect "keychain locked: the reason is shown" "$(grep -c 'could not read render: Render: the keychain could not be read' "$E")" "1"
rc="$(run "$O" "$E" deploy-changed --yes)"
expect "keychain locked: deploy-changed --yes fails, nothing on Render" "$rc:$(grep -c 'POST https://api.render.com' "$e2e/calls.log")" "1:0"
printf '#!/bin/bash\nexit 44\n' > "$e2e/bin/security"

# status --no-github asks GitHub nothing.
fresh; export RENDER_API_KEY=rnd_test
run "$O" "$E" status --no-github >/dev/null
expect "status --no-github makes no GitHub call" "$(grep -c '^gh ' "$e2e/calls.log")" "0"
expect "status --no-github prints no change count" "$(tail -n 1 "$O")" "0 building."
run "$O" "$E" status --no-github --json >/dev/null
expect "status --json carries the repo" "$(jq -r 'map(.repo) | join(",")' "$O")" "me/app,me/app"
expect "status --json carries the phase" "$(jq -r 'map(has("phase")) | all' "$O"):$(jq length "$O")" "true:2"
expect "status --json carries a boolean failed, true only for phase failed" "$(jq -r 'map((.failed|type) == "boolean" and (.failed == (.phase == "failed"))) | all' "$O")" "true"

# watch: a finished newest deploy is reported as such; a network failure is exit 3, not "failed".
fresh
expect "watch: nothing running" "$(run "$O" "$E" watch web; cat "$O")" $'0\nNothing is building for web. The newest deploy (dpl_old) is READY.'
rm -f "$e2e/polls"
expect "watch: follows a Render build to live" "$(run "$O" "$E" watch api; tail -n 1 "$O" | cut -c11-)" $'0\nlive  (12s)'
# The names the last list read saw give platform and id: the service list is not read at all,
# and never once per poll (before the provider files: once for the platform, once for the id).
expect "watch: Render service list not read per poll" "$(grep -c 'services?limit=100' "$e2e/calls.log")" "0"

# history: empty fields show as "-", so the columns stay in place.
fresh
expect "history: one row, empty fields as -" "$(run "$O" "$E" history web; sed -n 2p "$O" | tr -s ' ')" $'0\n2026-01-01 00:00 production READY - - - -'
# render json writes the Render names, so `ignore` knows them.
run "$O" "$E" render json >/dev/null
expect "render json: names remembered, ignore accepts a Render service" "$(run "$O" "$E" ignore api; run "$O" "$E" ignore --list; cat "$O")" $'0\n0\napi'
run "$O" "$E" ignore api --undo >/dev/null
fresh; export WSTUB=down
expect "watch: platform unreachable is exit 3" "$(run "$O" "$E" watch web)" "3"
unset WSTUB

# details: a comparison of several megabytes does not hit the argument limit.
fresh
python3 -c 'import json; print(json.dumps({"status":"ahead","ahead_by":1,"html_url":"x","commits":[],"files":[{"filename":"f%d"%i,"additions":1,"deletions":0,"patch":"x"*40000} for i in range(100)]}))' > "$e2e/big.json"
expect "details: a 4 MB comparison works" "$(BIG="$e2e/big.json" run "$O" "$E" details me/app aaaa main; jq -r .files "$O")" $'0\n100'
# details: Co-Authored-By trailers are kept, the message stays its first line.
fresh
expect "details: co-authors from the trailers" "$(run "$O" "$E" details me/app aaaa main; jq -c '.commits[0] | [.msg, .coAuthors]' "$O")" $'0\n["feat: new",[{"name":"Some Agent","email":"agent@example.test"}]]'
unset RENDER_API_KEY

# --- safe deploys: green CI, deploy window, verify with rollback, risk (docs/SAFE-DEPLOY.md) ---
export DEPLOYS_JOURNAL="$e2e/journal.jsonl" RENDER_API_KEY=rnd_test
started() { grep -c 'POST' "$e2e/calls.log"; }

fresh
expect "when-green: green CI starts both, at the checked commit" \
  "$(run "$O" "$E" deploy-changed --yes --when-green; started; grep -c '"sha": *"bbbb"' "$e2e/bodies.log"; tail -n 1 "$O")" $'0\n2\n1\n2 started, 0 failed to start, 0 skipped.'
expect "when-green: Render gets the commit too" "$(grep -c 'POST https://api.render.com/v1/services/srv-1/deploys' "$e2e/calls.log")" "1"
fresh
expect "when-green: red CI starts nothing and says why" \
  "$(CI=red run "$O" "$E" deploy-changed --yes --when-green; started; grep -c 'skipped: CI is red on bbbb (failed: test)' "$O")" $'0\n0\n2'
fresh
expect "when-green: pending checks are waited for, then it starts" \
  "$(CI=slow run "$O" "$E" deploy-changed --yes --when-green; started; grep -c 'Waiting for checks' "$E")" $'0\n2\n2'
expect "when-green: the waits grow (backoff)" "$(paste -sd' ' "$e2e/sleeps.log")" "sleep 10 sleep 20"
fresh
expect "when-green: checks still running after --wait are skipped" \
  "$(CI=pending run "$O" "$E" deploy-changed --yes --when-green --wait 1m; started; grep -c 'not done after 1m' "$O")" $'0\n0\n2'
expect "when-green: --wait is kept to (10+20+30 s)" "$(paste -sd' ' "$e2e/sleeps.log")" "sleep 10 sleep 20 sleep 30"
fresh
expect "when-green: a commit without checks goes" "$(CI=none run "$O" "$E" deploy-changed --yes --when-green; started)" $'0\n2'
fresh; : > "$DEPLOYS_JOURNAL"
expect "shipped: deploy-changed writes the PRs it takes live into the journal" \
  "$(CI=none run "$O" "$E" deploy-changed --yes --when-green; jq -sc 'map(select(.prs) | [.name, .repo, .fromSha, .sha, [.prs[].n]]) | sort' "$DEPLOYS_JOURNAL")" \
  $'0\n[["api","me/app","aaaa","bbbb",[22,21]],["web","me/app","aaaa","bbbb",[22,21]]]'
expect "shipped: the branch it was built from is in the journal" "$(jq -sc 'map(select(.prs) | .ref) | unique' "$DEPLOYS_JOURNAL")" '["main"]'
expect "shipped: the journal text names them" "$(grep -c 'Started by deploy-changed from the terminal at bbbb (.*) · 2 PRs (#22, #21)' "$DEPLOYS_JOURNAL")" "2"
expect "shipped: the titles" "$(jq -sc 'map(select(.name == "api") | .prs[].title)' "$DEPLOYS_JOURNAL")" '["Fix the footer","Add the login page"]'
expect "shipped: deploys shipped reads them" "$(run "$O" "$E" shipped api; head -n 1 "$O")" $'0\nPull requests taken live, the last 7 days: 2'
expect "shipped: the repo is remembered for merges" "$(cat "$e2e/config/merges-repos.txt")" "me/app"
fresh; : > "$DEPLOYS_JOURNAL"
expect "shipped: deploy <p> writes them too (the branch head)" \
  "$(run "$O" "$E" deploy web; jq -sc 'map(select(.prs) | [.name, [.prs[].n]])' "$DEPLOYS_JOURNAL")" $'0\n[["web",[22,21]]]'
fresh; : > "$DEPLOYS_JOURNAL"
expect "shipped: DEPLOYS_NO_SHIP=1 leaves the list out" \
  "$(DEPLOYS_NO_SHIP=1 CI=none run "$O" "$E" deploy-changed --yes --when-green; jq -sc 'map(select(.prs)) | length' "$DEPLOYS_JOURNAL")" $'0\n0'
fresh
expect "when-green --json: one record per project" \
  "$(CI=red run "$O" "$E" deploy-changed --yes --when-green --json; jq -c 'map({name, action}) | sort_by(.name)' "$O")" \
  $'0\n[{"name":"api","action":"skipped"},{"name":"web","action":"skipped"}]'
expect "when-green: a wrong --wait is refused" "$(run "$O" "$E" deploy-changed --yes --when-green --wait soon; grep -c 'takes a time' "$E")" $'2\n1'
# A provider that cannot deploy a given commit (caps.sha false) is started without --sha, and says
# so, instead of failing on the flag. Its own folder of providers (DEPLOYS_DIR), switched on.
nd="$tmp/nosha"; mkdir -p "$nd/providers" "$nd/config"; cp providers/vercel.sh providers/render.sh "$nd/providers/"; cp -R lib "$nd/"
cp "$e2e/config/vercel-repos.json" "$nd/config/"; echo '{"enabled":["nosha","vercel"]}' > "$nd/config/providers.json"
cat > "$nd/providers/nosha.sh" <<'SH'
# shellcheck shell=bash
nosha_meta() { printf '%s\n' '{"id":"nosha","label":"NoSha","noun":"site","defaultOn":false,"keyEnv":[],"keychain":null,"caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}'; }
nosha_ready() { return 0; }
nosha_json() { echo '[{"name":"site1","id":"n-1","auto":false,"deployable":true,"paused":false,"repo":"me/app","ref":"main","domain":null,"url":null,"dashboardUrl":null,"lastAt":1,"lastState":"ready","lastSha":"aaaa","lastMsg":null,"fetchError":null,"phase":"ready"}]'; }
nosha_has() { [ "$1" = site1 ] && echo n-1; }
nosha_deploy_json() { echo "nosha deploy $*" >> "$E2E/calls.log"; case " $* " in *" --sha "*) die "NoSha cannot deploy a given commit";; esac; echo '{"id":"n-dep","url":null,"state":"queued","phase":"queued"}'; }
for v in off status latest cancel rollback logs url set_key doctor; do eval "nosha_$v() { die \"NoSha cannot $v\"; }"; done
SH
fresh
out="$(env -u DEPLOYS_LIB PATH="$e2e/bin:/usr/bin:/bin" E2E="$e2e" DEPLOYS_DIR="$nd" DEPLOYS_CONFIG="$nd/config" DEPLOYS_VERCEL_TEAM=team_test \
  HOME="$e2e" NO_COLOR=1 /bin/bash ./deploys deploy-changed --yes --when-green --json 2>"$E" </dev/null)"; rc=$?
expect "when-green, no sha capability: started without --sha" "$rc:$(grep -c '^nosha deploy n-1$' "$e2e/calls.log")" "0:1"
expect "when-green, no sha capability: the record says why" \
  "$(echo "$out" | jq -r '.[] | select(.platform == "nosha") | "\(.action): \(.reason)"' | grep -c '^started: .*NoSha cannot deploy a given commit: the newest commit of the branch is built')" "1"
expect "when-green, with sha capability: Vercel still gets the checked commit" "$(grep -c '"sha": *"bbbb"' "$e2e/bodies.log")" "1"
# A push after the checks, on a host that builds the newest commit: not shipped unchecked.
fresh
out="$(env -u DEPLOYS_LIB PATH="$e2e/bin:/usr/bin:/bin" E2E="$e2e" HEAD2=cccc DEPLOYS_DIR="$nd" DEPLOYS_CONFIG="$nd/config" DEPLOYS_VERCEL_TEAM=team_test \
  HOME="$e2e" NO_COLOR=1 /bin/bash ./deploys deploy-changed --yes --when-green --json 2>"$E" </dev/null)"; rc=$?
expect "when-green, no sha capability: a newer commit than the checked one is not shipped" \
  "$(echo "$out" | jq -r '.[] | select(.platform == "nosha") | "\(.action): \(.reason)"' | grep -c '^skipped: a newer commit (cccc) came in after the checks on bbbb')" "1"
expect "when-green, no sha capability: and nothing was started on it" "$(grep -c '^nosha deploy n-1$' "$e2e/calls.log")" "0"
expect "ci: green, exit 0" "$(run "$O" "$E" ci me/app bbbb --json; jq -c '{state, checks}' "$O")" $'0\n{"state":"green","checks":2}'
expect "ci: red, exit 1" "$(CI=red run "$O" "$E" ci me/app bbbb; cat "$O")" $'1\nred: failed: test'
expect "ci: still pending, exit 2 (with --json 0)" "$(CI=pending run "$O" "$E" ci me/app bbbb; CI=pending run "$O" "$E" ci me/app bbbb --json; jq -r .state "$O")" $'2\n0\npending'
expect "ci --exit-code: red is exit 1 also with --json" "$(CI=red run "$O" "$E" ci me/app bbbb --json --exit-code; jq -r .state "$O")" $'1\nred'
expect "ci --exit-code: pending is exit 2 also with --json" "$(CI=pending run "$O" "$E" ci me/app bbbb --exit-code --json; jq -r .state "$O")" $'2\npending'
expect "ci --exit-code: green stays 0" "$(run "$O" "$E" ci me/app bbbb --json --exit-code; jq -r .state "$O")" $'0\ngreen'
expect "ci: GitHub down is unknown, not green" "$(GSTUB=down run "$O" "$E" ci me/app bbbb --json; jq -r .state "$O")" $'0\nunknown'

# The window: Fridays from 15:00, and a night rule over midnight.
echo '{"deny":[{"days":["fri"],"from":"15:00"},{"from":"22:00","to":"06:00","reason":"night"},{"dates":["2026-12-24"]}]}' > "$e2e/config/window.json"
win() { DEPLOYS_NOW="$1" run "$O" "$E" window --json >/dev/null; jq -c '[.denied, .reason]' "$O"; }
expect "window: Friday 16:00 is closed" "$(win 'fri 16:00 2026-11-13')" '[true,"fri 15:00–24:00"]'
expect "window: Friday 14:59 is open" "$(win 'fri 14:59 2026-11-13')" '[false,null]'
expect "window: Thursday 16:00 is open" "$(win 'thu 16:00 2026-11-12')" '[false,null]'
expect "window: over midnight, 23:00 and 05:00 are closed" "$(win 'tue 23:00 2026-11-10'; win 'wed 05:00 2026-11-11')" $'[true,"night"]\n[true,"night"]'
expect "window: a listed date is closed all day" "$(win 'thu 10:00 2026-12-24')" '[true,"2026-12-24 00:00–24:00"]'
export DEPLOYS_NOW="fri 16:00 2026-11-13"
fresh; : > "$DEPLOYS_JOURNAL"
expect "window: deploy-changed --yes is refused inside it" \
  "$(run "$O" "$E" deploy-changed --yes; started; grep -c 'deploy window says "fri 15:00–24:00"' "$E")" $'1\n0\n1'
expect "window: so is vercel deploy and the app's deploy-json" \
  "$(run "$O" "$E" vercel deploy web; run "$O" "$E" render deploy-json api; started)" $'1\n1\n0'
expect "window: a preview still goes" "$(run "$O" "$E" vercel deploy web --preview; started)" $'0\n1'
fresh
expect "window: deploys deploy <project> is refused inside it too" \
  "$(run "$O" "$E" deploy web; started; grep -c 'deploy window says' "$E")" $'1\n0\n1'
fresh; : > "$DEPLOYS_JOURNAL"
expect "window: deploys deploy <project> --force \"why\" starts and journals once" \
  "$(run "$O" "$E" deploy web --force "hotfix"; started; jq -sc 'map([.platform, .name, .result])' "$DEPLOYS_JOURNAL")" \
  $'0\n1\n[["Vercel","web","forced"]]'
fresh; : > "$DEPLOYS_JOURNAL"
expect "window: --force without a reason is refused" "$(run "$O" "$E" deploy-changed --yes --force; started)" $'2\n0'
expect "window: --force \"why\" starts both and journals each" \
  "$(run "$O" "$E" deploy-changed --yes --force "hotfix for login"; started; jq -sc 'map([.platform, .name, .result]) | sort' "$DEPLOYS_JOURNAL")" \
  $'0\n2\n[["Render","api","forced"],["Vercel","web","forced"]]'
expect "window: the reason is in the journal" "$(grep -c 'Deployed in the window \\"fri 15:00–24:00\\": hotfix for login' "$DEPLOYS_JOURNAL")" "2"
fresh; : > "$DEPLOYS_JOURNAL"
expect "window: render deploy --force journals once, not twice" "$(run "$O" "$E" render deploy api --force "db fix"; wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" $'0\n1'
expect "window: deploy <project> --force=… works too" "$(run "$O" "$E" deploy web --force="urgent" --json; jq -r .platform "$O")" $'0\nvercel'
fresh
expect "window: DEPLOYS_WINDOW_CHECKED from outside skips nothing (CLI-006)" \
  "$(DEPLOYS_WINDOW_CHECKED=1 run "$O" "$E" deploy-changed --yes; started)" $'1\n0'
expect "window: DEPLOYS_NOW counts only with DEPLOYS_TESTING=1 (CLI-006)" \
  "$(DEPLOYS_TESTING=0 DEPLOYS_NOW='fri 14:00 2026-11-13' run "$O" "$E" window --json >/dev/null; jq -r .now "$O" | grep -c '^fri 14:00 2026-11-13$')" "0"
echo '{"deny":' > "$e2e/config/window.json"; fresh
expect "window: a broken window.json stops deploys" "$(run "$O" "$E" deploy-changed --yes; started)" $'1\n0'
echo '{"deny":[{"projects":["web"],"days":["fri"],"from":"15:00","reason":"web is quiet on Fridays"}]}' > "$e2e/config/window.json"
export DEPLOYS_NOW="fri 16:00 2026-11-13"; fresh
expect "window: a rule naming a project closes only that project" \
  "$(run "$O" "$E" deploy web; started; run "$O" "$E" deploy api; started)" $'1\n0\n0\n1'
expect "window: such a rule is not the global window" "$(win 'fri 16:00 2026-11-13')" '[false,null]'
fresh
expect "window: the rule holds for platform:project too" "$(run "$O" "$E" deploy vercel:web; started)" $'1\n0'
fresh
expect "window: deploy-changed skips the project its rule names and starts the rest" \
  "$(run "$O" "$E" deploy-changed --yes; started; grep -c 'web skipped: the deploy window says "web is quiet on Fridays" for it' "$O")" $'0\n1\n1'
fresh; : > "$DEPLOYS_JOURNAL"
expect "window: deploy-changed --force starts it too, forced only for it" \
  "$(run "$O" "$E" deploy-changed --yes --force "hotfix"; started; jq -sc 'map(select(.result == "forced") | .name)' "$DEPLOYS_JOURNAL")" $'0\n2\n["web"]'
fresh
expect "window: preview says the rule blocks it" "$(run "$O" "$E" preview web --json; jq -c '[.verdict, .freeze.reason]' "$O")" $'0\n["blocked","web is quiet on Fridays"]'
rm -f "$e2e/config/window.json"; unset DEPLOYS_NOW
fresh
expect "window: none set, deploys go" "$(run "$O" "$E" deploy web; started)" $'0\n1'

# verify: three questions; a broken site counts down and rolls back, unless told not to.
fresh; : > "$DEPLOYS_JOURNAL"
rolled() { grep -c 'rollback/dpl_prev' "$e2e/calls.log"; }
expect "verify: a healthy site, nothing rolled back" \
  "$(run "$O" "$E" verify web --json; jq -c '{healthy, codes}' "$O"; rolled)" $'0\n{"healthy":true,"codes":[200,200,200]}\n0'
fresh
expect "verify: one good answer of three is healthy (a fresh service may answer 502 first)" "$(SITE=flaky run "$O" "$E" verify web; rolled)" $'0\n0'
fresh
expect "verify: 5xx counts down, then rolls back (exit 1)" \
  "$(SITE=down run "$O" "$E" verify web --path health --rollback-after 3 --json; jq -c '{healthy, rolledBack, url}' "$O"; rolled)" \
  $'1\n{"healthy":false,"rolledBack":true,"url":"https://web.example.test/health"}\n1'
expect "verify: the countdown is shown" "$(grep -o 'Rolling back web in  [0-9] s' "$E" | tr -s ' ' | paste -sd, -)" "Rolling back web in 3 s,Rolling back web in 2 s,Rolling back web in 1 s"
expect "verify: the rollback is in the journal" "$(jq -r 'select(.result == "other") | .detail' "$DEPLOYS_JOURNAL")" "Rolled back: https://web.example.test/health answered 503 503 503"
fresh
expect "verify: no answer (timeout) counts as a failure too" "$(SITE=gone run "$O" "$E" verify web --rollback-after 0; rolled)" $'1\n1'
fresh
expect "verify: --no-rollback only reports (exit 2)" "$(SITE=down run "$O" "$E" verify web --no-rollback; rolled)" $'2\n0'
fresh
expect "verify: Ctrl-C in the countdown stops the rollback" \
  "$(SITE=down CANCEL=1 run "$O" "$E" verify web --json; jq -c '{rolledBack, cancelled}' "$O"; rolled)" $'2\n{"rolledBack":false,"cancelled":true}\n0'
# Round 8: --dry-run and filters for deploy-changed, deploy --dry-run, top-level rollback and cancel.
fresh
expect "deploy-changed --dry-run: lists, starts nothing" "$(run "$O" "$E" deploy-changed --dry-run; started)" $'0\n0'
expect "deploy-changed --dry-run says what --yes would do" "$(grep -c 'Run again with --yes' "$O")" "1"
fresh
expect "deploy-changed --dry-run with --yes is refused" "$(run "$O" "$E" deploy-changed --dry-run --yes; grep -c 'opposites' "$E"; started)" $'2\n1\n0'
fresh
expect "deploy-changed --only: just that project" "$(run "$O" "$E" deploy-changed --dry-run --only web; grep -c '^  vercel  web' "$O"; grep -c '^  render  api' "$O")" $'0\n1\n0'
expect "deploy-changed --exclude: that project is left out" "$(run "$O" "$E" deploy-changed --dry-run --exclude web; grep -c '^  vercel  web' "$O"; grep -c '^  render  api' "$O")" $'0\n0\n1'
expect "deploy-changed --platform render: only Render" "$(run "$O" "$E" deploy-changed --dry-run --platform render; grep -c '^  vercel  ' "$O"; grep -c '^  render  ' "$O")" $'0\n0\n1'
expect "deploy-changed --max 1: one project" "$(run "$O" "$E" deploy-changed --dry-run --max 1; grep -c '^  [a-z]*  ' "$O")" $'0\n1'
expect "deploy-changed --max 0 is refused" "$(run "$O" "$E" deploy-changed --dry-run --max 0 >/dev/null; grep -c 'number of projects' "$E")" "1"
expect "deploy-changed --platform nowhere is refused" "$(run "$O" "$E" deploy-changed --dry-run --platform nowhere >/dev/null; grep -c 'not a platform' "$E")" "1"
fresh
expect "deploy --dry-run: says what would start, starts nothing" "$(run "$O" "$E" deploy web --dry-run; cat "$O"; started)" $'0\nWould deploy Vercel: web. Nothing was started.\n0'
expect "deploy --dry-run --json" "$(run "$O" "$E" deploy web --preview --dry-run --json; jq -c '[.wouldDeploy, .preview, .platform]' "$O")" $'0\n[true,true,"vercel"]'
expect "deploy --dry-run is allowed in observer mode" "$(DEPLOYS_READONLY=1 run "$O" "$E" deploy web -n)" "0"
# An option's value is not a flag: "-n" after --timeout is no dry run, so observer mode must refuse the deploy.
expect "deploy --timeout -n is refused in observer mode, nothing starts" "$(DEPLOYS_READONLY=1 run "$O" "$E" deploy web --timeout -n; started)" $'1\n0'
expect "deploy --timeout -n: a time cannot start with -" "$(run "$O" "$E" deploy web --wait --timeout -n; grep -c 'takes a time like 30m, not' "$E"; started)" $'2\n1\n0'
expect "deploy --sha -n is refused in observer mode" "$(DEPLOYS_READONLY=1 run "$O" "$E" deploy web --sha -n; started)" $'1\n0'
fresh
expect "rollback <project>: the provider rolls it back" "$(LIVE=abcdef1234 run "$O" "$E" rollback web; rolled)" $'0\n1'
expect "rollback: the commit taken off is noted for deploy-changed" "$(jq -c '.["vercel/web"] | length' "$e2e/config/rolled-back.json" 2>&1)" "1"
expect "rollback with no project is a usage line (exit 2: a wrong call)" "$(run "$O" "$E" rollback; grep -c 'Usage: deploys rollback' "$E")" $'2\n1'
expect "rollback is refused in observer mode" "$(DEPLOYS_READONLY=1 run "$O" "$E" rollback web; rolled)" $'1\n1'
fresh
expect "doctor --text: one line per thing" "$(run "$O" "$E" doctor --text; grep -c '^ok   jq$' "$O")" $'0\n1'
fresh
expect "vercel map: a repo with a query is refused before anything is written" "$(run "$O" "$E" vercel map web 'me/app?x=1'; grep -c 'Invalid repo' "$E")" $'1\n1'
expect "vercel map: a branch with .. is refused" "$(run "$O" "$E" vercel map web me/app 'a..b'; grep -c 'Invalid commit or branch' "$E")" $'1\n1'
fresh
cat > "$e2e/bin/openssl" <<'OSSL'
#!/bin/bash
case "$1" in s_client) cat > /dev/null ;; x509) cat > /dev/null; echo "notAfter=Jan  1 00:00:00 ${CERT_YEAR:-2020} GMT" ;; esac
OSSL
chmod +x "$e2e/bin/openssl"
expect "certs --json: a list (the fake projects have no address: empty)" "$(run "$O" "$E" certs --json; jq -r type "$O")" $'0\narray'
expect "--json contract: idle, creds, certs and journal verify print one JSON value each" "$(for c in "idle --json" "creds --json" "certs --json" "journal verify --json"; do run "$O" "$E" $c >/dev/null; jq -e . "$O" >/dev/null 2>&1 && printf 'ok '; done)" "ok ok ok ok "
expect "certs: a certificate past its date is marked and the exit code is 1" "$(ALIAS='["web.example.test"]' run "$O" "$E" certs --json; jq -c '[.[] | select(.name == "web") | [.expiring, .daysLeft < 0]]' "$O")" $'1\n[[true,true]]'
expect "certs: one far in the future is fine" "$(ALIAS='["web.example.test"]' CERT_YEAR=2099 run "$O" "$E" certs --json; jq -c '[.[] | select(.name == "web") | .expiring]' "$O")" $'0\n[false]'
expect "certs: a bad --days is refused" "$(run "$O" "$E" certs --days x)" "2"
expect "list --state/--sort/--limit: a filter nothing matches is empty, limit cuts, a wrong value is refused" \
  "$(run "$O" "$E" list --json --state failed --limit 0; jq -r 'all(.[]; .phase == "failed")' "$O"; run "$O" "$E" list --json --sort name --limit 1; jq length "$O"; run "$O" "$E" list --state nope)" $'0\ntrue\n0\n1\n2'
expect "list --platform render: only Render" "$(run "$O" "$E" list --platform render; grep -c '^vercel ' "$O"; grep -c '^render ' "$O")" $'0\n0\n1'
expect "list --auto and --manual together are the whole list" \
  "$(run "$O" "$E" list --json; tot="$(jq length "$O")"; run "$O" "$E" list --json --auto >/dev/null; au="$(jq length "$O")"; run "$O" "$E" list --json --manual >/dev/null; ma="$(jq length "$O")"; [ "$tot" = "$((au + ma))" ] && echo same)" $'0\nsame'
fresh
expect "list --format tsv: no header, one line per project" "$(run "$O" "$E" list --json >/dev/null; n="$(jq length "$O")"; run "$O" "$E" list --format tsv >/dev/null; echo "$n:$(wc -l < "$O" | tr -d ' '):$(grep -c PLATFORM "$O")")" "2:2:0"
expect "list --fields: only these fields, in this order, as JSON" "$(run "$O" "$E" list --fields platform,name >/dev/null; jq -c '[.[] | keys_unsorted] | unique' "$O")" '[["platform","name"]]'
expect "list --fields: a field no project has is null, with a warning" "$(run "$O" "$E" list --fields nmae >/dev/null; jq -c '.[0]' "$O"):$(grep -c 'no project has the field nmae' "$E")" '{"nmae":null}:1'
expect "list --fields: a broken list of names is a usage error" "$(run "$O" "$E" list --fields 'name,,x')" 2
expect "list --plain: tabs, no header, no colour, one line per project" "$(run "$O" "$E" list --plain --color=always >/dev/null; echo "$(wc -l < "$O" | tr -d ' '):$(grep -c PLATFORM "$O"):$(awk -F'\t' '{ print NF }' "$O" | sort -u):$(grep -c $'\033' "$O")")" "2:0:4:0"
expect "list --format xml is refused" "$(run "$O" "$E" list --format xml)" "2"
expect "idle --json: a list, sorted, nothing paused" "$(run "$O" "$E" idle --days 1 --json; jq -r 'type' "$O")" $'0\narray'
expect "idle: a bad --days is refused" "$(run "$O" "$E" idle --days 0)" "2"
expect "doctor --text: the settings folder is checked" "$(run "$O" "$E" doctor --text; grep -c 'ok   the settings folder is writable' "$O")" $'0\n1'
expect "metrics: waiting commits per project, in Prometheus text" \
  "$(run "$O" "$E" metrics; grep -c '^deploycenter_waiting_commits{platform="vercel",project="web"} 1$' "$O"; grep -c '^# TYPE deploycenter_failed gauge$' "$O")" $'0\n1\n1'
expect "metrics --out: the file is written whole" "$(run "$O" "$E" metrics --out "$e2e/metrics.prom"; grep -c '^deploycenter_auto_deploy{' "$e2e/metrics.prom")" $'0\n2'
expect "metrics: deploycenter_up and the time of the scrape" "$(run "$O" "$E" metrics; grep -c '^deploycenter_up 1$' "$O"; grep -c '^deploycenter_scrape_timestamp_seconds [0-9]' "$O")" $'0\n1\n1'
expect "metrics: one up line per platform asked, and the last deploy of each project" \
  "$(run "$O" "$E" metrics; grep -c '^deploycenter_provider_up{platform="vercel"} 1$' "$O"; grep -c '^deploycenter_last_deploy_timestamp_seconds{.*} [0-9]*$' "$O" | grep -qv '^0$' && echo stamped)" $'0\n1\nstamped'
expect "metrics: an unknown option is refused" "$(run "$O" "$E" metrics --nope; grep -c 'Usage: deploys metrics' "$E")" $'2\n1'
fresh; rm -f "$e2e/polls"
expect "watch --and: several at once, each line starts with its project" \
  "$(run "$O" "$E" watch web --and api; grep -c '^\[web\] Nothing is building' "$O"; grep -c '^\[api\] ' "$O" | grep -c '^[1-9]')" $'0\n1\n1'
expect "watch --and without a name is refused" "$(run "$O" "$E" watch web --and; grep -c 'takes a project name' "$E")" $'2\n1'
fresh
echo '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$e2e/config/window.json"; fresh
expect "deploy-changed --wait-for-window: closed all along, it looks again, then refuses as before" \
  "$(DEPLOYS_NOW='fri 16:00 2026-11-13' run "$O" "$E" deploy-changed --yes --wait-for-window 3m; started; grep -c 'looking again' "$E"; grep -c 'deploy window says' "$E")" $'1\n0\n3\n1'
fresh
expect "deploy-changed --wait-for-window: the list is read after the wait, not before it" \
  "$(OPENWIN=1 DEPLOYS_NOW='fri 16:00 2026-11-13' run "$O" "$E" deploy-changed --yes --wait-for-window 3m; started; grep -c 'web started' "$O")" $'0\n1\n0'
rm -f "$e2e/config/ignored.json"; echo '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$e2e/config/window.json"
fresh
expect "deploy-changed --wait-for-window: an open window does not wait" \
  "$(DEPLOYS_NOW='thu 10:00 2026-11-12' run "$O" "$E" deploy-changed --yes --wait-for-window 3m; grep -c 'looking again' "$E")" $'0\n0'
rm -f "$e2e/config/window.json"
fresh
expect "verify --tries 2 --need 2: one bad answer of two fails" \
  "$(SITE=flaky run "$O" "$E" verify web --tries 2 --need 2 --no-rollback --json; jq -c '[.healthy, .codes]' "$O"; rolled)" $'2\n[false,[502,200]]\n0'
fresh
expect "verify --tries 3 --need 2: one bad answer of three is healthy" \
  "$(SITE=flaky run "$O" "$E" verify web --tries 3 --need 2 --json; jq -c '[.healthy, .codes]' "$O"; rolled)" $'0\n[true,[502,200,200]]\n0'
expect "verify --tries 1: one answer is asked" "$(run "$O" "$E" verify web --tries 1 --json; jq -c '.codes' "$O")" $'0\n[200]'
expect "verify: --need above --tries is refused" "$(run "$O" "$E" verify web --tries 2 --need 3; grep -c 'no check could pass' "$E")" $'3\n1'
expect "verify: --tries 0 is refused" "$(run "$O" "$E" verify web --tries 0; grep -c 'number of answers' "$E")" $'3\n1'

# FEA-033: the project's checks (overrides.json here, deploy-center.json in a repo) are each asked.
echo '{"projects":{"web":{"checks":["/ok",{"path":"/moved","expect":"3xx"}]}}}' > "$e2e/config/overrides.json"; fresh
expect "FEA-033: verify asks every check of the project" \
  "$(SITE=pathy run "$O" "$E" verify web --json; jq -c '[.healthy, (.checks | map([.url, .healthy]))]' "$O"; rolled)" \
  $'0\n[true,[["https://web.example.test/ok",true],["https://web.example.test/moved",true]]]\n0'
echo '{"projects":{"web":{"checks":["/ok","/bad"]}}}' > "$e2e/config/overrides.json"; fresh
expect "FEA-033: one failing check fails verify and names it" \
  "$(SITE=pathy run "$O" "$E" verify web --no-rollback --json; jq -c '[.healthy, .url]' "$O"; rolled)" $'2\n[false,"https://web.example.test/bad"]\n0'
fresh
rm -f "$e2e/site-args"
expect "verify --max-time and --retry-connrefused reach curl" \
  "$(SITE=args run "$O" "$E" verify web --tries 1 --max-time 7 --retry-connrefused --no-rollback; grep -vc -- '--max-time 7 ' "$e2e/site-args"; grep -vc -- '--retry-connrefused' "$e2e/site-args")" $'0\n0\n0'
rm -f "$e2e/site-args"
expect "verify: 20 s and no connection retries by default" \
  "$(SITE=args run "$O" "$E" verify web --tries 1 --no-rollback; grep -vc -- '--max-time 20 ' "$e2e/site-args"; grep -c -- '--retry-connrefused' "$e2e/site-args")" $'0\n0\n0'
expect "verify --max-time 0 is refused, nothing checked (exit 3)" "$(SITE=args run "$O" "$E" verify web --max-time 0; grep -c 'max-time takes seconds' "$E")" $'3\n1'
expect "FEA-033: --path wins over the checks" "$(SITE=pathy run "$O" "$E" verify web --path /ok --json; jq -c '.checks | length' "$O")" $'0\n1'
# FEA-072: a group with checks asks each member once live; stopOnFail stops the rest.
# api has no address here, so its check fails; web comes after it.
echo '{"groups":{"pair":{"order":["api","web"],"checks":true,"stopOnFail":true}}}' > "$e2e/config/overrides.json"; fresh
expect "FEA-072: a member failing its check stops the rest (stopOnFail)" \
  "$(run "$O" "$E" deploy pair; started; grep -c 'stopOnFail' "$E"; rolled)" $'1\n1\n1\n0'
echo '{"groups":{"pair":{"order":["api","web"],"checks":true}}}' > "$e2e/config/overrides.json"; fresh
expect "FEA-072: without stopOnFail the group goes on" \
  "$(run "$O" "$E" deploy pair >/dev/null; [ "$(started)" -ge 2 ] && echo both; grep -c 'the group goes on' "$E"; rolled)" $'both\n1\n0'
echo '{"groups":{"pair":["api","web"]}}' > "$e2e/config/overrides.json"; fresh
expect "FEA-072: a plain group asks no site" "$(run "$O" "$E" deploy pair >/dev/null; grep -c 'web.example.test' "$e2e/calls.log")" $'0'

rm -f "$e2e/config/overrides.json"
expect "verify: a wrong --rollback-after is refused" "$(run "$O" "$E" verify web --rollback-after soon; grep -c 'takes seconds' "$E")" $'3\n1'
unset DEPLOYS_JOURNAL

# risk: the rule, then the command and the lists.
risk_of() { jq -c "$RISK_DEF"' risk | [.level, (.reasons | map(.kind))]' <<< "$1"; }
expect "risk: a small code change is green" "$(risk_of '{"files":[{"filename":"src/a.ts","additions":3,"deletions":1}]}')" '["green",[]]'
expect "risk: migrations are red" "$(risk_of '{"files":[{"filename":"prisma/migrations/1/migration.sql"},{"filename":"db/x.sql"}]}')" '["red",["migrations","config"]]'
expect "risk: lockfile, .env and config are yellow" \
  "$(risk_of '{"files":[{"filename":"pnpm-lock.yaml"},{"filename":"apps/web/.env.production"},{"filename":"vercel.json"}]}')" '["yellow",["lockfile","env","config","lockonly"]]'
expect "risk: .envrc-like names are not .env files" "$(risk_of '{"files":[{"filename":"docs/environment.md"}]}')" '["green",[]]'
expect "risk: a large diff is yellow, a very large one too (only migrations are red)" \
  "$(risk_of '{"files":[{"filename":"a","additions":600}]}'; risk_of "$(jq -nc '{files:[range(150) | {filename:"f\(.)", additions:1}]}')")" $'["yellow",["size"]]\n["yellow",["size"]]'
jq -n '{status:"ahead",ahead_by:1,behind_by:0,html_url:"x",commits:[{sha:"bbbb",commit:{message:"feat: new",committer:{date:"2026-01-02T00:00:00Z"}},author:{type:"User"}}],
        files:[{filename:"prisma/migrations/2/migration.sql",additions:10,deletions:0,patch:"x"},{filename:"package-lock.json",additions:5,deletions:5}]}' > "$e2e/risky.json"
fresh
expect "risk <project> --json: red, with the reasons" \
  "$(BIG="$e2e/risky.json" run "$O" "$E" risk web --json; jq -c '[.level, (.reasons | map(.kind)), .files]' "$O")" $'0\n["red",["migrations","lockfile","lockonly"],2]'
expect "risk <project>: for a person" "$(BIG="$e2e/risky.json" run "$O" "$E" risk web; head -n 1 "$O")" $'0\nred  web (2 files, 20 lines)'
expect "risk: up to date is green" "$(LIVE=bbbb run "$O" "$E" risk web --json; jq -r .level "$O")" $'0\ngreen'
expect "changed --json carries the risk, from the same comparison" \
  "$(BIG="$e2e/risky.json" run "$O" "$E" changed --json --platform vercel; jq -r '.[0].risk.level' "$O")" $'0\nred'
expect "deploy-changed (no --yes) names a red risk" \
  "$(BIG="$e2e/risky.json" run "$O" "$E" deploy-changed; grep -c 'risk: database migrations' "$O")" $'0\n2'
unset RENDER_API_KEY


# --- autofix: which failures fire, caps, no duplicates, token never in argv, one redeploy ---
af="$tmp/af"; mkdir -p "$af/bin"
cat > "$af/bin/curl" <<'CURL'
#!/bin/bash
echo "argv $*" >> "$CALLS"; sed 's/^/stdin /' >> "$CALLS"
case "${AFCODE:-200}" in
  200) printf '%s\n200' '{"type":"routine_fire","claude_code_session_url":"https://claude.ai/code/session_x"}' ;;
  *) printf '%s\n%s' '{"error":{"type":"x"}}' "$AFCODE" ;;
esac
CURL
chmod +x "$af/bin/curl"
afrun() { ( set -e; PATH="$af/bin:$PATH" DEPLOYS_ROUTINE_TOKEN=sk-ant-oat01-SECRET DEPLOYS_NOTIFY=0 autofix_run "$@" ) 2>&1; }
ALL='[]'; OPENPRS='[]'; CLOSEDPRS='[]'
mkdir -p "$DEPLOYS_CONFIG"; echo '{"on":false}' > "$DEPLOYS_CONFIG/autofix-main-on.json"   # the main check has its own tests
af_all() { echo "$ALL"; }
af_logs() { printf 'npm ERR! build failed\nAPI_KEY=abc123 token: ghp_abcdefghijklmnop\n'; }
af_deploy() { echo "deploy $*" >> "$CALLS"; }
af_prs() { echo "prs $3" >> "$CALLS"; [ "$3" = open ] && echo "$OPENPRS" || echo "$CLOSEDPRS"; }
af_reset() { rm -f "$AUTOFIX_STATE"; : > "$CALLS"; }
mkdir -p "$DEPLOYS_CONFIG"; printf 'trig_test' > "$DEPLOYS_CONFIG/autofix-routine"
fired() { grep -c '^argv ' "$CALLS" 2>/dev/null || true; }
# No real deploy in tests: a merged fix's redeploy is written to $CALLS instead.
redeployed() { grep -c '^deploy ' "$CALLS" 2>/dev/null || true; }
# The preview before a fix goes out has its own test (tests/x/autofix-fix-gate.sh).
af_fix_gate() { echo deploy; }

af_reset
ALL='[{"platform":"vercel","name":"web","repo":"me/web","ref":"main","latestState":"CANCELED","latestId":"d1","latestSha":"aaaa111"},
      {"platform":"render","name":"api","repo":"me/api","lastState":"update_failed","latestId":"r1","latestSha":"bbbb"},
      {"platform":"render","name":"job","repo":"me/job","lastState":"canceled","latestId":"r2","latestSha":"cccc"}]'
out="$(afrun)"
expect "autofix: update_failed fires, canceled never" "$(fired) $(jq -r '.fires[].project' "$AUTOFIX_STATE")" "1 api"

af_reset
ALL='[{"platform":"render","name":"api","repo":"me/api","lastState":"pre_deploy_failed","latestId":"r1","latestSha":"bbbb"}]'
afrun >/dev/null
expect "autofix: pre_deploy_failed fires" "$(fired) $(jq -r '.fires[0].project' "$AUTOFIX_STATE")" "1 api"

af_reset
ALL='[{"platform":"vercel","name":"web","repo":"me/web","ref":"main","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"},
      {"platform":"render","name":"api","repo":"me/api","lastState":"build_failed","latestId":"r1","latestSha":"bbbb"}]'
afrun >/dev/null
expect "autofix: one fire per run" "$(fired)" "1"
expect "autofix: the token is never in argv" "$(grep '^argv ' "$CALLS" | grep -c SECRET)" "0"
expect "autofix: the token goes in on stdin" "$(grep -c '^stdin header = "Authorization: Bearer sk-ant-oat01-SECRET"' "$CALLS")" "1"
expect "autofix: fired is recorded with the session" "$(jq -r '.fires[0] | "\(.status) \(.session)"' "$AUTOFIX_STATE")" "fired https://claude.ai/code/session_x"
expect "autofix: the fire notes the kind of failure (FEA-017)" "$(jq -r '.fires[0] | "\(.class) \(.classReason)"' "$AUTOFIX_STATE")" "unknown npm ERR! build failed"
: > "$CALLS"; afrun >/dev/null
expect "autofix: the same failed deploy does not fire twice; the next project does" "$(fired):$(jq -c '[.fires[].deployId]' "$AUTOFIX_STATE")" '1:["d1","r1"]'
: > "$CALLS"; afrun >/dev/null
expect "autofix: nothing new, nothing fired" "$(fired)" "0"
af_reset
out="$( af_logs() { [ "${1:-}" != web ] || return 1; echo 'npm ERR! build failed'; }; afrun )"
expect "autofix: an unreadable log is said and the next project is handed over" \
  "$(fired) $(jq -r '[.fires[].project] | join(",")' "$AUTOFIX_STATE") $(grep -c 'log of web could not be read' <<<"$out")" "1 api 1"
af_reset
( af_logs() { echo 'npm warn deprecated left-pad'; }; afrun >/dev/null )
expect "autofix: a log of npm warnings only is still handed over" "$(fired)" "1"
# A database-state failure (Prisma P3009) needs a person: no Claude run, no retry of that commit.
af_reset; rm -f "$DEPLOYS_CONFIG/failed-shas.json"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","ref":"main","latestState":"ERROR","latestId":"db1","latestSha":"dbdbdb1"}]'
out="$( af_logs() { printf 'Error: P3009\nmigrate found failed migrations in the target database\n'; }; afrun )"
expect "autofix: a failed migration fires nothing and says it needs you" "$(fired):$(echo "$out" | grep -c 'needs you, code cannot fix it')" "0:1"
expect "autofix: the fire says needsHuman, its kind, commit and fix" "$(jq -c '.fires[0] | [.status, .needsHuman, .errorKind, .sha, (.fix | test("prisma migrate resolve"))]' "$AUTOFIX_STATE")" '["unsupported",true,"database-state","dbdbdb1",true]'
expect "autofix: the commit is not built again by itself" "$(shafail_hit vercel web dbdbdb1)" "dbdbdb1"
: > "$CALLS"; ( af_logs() { printf 'Error: P3009\n'; }; afrun >/dev/null )
expect "autofix: the next run leaves it alone" "$(fired)" "0"
rm -f "$DEPLOYS_CONFIG/failed-shas.json"

# The payload has masked secrets.
af_reset; ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
masked="$(af_logs | af_mask)"
expect "autofix: secrets in the log are masked" "$(echo "$masked" | grep -c 'abc123\|ghp_abcdef')" "0"

# FEA-016: --preview shows what a fire would send, masked, and sends or notes nothing.
pv="$( ( set -e; json=1; PATH="$af/bin:$PATH"; af_fire() { echo "FIRED" >> "$CALLS"; exit 99; }; af_preview vercel web ) 2>&1)"
expect "autofix --preview: masked log, prompt, routine id; nothing fired or saved" \
  "$(echo "$pv" | jq -r '"\(.routine) \(.deployId) \(.masked_log | test("npm ERR")) \(.masked_log | test("abc123|ghp_abcdef")) \(.prompt | test("You fix failed deploy builds"))"'):$(grep -c 'FIRED\|^argv ' "$CALLS"):$([ -f "$AUTOFIX_STATE" ] && echo saved || echo none)" \
  "trig_test d1 true false true:0:none"
expect "autofix --preview: never the routine token" "$(echo "$pv" | grep -c 'sk-ant-oat01')" "0"
# shellcheck disable=SC2034  # json is read by af_preview
pv="$( ( json=1; af_preview vercel nope ) 2>&1)"; rc=$?
expect "autofix --preview: no failed build is exit 2" "$rc:$(echo "$pv" | grep -c 'no failed build')" "2:1"
# FEA-017: a class for the kind of failure, from the masked log.
cls() { printf '%s\n' "$1" | af_classify | cut -f1; }
expect "autofix classify: env, auth, quota, outage, dependency, code, unknown" \
  "$(cls 'Error: environment variable DATABASE_URL is missing') $(cls 'Error: 401 Unauthorized') $(cls 'Build minutes quota exceeded') $(cls 'npm ERR! network ETIMEDOUT') $(cls 'npm ERR! code ERESOLVE') $(cls 'src/a.ts(3,1): error TS2322: x') $(cls 'something odd')" \
  "env auth quota outage dependency code unknown"
expect "autofix classify: the line that says so goes along" "$(printf 'a\n  Error: 401 Unauthorized  \n' | af_classify | cut -f2)" "Error: 401 Unauthorized"

# The real error line, not the first npm warning: in the reason and in the payload.
expect "autofix classify: npm warn ERESOLVE is no cause; the TS error is" \
  "$(printf '%s\n' 'npm warn ERESOLVE overriding peer dependency' 'src/a.ts(3,7): error TS6133: x is declared but never read.' 'Error: Command "npm run build" exited with 2' | af_classify)" \
  "$(printf 'code\tsrc/a.ts(3,7): error TS6133: x is declared but never read.')"
expect "autofix classify: ESLint's verdict, not the closing command line" \
  "$(printf '%s\n' 'npm warn ERESOLVE x' 'ESLint found too many warnings (maximum: 0).' 'Error: Command "npm run build" exited with 1' | af_classify | cut -f2)" \
  "ESLint found too many warnings (maximum: 0)."
expect "autofix errline: ✖ over npm WARN" "$(printf '%s\n' 'npm WARN deprecated x' '✖ 3 problems (3 errors, 0 warnings)' | af_errline)" "✖ 3 problems (3 errors, 0 warnings)"
expect "autofix payload: the error line goes along, masked" \
  "$( ( af_logs() { printf 'npm warn ERESOLVE x\nError: token=ghp_abcdefghijklmnop failed\n'; }; af_payload '{"name":"web","platform":"vercel","repo":"me/web","latestId":"d1","latestSha":"aaaa111"}' | grep '^error line:' ) )" \
  "error line: Error: token=[masked] failed"

# Persist: a hand-over whose session opened no PR in 90 minutes goes out again by itself; with a PR, never.
af_reset; OPENPRS='[]'; CLOSEDPRS='[]'
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
jq -n --argjson t "$(( $(date +%s) - 6000))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; afrun >/dev/null
expect "autofix: no PR after 90 min is handed over again without any setting" "$(fired)" "1"
jq -n --argjson t "$(( $(date +%s) - 6000))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; out="$(afrun)"
expect "autofix persist on: handed over again, tries counted" "$(fired):$(echo "$out" | grep -c 'handing it over again (persist)'):$(jq -c '.fires[0] | [.status, .tries]' "$AUTOFIX_STATE")" '1:1:["fired",2]'
: > "$CALLS"; afrun >/dev/null
expect "autofix persist: not again within 90 minutes" "$(fired)" "0"
jq -n --argjson t "$(( $(date +%s) - 6000))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t,prState:"open",prNumber:4}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; afrun >/dev/null
expect "autofix persist: a build whose session opened a PR is not handed over again" "$(fired)" "0"
expect "autofix persist status --json" "$( (af_cfg_persist status --json) )" '{"on":true,"afterMinutes":90}'
rm -f "$DEPLOYS_CONFIG/autofix-persist.json"

# Until green: a red streak escalates to a bisect with both commits; dismiss stops it until green.
all_before="$ALL"
af_history() { echo '[{"state":"ERROR","commit":"ccc3333","platform":"vercel","target":"production"},{"state":"ERROR","commit":"bbb2222","platform":"vercel","target":"production"},{"state":"READY","commit":"prev000","platform":"vercel","target":"preview"},{"state":"READY","commit":"aaa1111","platform":"vercel","target":"production"}]'; }
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d2","latestSha":"ccc3333"}]'
old="$(( $(date +%s) - 6000))"
af_reset; printf '{"on":true}' > "$DEPLOYS_CONFIG/autofix-persist.json"
jq -n --argjson t "$old" '{fires:[{deployId:"d1",project:"web",platform:"vercel",status:"fired",at:$t,prState:"merged",mergedSha:"bbb2222"}]}' > "$AUTOFIX_STATE"
afrun >/dev/null
expect "autofix until green: still red after a merged fix is a bisect" "$(fired) $(jq -r '.fires[-1].bisect' "$AUTOFIX_STATE")" "1 true"
pay="$(echo '{"fires":[]}' | af_escalation vercel web 2 ccc3333)"
expect "autofix until green: last green and first red go along" "$(echo "$pay" | grep -c -e '^last green commit: aaa1111$' -e '^first red commit: bbb2222$')" "2"
expect "autofix until green: no green in the history is said" "$( (af_history() { echo '[]'; }; echo '{"fires":[]}' | af_escalation vercel web 2 ccc3333) | grep -c '^last green commit: unknown')" "1"
expect "autofix until green: the first hand-over is the normal one" "$(echo '{"fires":[]}' | af_escalation vercel web 1 ccc3333)" ""
printf 'x\n' > "$tmp/nolog"; printf 'error line: boom\n' > "$tmp/errlog"
expect "autofix until green: a log without an error bisects at once" "$(af_level 1 "$tmp/nolog" '{}') $(af_level 1 "$tmp/errlog" '{}') $(af_level 1 "$tmp/nolog" '{"lastState":"pre_deploy_failed"}')" "2 1 1"
jq -n --argjson t "$old" '{fires:[{deployId:"d2",project:"web",platform:"vercel",status:"fired",engine:"local",at:$t}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; ( af_local_alive() { echo '["d2"]'; }; DEPLOYS_AUTOFIX_ENGINE=local; export DEPLOYS_AUTOFIX_ENGINE; af_local_fire() { echo "argv local" >> "$CALLS"; echo "$1"; }; prs_brake() { :; }; afrun >/dev/null )
expect "autofix until green: a running local session gets no second one" "$(fired)" "0"
: > "$CALLS"; ( af_local_alive() { echo '[]'; }; DEPLOYS_AUTOFIX_ENGINE=local; export DEPLOYS_AUTOFIX_ENGINE; af_local_fire() { echo "argv local" >> "$CALLS"; echo "$1"; }; prs_brake() { :; }; afrun >/dev/null )
expect "autofix until green: an ended one is followed at once" "$(fired)" "1"
local_due() { echo '{"fires":[{"deployId":"d","engine":"local","at":100}]}' | af_due d 101 && echo yes || echo no; }
expect "autofix until green: an ended local run goes out again at once" "$(local_due)" "yes"
: > "$CALLS"; ( af_cfg_dismiss vercel web ) >/dev/null
jq -n --argjson t "$old" '{fires:[{deployId:"d2",project:"web",platform:"vercel",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
afrun >/dev/null
expect "autofix until green: a dismissed project gets no session" "$(fired)" "0"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"READY","latestId":"d3","latestSha":"ddd4444"}]'
afrun >/dev/null
expect "autofix until green: green lifts the stop and ends the streak" "$(af_stopped vercel web && echo stopped || echo free) $(jq -r '.fires[0].green' "$AUTOFIX_STATE")" "free true"
rm -f "$DEPLOYS_CONFIG/autofix-persist.json" "$DEPLOYS_CONFIG/autofix-stopped.json"
# groups: the same failure in several projects reads the same once paths, hashes and numbers are gone.
sig1="$(printf '%s' "error TS2307: Cannot find module '/srv/a/web/src/x.ts' at abc1234" | af_signature)"
sig2="$(printf '%s' "error TS2307: Cannot find module '/srv/b/blog/src/y.ts' at 9f8e7d6" | af_signature)"
expect "autofix groups: two projects, one signature" "$([ "$sig1" = "$sig2" ] && echo same || echo "$sig1 | $sig2")" "same"
expect "autofix groups: a different error is another group" "$(printf '%s' 'error TS2322: Type string is not assignable' | af_signature | grep -c 'ts#: cannot find')" "0"
expect "autofix groups: bundle only with more than one project" "$(jq -nc --arg s "$sig1" '[{project:"web",platform:"vercel",repo:"o/web",error:"e",signature:$s},{project:"blog",platform:"vercel",repo:"o/blog",error:"e",signature:$s},{project:"api",platform:"render",repo:"o/api",error:"f",signature:"other"},{project:"x",platform:"render",repo:"o/x",error:"",signature:""}]' | af_groups_from | jq -c '[.[] | [(.projects | length), .bundle]]')" '[[2,true],[1,false]]'
# never: a project that is never handed over automatically stays so when green, and --only still hands it over by hand.
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d9","latestSha":"eee5555"}]'
jq -n '{fires:[]}' > "$AUTOFIX_STATE"
( af_cfg_never add vercel web ) >/dev/null
: > "$CALLS"; afrun >/dev/null
expect "autofix never: a listed project gets no automatic hand-over" "$(fired)" "0"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"READY","latestId":"d10","latestSha":"fff6666"}]'
afrun >/dev/null
expect "autofix never: green does not lift it" "$(af_stopped vercel web && echo stopped || echo free) $(af_cfg_never list)" "stopped vercel/web"
expect "autofix never: list --json" "$(af_cfg_never list --json | jq -c '[.[] | [.platform, .project]]')" '[["vercel","web"]]'
( af_cfg_never remove vercel web ) >/dev/null
expect "autofix never: remove frees it" "$(af_stopped vercel web && echo stopped || echo free) $(af_cfg_never list)" "free No project is excluded from autofix."
rm -f "$DEPLOYS_CONFIG/autofix-never.json"
ALL="$all_before"

# A hanging build is cancelled and handed over at once, as a bisect.
all_before="$ALL"; af_reset; printf '{"on":true}' > "$DEPLOYS_CONFIG/autofix-persist.json"
t=$(date +%s)
af_history() { printf '[{"state":"BUILDING","commit":"ccc3333","target":"production","at":%s},{"state":"READY","commit":"aaa1111","target":"production","build":"300s"},{"state":"READY","commit":"aaa0000","target":"production","build":"100s"}]' "$hang_start"; }
af_cancel() { echo "cancel $2 $3" >> "$CALLS"; }
ALL='[{"platform":"vercel","name":"web","repo":"me/web","phase":"building","latestState":"BUILDING","latestId":"d9","latestSha":"ccc3333"}]'
expect "autofix hang: cancel by project name reaches Vercel with the deploy id" "$( (vercel_cancel() { echo "$2"; }; vercel_cli_cancel prj_web dpl_x; vercel_cli_cancel dpl_y) | tr '\n' ' ')" "dpl_x dpl_y "
expect "autofix hang: at least 10 minutes are allowed" "$(echo '[{"state":"READY","build":"40s"}]' | af_hang_limit)" "600"
hang_start=$((t - 500)); afrun >/dev/null
expect "autofix hang: a build within the limit runs on" "$(grep -c '^cancel' "$CALLS") $(fired)" "0 0"
hang_start=$((t - 2000)); afrun >/dev/null
expect "autofix hang: cancelled and handed over at once" "$(grep -c '^cancel web d9' "$CALLS") $(fired) $(jq -r '.fires[-1] | "\(.class) \(.bisect)"' "$AUTOFIX_STATE")" "1 1 hang true"
# [dc-task:1462071901] its own switch: off leaves a long build alone; persist off says where the switch is
rm -f "$DEPLOYS_CONFIG/autofix-hangs.json"; af_reset; : > "$CALLS"
af_cfg_hang off >/dev/null
expect "autofix hang off: status says off" "$(af_cfg_hang status --json)" '{"on":false}'
afrun >/dev/null
expect "autofix hang off: a long build is not cancelled" "$(grep -c '^cancel' "$CALLS") $(fired)" "0 0"
af_cfg_hang on >/dev/null
expect "autofix hang on: status says on" "$(af_cfg_hang status --json)" '{"on":true}'
out="$(af_cfg_persist off 2>&1)"; rc=$?
expect "autofix persist off: refused, names the hang switch" "$rc:$(grep -c 'deploys autofix hang off' <<<"$out")" "1:1"
rm -f "$DEPLOYS_CONFIG/autofix-hang.json"
rm -f "$DEPLOYS_CONFIG/autofix-persist.json" "$DEPLOYS_CONFIG/autofix-hangs.json"; ALL="$all_before"

# Preview build of main after merges: off unless turned on, one at a time, red goes to autofix.
all_before="$ALL"; af_reset; rm -f "$DEPLOYS_CONFIG/autofix-main.json"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","phase":"ready","latestState":"READY","latestId":"p1","latestSha":"aaaa111"}]'
af_heads() { echo "$ALL" | jq --arg h "$mhead" 'map(. + {headSha:$h})'; }
af_preview_build() { echo "preview $1 $2" >> "$CALLS"; echo '{"id":"pv1"}'; }
pv=building; af_preview_status() { echo "$pv"; }
mhead=bbbb222; afrun >/dev/null
expect "autofix main: the preview's state is read from vercel status" "$( (unset -f af_preview_status; . ./lib/autofixmain.sh; printf '#!/bin/bash\necho "{\\"state\\":\\"ERROR\\"}"\n' > "$tmp/st"; chmod +x "$tmp/st"; SELF="$tmp/st" af_preview_status dpl_x) )" "failed"
expect "autofix main: off starts nothing" "$(grep -c '^preview' "$CALLS")" "0"
rm -f "$DEPLOYS_CONFIG/autofix-main-on.json"   # on without any setting
afrun >/dev/null; mhead=cccc333; afrun >/dev/null
expect "autofix main: one build at a time" "$(grep -c '^preview web bbbb222' "$CALLS") $(grep -c '^preview' "$CALLS") $(fired)" "1 1 0"
pv=failed; : > "$CALLS"; afrun >/dev/null
expect "autofix main: a red preview goes to autofix" "$(fired) $(jq -r '.fires[-1] | "\(.deployId) \(.sha) \(.preview)"' "$AUTOFIX_STATE") $(jq -r .web.redSince "$DEPLOYS_CONFIG/autofix-main.json")" "1 pv1 bbbb222 true bbbb222"
expect "autofix main: the last built commit is the anchor" "$(echo '{"fires":[]}' | af_escalation vercel web 2 bbbb222 | grep -c '^last green commit: aaaa111$')" "1"
: > "$CALLS"; afrun >/dev/null
expect "autofix main: newest head is built next, nothing handed over twice" "$(grep -c '^preview web cccc333' "$CALLS") $(fired)" "1 0"
pv=ready; afrun >/dev/null
expect "autofix main: green ends it" "$(jq -r .web.redSince "$DEPLOYS_CONFIG/autofix-main.json") $(jq -r '.fires[-1].done' "$AUTOFIX_STATE")" "null true"
rm -f "$DEPLOYS_CONFIG/autofix-main.json"; echo '{"on":false}' > "$DEPLOYS_CONFIG/autofix-main-on.json"; ALL="$all_before"

logs_before="$(declare -f af_logs)"
# Remote bisect: one preview build per run, the culprit goes to Claude; nothing is built here.
all_before="$ALL"; af_reset; rm -f "$DEPLOYS_CONFIG/autofix-bisect.json"
af_commits() { echo '["c1","c2","c3","c4"]'; }
af_preview_build() { echo "preview $2" >> "$CALLS"; echo "{\"id\":\"pv-$2\"}"; }
af_preview_status() { case "$1" in pv-c1|pv-c2) echo ready ;; *) echo failed ;; esac; }
af_logs() { printf 'log of %s\n' "${2:-}"; }
printf 'mode: bisect\nlast green commit: aaaa111\n' > "$tmp/bp"
row='{"repo":"me/web"}'
step() { now=$(date +%s); dry=""; af_bisect_step vercel web 2 ffff999 "$tmp/bp" "$row" >/dev/null && echo fire || echo wait; }
: > "$CALLS"; r="$(step) $(step) $(step) $(step)"
expect "autofix bisect: red end first, then halving, then Claude" "$r / $(tr '\n' ' ' < "$CALLS")" "wait wait wait fire / preview c4 preview c2 preview c3 "
expect "autofix bisect: the culprit goes along" "$(grep -c -e '^culprit commit: c3$' -e '^last good commit before it: c2$' "$tmp/bp")" "2"
rm -f "$DEPLOYS_CONFIG/autofix-bisect.json"; printf 'last green commit: aaaa111\n' > "$tmp/bp"; af_preview_status() { echo ready; }
r="$(step) $(step)"
expect "autofix bisect: a red end that builds as preview stops it" "$r $(grep -c '^bisect: a preview build of the red commit' "$tmp/bp")" "wait fire 1"
expect "autofix bisect: the first hand-over and Render start no preview" "$( (af_preview_build() { echo started; }; af_bisect_step vercel web 1 x "$tmp/bp" "$row" && af_bisect_step render api 3 x "$tmp/bp" "$row") )" ""
rm -f "$DEPLOYS_CONFIG/autofix-bisect.json"; ALL="$all_before"; eval "$logs_before"

# The same error type three times in a week starts one root-cause session.
all_before="$ALL"; af_reset; rm -f "$DEPLOYS_CONFIG/autofix-root-checked"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","ref":"main","latestState":"READY","latestId":"p1","latestSha":"aaaa111"}]'
t=$(date +%s)
jq -n --argjson t "$t" '{fires:[range(3) | {deployId:"d\(.)",project:"web",platform:"vercel",status:"fired",class:"dependency",classReason:"missing module",at:($t - 90000 - .),prNumber:(. + 1),prState:"merged",mergedSha:"m",done:true}]}' > "$AUTOFIX_STATE"
afrun >/dev/null
expect "autofix root cause: three of a kind start one session" "$(fired) $(jq -r '.fires[-1] | "\(.kind) \(.class) \(.fixBranch | startswith("claude/rootcause-web-dependency-"))"' "$AUTOFIX_STATE")" "1 rootcause dependency true"
rm -f "$DEPLOYS_CONFIG/autofix-root-checked"; : > "$CALLS"; afrun >/dev/null
expect "autofix root cause: not twice within a week" "$(fired)" "0"
expect "autofix root cause: the last fixes are named" "$(af_root_payload vercel web dependency "$t" me/web main < "$AUTOFIX_STATE" | grep -c 'missing module (fix PR #')" "3"
rm -f "$DEPLOYS_CONFIG/autofix-root-checked"; ALL="$all_before"

# 429 is retried next run; any other error is recorded and not retried.
af_reset; AFCODE=429 afrun >/dev/null
expect "autofix: 429 leaves it for the next run" "$(jq -r '.fires[0].status' "$AUTOFIX_STATE")" "ratelimited"
: > "$CALLS"; afrun >/dev/null
expect "autofix: after 429 the next run fires" "$(fired):$(jq -r '.fires[0].status' "$AUTOFIX_STATE")" "1:fired"
af_reset; AFCODE=500 afrun >/dev/null
: > "$CALLS"; AFCODE=500 afrun >/dev/null
expect "autofix: a 500 is recorded and not retried" "$(fired):$(jq -r '.fires[0].status' "$AUTOFIX_STATE")" "0:failed"

# An open autofix PR blocks a fire.
af_reset; OPENPRS='[{"number":7,"ref":"claude/autofix-web-aaaa111"}]'
expect "autofix: an open autofix PR blocks a fire" "$(afrun | grep -c 'open autofix PR'):$(fired)" "1:0"
OPENPRS='[]'

# Cap per project: two fires in 24 h, then none.
af_reset
now="$(date +%s)"
jq -n --argjson t "$now" '{fires:[{deployId:"o1",project:"web",status:"fired",at:($t-100)},{deployId:"o2",project:"web",status:"failed",at:($t-200)}]}' > "$AUTOFIX_STATE"
expect "autofix: two fires today stop a third" "$(afrun | grep -c 'already had 2'):$(fired)" "1:0"

# Caps from the config file: env wins, 0 = no cap, junk falls back to the default.
printf '{"perDay":0,"perProject":7}' > "$DEPLOYS_CONFIG/autofix-limits.json"
expect "autofix limits: the file sets them (0 = no cap)" "$(af_limit "" perDay 6):$(af_limit "" perProject 2)" "0:7"
expect "autofix limits: the environment wins over the file" "$(af_limit 3 perProject 2)" "3"
printf '{"perDay":"lots"}' > "$DEPLOYS_CONFIG/autofix-limits.json"
expect "autofix limits: junk falls back to the default" "$(af_limit "" perDay 6)" "6"
rm -f "$DEPLOYS_CONFIG/autofix-limits.json"
expect "autofix limits: no file, the default" "$(af_limit "" perDay 6)" "6"
af_reset
jq -n --argjson t "$now" '{fires:[{deployId:"o1",project:"web",status:"fired",at:($t-100)},{deployId:"o2",project:"web",status:"failed",at:($t-200)}]}' > "$AUTOFIX_STATE"
# shellcheck disable=SC2034  # read by the autofix code afrun runs
( AUTOFIX_PER_PROJECT=0; AUTOFIX_PER_DAY=0; afrun | grep -c 'already had' ) > "$af/nocap.out"
expect "autofix: cap 0 never stops a fire" "$(cat "$af/nocap.out")" "0"

# Merged fix of a still-failed build: deployed at its merge commit and recorded; its own failure does not fire again.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
CLOSEDPRS="[{\"number\":8,\"merged_at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"merge_commit_sha\":\"ffff999\",\"ref\":\"claude/autofix-web-aaaa111\"}]"
afrun >/dev/null
expect "autofix: a merged fix of a still-failed build is deployed at its merge commit" "$(grep '^deploy ' "$CALLS"):$(jq -r '.fires[0].mergedSha' "$AUTOFIX_STATE")" "deploy vercel web ffff999:ffff999"
expect "autofix: the merged fix goes into the project's memory (deploys state), once" "$(grep -c 'autofix PR #8 ' "$CONFIG_DIR/state/web.md" 2>/dev/null)" "2"
: > "$CALLS"; afrun >/dev/null
expect "autofix: a merged fix stays undeployed on the next run" "$(grep -c '^deploy ' "$CALLS")" "0"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d2","latestSha":"ffff999"}]'
: > "$CALLS"; out="$( af_bisect_step() { return 0; }; afrun )"   # (the bisect has its own tests)
expect "autofix: the fix failing too is handed over again" "$(fired)" "1"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"READY","latestId":"d3","latestSha":"ffff999"}]'
CLOSEDPRS='[]'

# The prompt in the docs is the one the app copies.
expect "autofix: docs/AUTOFIX.md shows the prompt af_prompt prints" \
  "$(awk '/^```text$/{f=1;next} /^```$/{if(f)exit} f' docs/AUTOFIX.md)" "$(af_prompt)"

# schedule on writes a launchd job that runs this script; off removes it; status never shows the token.
printf '#!/bin/bash\necho "launchctl $*" >> "$CALLS"\ncase "$1" in bootout) : > "$0.off";; bootstrap) rm -f "$0.off";; print) [ ! -e "$0.off" ] || exit 1;; esac\nexit 0\n' > "$af/bin/launchctl"; chmod +x "$af/bin/launchctl"
: > "$CALLS"
( PATH="$af/bin:$PATH" DEPLOYS_LAUNCH_DIR="$af/agents" af_schedule_on )
expect "autofix: schedule on writes the job and loads it" \
  "$(grep -c '<string>autofix</string>' "$af/agents/app.deploycenter.autofix.plist"):$(grep -c 'launchctl bootstrap' "$CALLS")" "1:1"
expect "autofix: the job is valid XML" "$(plutil -lint "$af/agents/app.deploycenter.autofix.plist" >/dev/null 2>&1 && echo ok || (command -v plutil >/dev/null && echo bad || echo ok))" "ok"
( PATH="$af/bin:$PATH" DEPLOYS_LAUNCH_DIR="$af/agents" af_schedule_off )
expect "autofix: schedule off removes it" "$([ -f "$af/agents/app.deploycenter.autofix.plist" ] && echo there || echo gone)" "gone"

# Dry run writes nothing; a held lock stops a second run.
af_reset; ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
expect "autofix: dry run fires and saves nothing" "$(afrun dry | grep -c 'would hand'):$(fired):$([ -f "$AUTOFIX_STATE" ] && echo saved || echo none)" "1:0:none"
expect "autofix: dry run shows what Claude would receive" "$(afrun dry | grep -c '^Claude would receive:')" "1"
mkdir -p "$DEPLOYS_CONFIG/locks/autofix"
expect "autofix: a held lock stops a second run" "$(afrun | grep -c 'running already'):$(fired)" "1:0"
rmdir "$DEPLOYS_CONFIG/locks/autofix"

# --- every provider: the contract (tests/providers/*.sh, each a test of its own) ---
# All at once (each has its own temp folder); the output is printed in order once they are done.
pv="$(mktemp -d)"; pids=()
for t in tests/providers/*.sh; do
  n="${t##*/}"
  ( env -u DEPLOYS_LIB -u DEPLOYS_CONFIG bash "$t" > "$pv/$n.out" 2>&1; echo $? > "$pv/$n.rc" ) &
  pids+=($!)
  # Not all at once: that many suites together make the Mac slow and the tests flaky.
  while [ "$(jobs -rp | wc -l)" -ge "${DEPLOYS_PARALLEL:-4}" ]; do sleep 0.2; done
done
wait "${pids[@]}"
for t in tests/providers/*.sh; do
  n="${t##*/}"
  echo; echo "== $t"
  cat "$pv/$n.out"
  [ "$(cat "$pv/$n.rc" 2>/dev/null)" = 0 ] || fails=$((fails+1))
done
rm -rf "$pv"

# --- autofix --only and the PR fields of autofix status ---
afonly() { ( set -e; PATH="$af/bin:$PATH" DEPLOYS_ROUTINE_TOKEN=sk-ant-oat01-SECRET DEPLOYS_NOTIFY=0 autofix_run "" "$@" ) >/dev/null 2>&1; echo $?; }
af_reset; OPENPRS='[]'; CLOSEDPRS='[]'
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"},
      {"platform":"render","name":"api","repo":"me/api","lastState":"build_failed","latestId":"r1","latestSha":"bbbb222"},
      {"platform":"vercel","name":"ok","repo":"me/ok","latestState":"READY","latestId":"d9","latestSha":"cccc"}]'
expect "autofix --only: hands over exactly the named one" "$(afonly render api):$(fired):$(jq -r '.fires[0].project' "$AUTOFIX_STATE")" "0:1:api"
: > "$CALLS"
expect "autofix --only: the same failure again is 3 (already fixing)" "$(afonly render api):$(fired)" "3:0"
expect "autofix --only: a project that did not fail is 2" "$(afonly vercel ok)" "2"
for left in '{status:"unsupported", paused:true, needsHuman:true}' '{status:"failed", error:"HTTP 401"}'; do
  af_reset; jq -n --argjson t "$((now - 600))" "{fires:[{deployId:\"r1\",project:\"api\",platform:\"render\",repo:\"me/api\",sha:\"bbbb222\",at:\$t} + $left]}" > "$AUTOFIX_STATE"
  expect "autofix --only: hands over what was left: $left" "$(afonly render api):$(fired):$(jq -c '[.fires[].status]' "$AUTOFIX_STATE")" '0:1:["fired"]'
done
af_reset; jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"r1",project:"api",platform:"render",at:$t,status:"unsupported",reason:"autofix works with GitHub repos only"}]}' > "$AUTOFIX_STATE"
expect "autofix --only: a repo autofix cannot work on stays refused" "$(afonly render api):$(fired)" "3:0"
expect "autofix --only: an unknown project is 2" "$(afonly vercel nope)" "2"
af_reset; OPENPRS='[{"number":7,"ref":"claude/autofix-web-aaaa111"}]'
expect "autofix --only: an open autofix PR is 3" "$(afonly vercel web):$(fired)" "3:0"
OPENPRS='[]'; af_reset
jq -n --argjson t "$now" '{fires:[{deployId:"o1",project:"web",status:"fired",at:($t-100)},{deployId:"o2",project:"web",status:"failed",at:($t-200)}]}' > "$AUTOFIX_STATE"
expect "autofix --only: the per-project cap is 4" "$(afonly vercel web):$(fired)" "4:0"
af_reset; mkdir -p "$DEPLOYS_CONFIG/locks/autofix"
expect "autofix --only: a held lock is 6" "$(afonly vercel web)" "6"
rmdir "$DEPLOYS_CONFIG/locks/autofix"
af_reset; mv "$DEPLOYS_CONFIG/autofix-routine" "$af/routine.off"
out="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_ROUTINE_TOKEN=sk-ant-x /bin/bash ./deploys autofix --only vercel web 2>&1 </dev/null)"; rc=$?
expect "autofix --only: no routine is 5" "$rc:$(echo "$out" | grep -c 'No routine set')" "5:1"
out="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_AUTOFIX_ENGINE=local /bin/bash ./deploys autofix --only vercel nope 2>&1 </dev/null)"
expect "autofix --only: the local engine needs no routine or token" "$(echo "$out" | grep -c 'No routine')" "0"
mv "$af/routine.off" "$DEPLOYS_CONFIG/autofix-routine"
out="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" /bin/bash ./deploys autofix --only hook web 2>&1 </dev/null)"; rc=$?
expect "autofix --only: a wrong platform is a usage error" "$rc:$(echo "$out" | grep -c 'Usage: deploys autofix --only')" "2:1"

# Autofix by (project, commit), not by build id: the same commit built again is the same failure (lib/autofixdedup.sh).
af_reset; OPENPRS='[]'; CLOSEDPRS='[]'
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa1111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d2","latestSha":"aaaa1111"}]'
afrun >/dev/null
expect "autofix: a second build of the same commit is not handed over again" "$(fired):$(jq -c '[.fires[].deployId]' "$AUTOFIX_STATE")" '0:["d1"]'
expect "autofix --only: the same commit under a new build id is 3 (already fixing)" "$(afonly vercel web):$(fired)" "3:0"
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa1111",status:"fired",at:$t,prState:"closed"}]}' > "$AUTOFIX_STATE"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d3","latestSha":"bbbb2222"}]'
: > "$CALLS"; ( af_bisect_step() { return 0; }; afrun >/dev/null )   # the attempt level has its own tests
expect "autofix: a new commit of the project is handed over" "$(fired):$(jq -c '[.fires[].deployId]' "$AUTOFIX_STATE")" '1:["d1","d3"]'
expect "af_fire_of: a short sha finds the fire of the full one" "$(jq -nc '{fires:[{deployId:"x1",project:"web",platform:"vercel",sha:"cccc3333dddd",at:1}]}' | af_fire_of vercel web new cccc333)" "x1"
expect "af_fire_of: another project's commit is not this failure" "$(jq -nc '{fires:[{deployId:"x1",project:"api",platform:"vercel",sha:"cccc3333",at:1}]}' | af_fire_of vercel web new cccc3333)" "new"
# The third failure of the same kind (deploys error-kind) in a red streak: paused for a person, no Claude run.
types_log() { printf 'src/a.ts(3,1): error TS2322: x\n'; }
af_reset
jq -n --argjson t "$((now - 90000))" '{fires:[{deployId:"k1",project:"web",platform:"vercel",repo:"me/web",sha:"1111aaa",status:"fired",at:$t,prState:"closed",errorKind:"types"},
  {deployId:"k2",project:"web",platform:"vercel",repo:"me/web",sha:"2222bbb",status:"fired",at:($t+10),prState:"closed",errorKind:"types"}]}' > "$AUTOFIX_STATE"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"k3","latestSha":"3333ccc"}]'
out="$( af_logs() { types_log; }; afrun )"
expect "autofix: the same kind a third time is paused, nothing fired" "$(fired):$(echo "$out" | grep -c 'a third time in a row; paused')" "0:1"
expect "autofix: the pause is written down for the app" "$(jq -c '[.fires[] | select(.deployId == "k3")][0] | [.status, .paused, .needsHuman, .errorKind]' "$AUTOFIX_STATE")" '["unsupported",true,true,"types"]'
: > "$CALLS"; out="$( af_logs() { types_log; }; afrun )"
expect "autofix: a paused commit stays paused on the next run" "$(fired)" "0"
expect "autofix --only: a person hands a paused one over anyway" "$( af_logs() { types_log; }; jq '.fires |= map(select(.deployId != "k3"))' "$AUTOFIX_STATE" > "$AUTOFIX_STATE.t"; mv "$AUTOFIX_STATE.t" "$AUTOFIX_STATE"; af_bisect_step() { return 0; }; afonly vercel web):$(fired)" "0:1"
expect "autofix: the hand-over notes its kind" "$(jq -r '[.fires[] | select(.deployId == "k3")][0].errorKind' "$AUTOFIX_STATE")" "types"
af_reset
jq -n --argjson t "$((now - 90000))" '{fires:[{deployId:"k1",project:"web",platform:"vercel",sha:"1111aaa",status:"fired",at:$t,prState:"closed",errorKind:"types"},
  {deployId:"k2",project:"web",platform:"vercel",sha:"2222bbb",status:"fired",at:($t+10),prState:"closed",errorKind:"module"}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; ( af_logs() { types_log; }; af_bisect_step() { return 0; }; afrun >/dev/null )
expect "autofix: two kinds in a row are not the same failure; handed over" "$(fired)" "1"
af_reset
jq -n --argjson t "$((now - 90000))" '{fires:[{deployId:"k1",project:"web",platform:"vercel",sha:"1111aaa",status:"fired",at:$t,prState:"closed",errorKind:"types",green:true},
  {deployId:"k2",project:"web",platform:"vercel",sha:"2222bbb",status:"fired",at:($t+10),prState:"closed",errorKind:"types"}]}' > "$AUTOFIX_STATE"
: > "$CALLS"; ( af_logs() { types_log; }; af_bisect_step() { return 0; }; afrun >/dev/null )
expect "autofix: a green build in between ends the streak; handed over" "$(fired)" "1"

# PR state per fire: open, then merged; only the exact fix branch counts.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t,session:"https://claude.ai/code/s1"}]}' > "$AUTOFIX_STATE"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
OPENPRS='[{"number":5,"ref":"claude/autofix-web-app-aaaa111","url":"https://github.com/me/web/pull/5"},{"number":9,"ref":"claude/autofix-web-aaaa111","url":"https://github.com/me/web/pull/9"}]'
afrun >/dev/null
expect "autofix: an open fix PR is recorded (the exact branch, not web-app's)" "$(jq -c '.fires[0] | [.prNumber, .prState, .prUrl]' "$AUTOFIX_STATE")" '[9,"open","https://github.com/me/web/pull/9"]'
OPENPRS='[]'
CLOSEDPRS="[{\"number\":9,\"merged_at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"closed_at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"merge_commit_sha\":\"ffff999\",\"ref\":\"claude/autofix-web-aaaa111\",\"url\":\"https://github.com/me/web/pull/9\"}]"
afrun >/dev/null
st="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" /bin/bash ./deploys autofix status --json </dev/null)"
expect "autofix status --json: prNumber, prState, prUrl, session, mergedSha (and pr kept)" \
  "$(echo "$st" | jq -c '.fires[0] | [.prNumber, .prState, .prUrl, .session, .mergedSha, .pr]')" '[9,"merged","https://github.com/me/web/pull/9","https://claude.ai/code/s1","ffff999",9]'
# autofix sync (af_sync_fires): records the merged PR without firing anything; --only syncs its project first.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
# shellcheck disable=SC2034  # all/dry are read by af_sync_fires (dynamic scope)
expect "autofix sync: a merged fix PR is recorded, nothing fired" \
  "$( ( st="$(af_state)"; all="$ALL"; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.prState, .mergedSha]' ) ):$(fired)" '["merged","ffff999"]:0'
expect "autofix sync: a merged fix of a still-failed build is deployed once, at the fix commit" \
  "$(grep '^deploy ' "$CALLS")" "deploy vercel web ffff999"
# A second sync does not deploy again (mergedSha ends it).
( st="$(af_state)"; all="$ALL"; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | af_save )
expect "autofix sync: a redeployed fix is not deployed twice" "$(redeployed)" "1"
# Root-cause and Codex hand-overs: their PR state is followed too (merged, closed), and nothing is deployed.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"rc1",project:"web",platform:"rootcause",kind:"rootcause",repo:"me/web",status:"fired",at:$t,fixBranch:"claude/rootcause-web-types-d1",prState:"open"},
  {deployId:"cx1",project:"web",platform:"codex",kind:"codex",repo:"me/web",status:"fired",at:$t,prNumber:12},
  {deployId:"rc2",project:"web",platform:"rootcause",kind:"rootcause",repo:"me/web",status:"fired",at:$t,prState:"merged",prNumber:3}]}' > "$AUTOFIX_STATE"
: > "$CALLS"
gh() { echo "gh $*" >> "$CALLS"; case "$*" in
  *"head=me:claude/rootcause-web-types-d1"*) echo '[{"number":21,"state":"closed","merged_at":"2026-01-01T00:00:00Z","html_url":"https://github.com/me/web/pull/21"}]' ;;
  *"pulls/12"*) echo '{"number":12,"state":"closed","merged_at":null,"html_url":"https://github.com/me/web/pull/12"}' ;;
  *) return 1 ;; esac; }
( st="$(af_state)"; all="[]"; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | af_save )
expect "autofix sync: a root-cause PR is found by its branch and marked merged" "$(jq -c '.fires[] | select(.deployId=="rc1") | [.prNumber, .prState, .prUrl]' "$AUTOFIX_STATE")" '[21,"merged","https://github.com/me/web/pull/21"]'
expect "autofix sync: a codex PR is found by its number and marked closed" "$(jq -c '.fires[] | select(.deployId=="cx1") | [.prNumber, .prState]' "$AUTOFIX_STATE")" '[12,"closed"]'
expect "autofix sync: a finished PR is not asked again, nothing deployed" "$(grep -c 'pulls/3' "$CALLS"):$(grep -c '^deploy ' "$CALLS")" "0:0"
unset -f gh
# Green by now, or a PR not on the project's autofix branch: only announced.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
expect "autofix sync: a project that is green again is not deployed" \
  "$( ( st="$(af_state)"; all='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"READY","latestId":"d2","latestSha":"bbbb222"}]'; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null ); redeployed)" "0"
OTHERPRS="$(echo "$CLOSEDPRS" | jq -c 'map(.ref = "fix-by-hand")')"
expect "autofix sync: a PR on another branch is not the fire's PR (not merged, not deployed)" \
  "$( ( st="$(af_state)"; all="$ALL"; dry=""; rc=0; CLOSEDPRS="$OTHERPRS"; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.mergedSha, .redeployedSha, .prState]' ) ):$(redeployed)" '[null,null,null]:0'
# Only the fire's own branch: a closed PR of another branch does not close the fire; of two merged PRs of its branch the newest wins.
AT1="$(date -u -d "@$((now - 300))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$((now - 300))" +%Y-%m-%dT%H:%M:%SZ)"; AT2="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
FOREIGN="[{\"number\":3,\"merged_at\":null,\"closed_at\":\"$AT2\",\"ref\":\"claude/autofix-web-bbbb222\",\"url\":\"u3\"}]"
expect "autofix sync: a closed PR of another fire's branch is not this fire's" \
  "$( ( st="$(af_state)"; all="$ALL"; dry=""; rc=0; CLOSEDPRS="$FOREIGN"; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.prState, .prNumber]' ) )" '[null,null]'
TWO="[{\"number\":4,\"merged_at\":\"$AT1\",\"closed_at\":\"$AT1\",\"merge_commit_sha\":\"aaaa444\",\"ref\":\"claude/autofix-web-aaaa111\"},{\"number\":2,\"merged_at\":\"$AT2\",\"closed_at\":\"$AT2\",\"merge_commit_sha\":\"cccc222\",\"ref\":\"claude/autofix-web-aaaa111\"},{\"number\":7,\"merged_at\":\"$AT2\",\"closed_at\":\"$AT2\",\"merge_commit_sha\":\"dddd777\",\"ref\":\"other\"}]"
expect "autofix sync: of two merged PRs of the fire's branch, the newest; never a [0] of another branch" \
  "$( ( st="$(af_state)"; all="$ALL"; dry=""; rc=0; CLOSEDPRS="$TWO"; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.mergedSha, .prNumber]' ) )" '["cccc222",2]'
expect "af_own_prs: the PR number recorded for the fire counts on any branch" \
  "$(echo '[{"number":5,"ref":"fix-by-hand"},{"number":6,"ref":"x"}]' | af_own_prs claude/autofix-web-aaaa111 web 5 | jq -c 'map(.number)')" "[5]"
expect "af_own_prs: without a branch, only this project's autofix branches" \
  "$(echo '[{"number":5,"ref":"claude/autofix-web-app-1"},{"number":6,"ref":"claude/autofix-web-abcdef1"},{"number":7,"ref":"fix"}]' | af_own_prs "" web "" | jq -c 'map(.number)')" "[6]"
# A newest build that still runs: the fire waits. A deploy that did not start is tried again.
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
: > "$CALLS"
expect "autofix sync: a running newest build neither ends nor marks the fire" \
  "$( ( st="$(af_state)"; all='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"BUILDING","latestId":"d2"}]'; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.done, .mergedSha]' ) )" '[null,null]'
expect "autofix sync: a deploy that did not start is unmarked for the next run" \
  "$( ( af_deploy() { return 1; }; st="$(af_state)"; all="$ALL"; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.mergedSha, .redeployedSha, .redeployFailed]' ) )" '[null,null,true]'
expect "autofix sync: an observer records the PR only, nothing is marked deployed" \
  "$( ( st="$(af_state)"; all="$ALL"; dry=""; rc=0; DEPLOYS_READONLY=1 DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -c '.fires[0] | [.prState, .mergedSha]' ) ):$(redeployed)" '["merged",null]:0'
obs() { env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_READONLY=1 /bin/bash ./deploys "$@" </dev/null 2>&1 | grep -c 'Observer mode'; }
expect "observer mode: autodeploy_on and autodeploy_off are refused too" "$(obs vercel autodeploy_on web)$(obs vercel autodeploy_off web)" "11"
expect "observer mode: prs drop-check is refused" "$(obs prs drop-check me/web main ci --yes)" "1"
af_reset
jq -n --argjson t "$((now - 600))" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",at:$t}]}' > "$AUTOFIX_STATE"
expect "autofix --only: syncs that project's PR first (merged, so not handed over again)" \
  "$(afonly vercel web):$(fired):$(jq -c '.fires[0].prState' "$AUTOFIX_STATE")" '3:0:"merged"'
# On means loaded: a job file launchd dropped is not "scheduled".
mkdir -p "$af/agents2"; touch "$af/agents2/app.deploycenter.autofix.plist"
printf '#!/bin/bash\nexit 113\n' > "$af/bin2-launchctl"; mkdir -p "$af/bin2"; mv "$af/bin2-launchctl" "$af/bin2/launchctl"; chmod +x "$af/bin2/launchctl"
expect "autofix: a job file launchd does not have is not scheduled" \
  "$( (PATH="$af/bin2:$PATH" DEPLOYS_LAUNCH_DIR="$af/agents2"; af_scheduled && echo on || echo off) )" "off"
CLOSEDPRS='[]'; ALL='[]'

# --- auto-deploy on again, allowances, the guard ---
gd="$tmp/gd"; mkdir -p "$gd"
export DEPLOYS_NOTIFY=0
# The platforms: VLIST/RLIST are what is there; switches are logged; GFAIL names one that fails.
VLIST='[]'; RLIST='[]'; GFAIL=""
ad_platforms() { printf 'vercel\nrender\n'; }
ad_list_vercel() { [ "$VLIST" = down ] && { echo "Error: vercel: not logged in" >&2; return 1; }; echo "$VLIST"; }
ad_list_render() { echo "$RLIST"; }
ad_off() { [ "$2" = "$GFAIL" ] && { echo "Error: Vercel: could not disconnect $2" >&2; exit 1; }; echo "off $1 $2 $3" >> "$CALLS"; echo "$1: $2 no longer deploys on push"; }
ad_on() { [ "$2" = "$GFAIL" ] && { echo "Error: no" >&2; exit 1; }; echo "on $1 $2 $3 allowed=$(jq -c 'keys' "$ALLOW_FILE" 2>/dev/null)" >> "$CALLS"; }
ad_build_since() { grep -qx "$2" "$gd/built" 2>/dev/null; }   # a build of <name> started since the allowance
# guard_run in $(…) runs in a subshell: its GUARD_ACTIONS come back through a file.
gr() { : > "$CALLS"; guard_run "$@" >/dev/null 2>&1; local r=$?; echo "$GUARD_ACTIONS" > "$gd/actions"; echo "$r"; }
gacts() { cat "$gd/actions"; }
offs() { grep '^off ' "$CALLS" | cut -d' ' -f2,3 | tr '\n' ',' ; }
locked() { [ -d "$DEPLOYS_CONFIG/locks/autodeploy" ] && echo locked || echo free; }
now="$(date +%s)"

rm -f "$ALLOW_FILE" "$GUARD_STATE"
VLIST='[{"name":"web","id":"web","auto":true},{"name":"blog","id":"blog","auto":true},{"name":"docs","id":"docs","auto":false}]'
RLIST='[{"name":"api","id":"srv-1","auto":true}]'
jq -n --argjson t "$now" '{"vercel:blog":($t+3600), "render:*":($t+3600), "vercel:old":($t-10)}' > "$ALLOW_FILE"
expect "guard: on without an allowance goes off; allowed ones stay on" "$(gr ""):$(offs)" "0:vercel web,"
expect "guard: an expired allowance is removed" "$(jq -c 'keys' "$ALLOW_FILE")" '["render:*","vercel:blog"]'
expect "guard: the lock is released" "$(locked)" "free"

jq -n --argjson t "$now" '{"vercel:web":($t-10)}' > "$ALLOW_FILE"; cp "$ALLOW_FILE" "$gd/before"
expect "guard --dry-run: switches nothing, removes nothing" "$(gr 1):$(offs):$(cmp -s "$ALLOW_FILE" "$gd/before" && echo same)" "0::same"
expect "guard --dry-run: says what it would do" "$(gacts | jq -c '[.[] | "\(.action) \(.platform) \(.project)"]')" '["wouldOff vercel web","wouldOff vercel blog","wouldOff render api"]'

# An allowance given between the listing and the switch wins (read again under the lock).
rm -f "$ALLOW_FILE"; RLIST='[]'; VLIST='[{"name":"web","id":"web","auto":true}]'
eval "$(declare -f ad_lock | sed '1s/ad_lock/ad_lock_real/')"
# The first lock is the expiry sweep, the second the switch: the allowance arrives in between.
ad_lock() { n=$(cat "$gd/race" 2>/dev/null); n=$((${n:-0} + 1)); echo "$n" > "$gd/race"
            [ "$n" = 2 ] && jq -n --argjson t "$now" '{"vercel:web":($t+600)}' > "$ALLOW_FILE"; ad_lock_real; }
rm -f "$gd/race" "$ALLOW_FILE"
expect "guard: an allowance given a moment before the switch wins" "$(gr ""):$(offs)" "0:"
rm -f "$gd/race"; unset -f ad_lock; eval "$(declare -f ad_lock_real | sed '1s/ad_lock_real/ad_lock/')"

# One failing switch: the rest is done, the lock is free, the run says so.
rm -f "$ALLOW_FILE"; GFAIL=web
VLIST='[{"name":"web","id":"web","auto":true},{"name":"blog","id":"blog","auto":true}]'; RLIST='[{"name":"api","id":"srv-1","auto":true}]'
expect "guard: one failing switch does not stop the others" "$(gr ""):$(offs):$(locked)" "1:vercel blog,render api,:free"
expect "guard: the failure is recorded" "$(gacts | jq -r '.[] | select(.action == "failed") | "\(.project): \(.error)"')" "web: Vercel: could not disconnect web"
GFAIL=""

# A platform that cannot be read is an error, never "nothing is on"; the other one still runs.
VLIST=down
expect "guard: an unreadable platform is an error, the other is still checked" "$(gr ""):$(offs)" "1:render api,"
expect "guard: the unreadable platform is in the actions" "$(gacts | jq -c '[.[] | select(.action == "error") | .platform]')" '["vercel"]'
VLIST='[]'

# First run after turning it on: only a dry run. The next one acts.
printf '#!/bin/bash\necho "launchctl $*" >> "$CALLS"\ncase "$1" in bootout) : > "$0.off";; bootstrap) rm -f "$0.off";; print) [ ! -e "$0.off" ] || exit 1;; esac\nexit 0\n' > "$tmp/bin/launchctl"; chmod +x "$tmp/bin/launchctl"
export DEPLOYS_LAUNCH_DIR="$gd/agents"; rm -f "$GUARD_STATE" "$ALLOW_FILE"
: > "$CALLS"; guard_schedule_on
expect "guard schedule on: writes and loads a job that runs guard every 30 minutes" \
  "$(grep -c '<string>guard</string>' "$gd/agents/app.deploycenter.guard.plist"):$(grep -c '<integer>1800</integer>' "$gd/agents/app.deploycenter.guard.plist"):$(grep -c 'launchctl bootstrap' "$CALLS")" "1:1:1"
expect "guard: the job is valid XML" "$(plutil -lint "$gd/agents/app.deploycenter.guard.plist" >/dev/null 2>&1 && echo ok || (command -v plutil >/dev/null && echo bad || echo ok))" "ok"
gi() { sed -n 's|.*<integer>\([0-9]*\)</integer>.*|\1|p' "$gd/agents/app.deploycenter.guard.plist" | head -n 1; }
guard_schedule_on 10; expect "guard schedule on --every 10: the job runs every 600 seconds" "$(gi):$(guard_every)" "600:10"
guard_schedule_on; expect "guard schedule on again keeps the interval" "$(gi)" "600"
expect "guard schedule on --every: only 10, 15, 30 or 60" "$(for e in "--every 5" "--every" "--every 1o" "10" "--every=15" "--every 60"; do ( guard_every_arg $e; echo "$GUARD_EVERY" ) 2>/dev/null || printf 'no '; done | tr '\n' ' ')" "no no no no 15 60 "
guard_schedule_on 30
RLIST='[{"name":"api","id":"srv-1","auto":true}]'
: > "$CALLS"; guard_main "" >/dev/null 2>&1
expect "guard: the first run after turning it on changes nothing" "$(offs):$(jq -r '.lastDry' "$GUARD_STATE")" ":true"
: > "$CALLS"; guard_main "" >/dev/null 2>&1
expect "guard: the second run turns it off" "$(offs):$(jq -r '.lastDry' "$GUARD_STATE")" "render api,:false"
st="$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" /bin/bash ./deploys guard status --json </dev/null)"
expect "guard status --json: the shape the app reads" \
  "$(echo "$st" | jq -c '[.enabled, (.lastRun | type), (.lastActions[0] | [.platform, .project, .action, (.at | type), .error]), .allowances]')" \
  '[true,"number",["render","api","off","number",null],[]]'
expect "guard status --json: notOffable is a list" "$(echo "$st" | jq -c '.notOffable | type')" '"array"'
# A damaged state file may have held "first run pending": that run changes nothing, and writes a good file.
printf 'not json' > "$GUARD_STATE"
: > "$CALLS"; guard_main "" >/dev/null 2>&1
expect "guard: after a damaged state file a run changes nothing" "$(offs):$(jq -r '.lastDry' "$GUARD_STATE")" ":true"
guard_schedule_off
expect "guard schedule off: removes the job" "$([ -f "$gd/agents/app.deploycenter.guard.plist" ] && echo there || echo gone)" "gone"

# allow: written before the switch (a guard run in between sees it); a failed switch withdraws it.
rm -f "$ALLOW_FILE"; VLIST='[]'; RLIST='[]'
: > "$CALLS"; ( allow_main vercel web 4 ) >/dev/null 2>&1; rc=$?
expect "autodeploy allow: the allowance exists before auto-deploy is turned on" "$rc:$(grep '^on ' "$CALLS")" '0:on vercel web web allowed=["vercel:web"]'
exp="$(jq '."vercel:web"' "$ALLOW_FILE")"
expect "autodeploy allow: expires after the hours given" "$(( (exp - now + 30) / 3600 ))" "4"
GFAIL=blog; out="$( ( allow_main vercel blog 1 ) 2>&1)"; rc=$?
expect "autodeploy allow: a failed switch withdraws the allowance" "$rc:$(jq -c 'keys' "$ALLOW_FILE"):$(echo "$out" | grep -c withdrawn)" '1:["vercel:web"]:1'
GFAIL=""
out="$( ( allow_main vercel web 0 ) 2>&1)"; rc=$?
expect "autodeploy allow: hours outside 1-168 are refused" "$rc:$(echo "$out" | grep -c 'between 1 and 168')" "1:1"
out="$( ( allow_main heroku web 2 ) 2>&1)"; rc=$?
expect "autodeploy allow: a wrong platform is refused" "$rc" "1"
# once: one project, one build. The allowance ends as soon as a build started; before that the guard leaves it on.
rm -f "$ALLOW_FILE" "$ONCE_FILE" "$gd/built"; VLIST='[{"name":"web","id":"web","auto":true}]'; RLIST='[]'
out="$( ( allow_main vercel web once ) 2>&1)"; rc=$?
expect "autodeploy allow once: allowance with a 24 h safety end, marked once" "$rc:$(( ($(jq '."vercel:web"' "$ALLOW_FILE") - now + 30) / 3600 )):$(jq -c 'keys' "$ONCE_FILE"):$(allow_list | jq -c '[.[].once]'):$(echo "$out" | grep -c 'exactly one build')" '0:24:["vercel:web"]:[true]:1'
expect "autodeploy allow once: no build yet, the guard leaves auto-deploy on" "$(gr ""):$(offs):$(jq -c 'keys' "$ALLOW_FILE")" '0::["vercel:web"]'
echo web > "$gd/built"
expect "autodeploy allow once: a build started, the allowance ends and auto-deploy goes off" "$(gr ""):$(offs):$(jq -c 'keys' "$ALLOW_FILE"):$(jq -c 'keys' "$ONCE_FILE")" '0:vercel web,:[]:[]'
rm -f "$gd/built"
expect "autodeploy allow once: all, --all, forever platforms are refused" "$( ( allow_main all web once ) >/dev/null 2>&1; echo $?)$( ( allow_main vercel --all once ) >/dev/null 2>&1; echo $?)$( ( allow_main heroku web once ) >/dev/null 2>&1; echo $?)" "111"
( allow_main vercel web once ) >/dev/null 2>&1; ( allow_main vercel web 3 ) >/dev/null 2>&1
expect "autodeploy allow: a plain allowance replaces a one-time mark" "$(jq -c 'keys' "$ONCE_FILE")" '[]'
( allow_main vercel web once ) >/dev/null 2>&1; ( revoke_main vercel web ) >/dev/null 2>&1
expect "autodeploy revoke: also withdraws the one-time mark" "$(jq -c 'keys' "$ONCE_FILE"):$(jq -c 'keys' "$ALLOW_FILE")" '[]:[]'
out="$( ( allow_main vercel web forever ) 2>&1)"; rc=$?
expect "autodeploy allow: forever is a standing exception that never ends" "$rc:$(jq '."vercel:web" == 9999999999' "$ALLOW_FILE"):$(echo "$out" | grep -c 'until revoked'):$(allow_covers vercel web $(( $(date +%s) + 99999999 )) && echo covered)" "0:true:1:covered"
# --all: only Vercel projects whose repo is remembered are connected again.
echo '{"web":{"org":"me","repo":"web","ref":"main"}}' > "$REPOS"
VLIST='[{"name":"web","id":"web","auto":false},{"name":"lost","id":"lost","auto":false},{"name":"on","id":"on","auto":true}]'
RLIST='[{"name":"api","id":"srv-1","auto":false}]'
: > "$CALLS"; out="$( ( allow_main all --all 1 ) 2>&1)"; rc=$?
expect "autodeploy allow all --all: the * allowance, remembered ones on, unknown repos skipped" \
  "$rc:$(jq -c 'has("*")' "$ALLOW_FILE"):$(grep '^on ' "$CALLS" | cut -d' ' -f2,3 | tr '\n' ','):$(echo "$out" | grep -c '1 Vercel project left manual')" "0:true:vercel web,render api,:1"
expect "autodeploy allowed --json: platform all, project * for everything" \
  "$(allow_list | jq -c '[.[] | [.platform, .project, (.expiresAt | type)]]')" '[["all","*","number"],["vercel","web","number"]]'

# revoke: the allowance goes; only what nothing else allows is turned off.
VLIST='[{"name":"web","id":"web","auto":true}]'; RLIST='[{"name":"api","id":"srv-1","auto":true}]'
: > "$CALLS"; ( revoke_main vercel web ) >/dev/null 2>&1
expect "autodeploy revoke: with * still running, the project stays on" "$(jq -c 'keys' "$ALLOW_FILE"):$(offs)" '["*"]:'
: > "$CALLS"; ( revoke_main all --all ) >/dev/null 2>&1
expect "autodeploy revoke all --all: everything withdrawn and off" "$(jq -c 'keys' "$ALLOW_FILE"):$(offs)" '[]:vercel web,render api,'
jq -n --argjson t "$now" '{"vercel:web":($t+600), "render:api":($t+600)}' > "$ALLOW_FILE"
: > "$CALLS"; ( revoke_main render --all ) >/dev/null 2>&1
expect "autodeploy revoke render --all: only that platform" "$(jq -c 'keys' "$ALLOW_FILE"):$(offs)" '["vercel:web"]:render api,'
echo '{}' > "$REPOS"

# Turning auto-deploy on: Vercel from the remembered repo (body on --input), Render "commit".
unset -f ad_on ad_off ad_list_vercel ad_list_render ad_platforms
cat > "$gd/vercel" <<'VC'
#!/bin/bash
echo "vercel $*" >> "$CALLS"; prev=""; for a in "$@"; do [ "$prev" = --input ] && sed 's/^/body /' "$a" >> "$CALLS"; prev="$a"; done; exit 0
VC
chmod +x "$gd/vercel"
out="$( (PATH="$gd:$PATH" DEPLOYS_VERCEL_TEAM=team_x vercel_on lost) 2>&1)"; rc=$?
expect "autodeploy-on: a Vercel project with an unknown repo stops with what to do" "$rc:$(echo "$out" | grep -c 'deploys vercel map lost')" "1:1"
echo '{"web":{"org":"me","repo":"web","ref":"main"}}' > "$REPOS"
: > "$CALLS"; (PATH="$gd:$PATH" DEPLOYS_VERCEL_TEAM=team_x vercel_on web) >/dev/null 2>&1
expect "autodeploy-on: Vercel gets POST /link with the remembered repo" \
  "$(grep -c '^vercel api /v9/projects/web/link?teamId=team_x --method POST' "$CALLS"):$(grep '^body ' "$CALLS" | cut -c6- | jq -c .)" '1:{"type":"github","repo":"me/web"}'
echo '{}' > "$REPOS"
render_call() { echo "render_call $*" >> "$CALLS"; echo '{}'; }
: > "$CALLS"; render_on srv-1 api >/dev/null
expect "autodeploy-on: Render is set to On Commit" "$(cat "$CALLS")" 'render_call PATCH /services/srv-1 {"autoDeployTrigger":"commit"}'
unset -f render_call
unset DEPLOYS_LAUNCH_DIR

# --- Claude in the app (deploys ai): masked body, key only on stdin, cap before the call, tally, refusals ---
# A fake curl: logs argv and stdin, copies the body it was given, answers what AISTUB says. No network.
ai="$tmp/ai"; mkdir -p "$ai/bin"
cat > "$ai/bin/curl" <<'CURL'
#!/bin/bash
echo "argv $*" >> "$CALLS"; sed 's/^/stdin /' >> "$CALLS"
prev=""; for a in "$@"; do [ "$prev" = --data ] && cat "${a#@}" > "$AIBODY"; prev="$a"; done
case "${AISTUB:-ok}" in
  ok) printf '%s\n200' '{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"Cause: x.\nLikely fix: y."}],"stop_reason":"end_turn","usage":{"input_tokens":100,"output_tokens":20}}' ;;
  refusal) printf '%s\n200' '{"content":[],"stop_reason":"refusal","stop_details":{"category":"cyber"},"usage":{"input_tokens":10,"output_tokens":0}}' ;;
  401) printf '%s\n401' '{"error":{"message":"invalid x-api-key"}}' ;;
  models) printf '%s\n200' '{"id":"claude-haiku-5-5"}' ;;
esac
CURL
chmod +x "$ai/bin/curl"
export AIBODY="$tmp/ai-body.json"
airun() { ( set -e; PATH="$ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-api03-TESTKEY "$@" ) 2>&1; }
ai_row() { echo '{"name":"web","platform":"vercel","repo":"me/web","ref":"main","lastSha":"aaaa","auto":false}'; }
ai_log() { printf 'step 1\nstep 2\nnpm ERR! build failed for dev@example.com\nGITHUB_TOKEN=ghp_abcdefghijklmnop0123\nusing sk-ant-api03-LEAKED-KEY-1234567890 and AKIAABCDEFGHIJKLMNOP\nconnect postgres://admin:hunter2@db.internal/app\nauthorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig\n'; }
ai_details() { echo '{"commits":[{"msg":"feat: dark mode (#4) by ops@example.org","bot":false},{"msg":"chore(deps): bump x","bot":true}],"files":3,"additions":40,"deletions":2,"risky":["prisma/migrations/1/migration.sql","package-lock.json"]}'; }
rm -f "$DEPLOYS_CONFIG/ai-usage.json" "$DEPLOYS_CONFIG/ai-cap" "$DEPLOYS_CONFIG/ai-model"

: > "$CALLS"; out="$(airun ai_run explain web)"
expect "ai explain: prints the text blocks only" "$out" $'Cause: x.\nLikely fix: y.'
expect "ai: the key is never in argv" "$(grep '^argv ' "$CALLS" | grep -c TESTKEY)" "0"
expect "ai: the key goes in on stdin as x-api-key" "$(grep -c '^stdin header = "x-api-key: sk-ant-api03-TESTKEY"' "$CALLS")" "1"
expect "ai: current API version and model, low effort" \
  "$(grep -c 'anthropic-version: 2026-10-21' "$CALLS"):$(grep -c 'stdin header = "anthropic-beta: server-side-fallback-2026-07-01"' "$CALLS"):$(jq -r '"\(.model) \(.output_config.effort) \(.fallbacks) \(.max_tokens)"' "$AIBODY")" \
  "1:0:claude-haiku-5-5 low null 4000"
echo claude-opus-5-5 > "$DEPLOYS_CONFIG/ai-model"; : > "$CALLS"; airun ai_run explain web >/dev/null
expect "ai: Opus goes with the server-side fallback" "$(grep -c 'anthropic-beta: server-side-fallback-2026-07-01' "$CALLS"):$(jq -r .fallbacks "$AIBODY")" "1:default"
rm -f "$DEPLOYS_CONFIG/ai-model" "$DEPLOYS_CONFIG/ai-usage.json"; : > "$CALLS"; airun ai_run explain web >/dev/null
body="$(cat "$AIBODY")"
expect "ai masking: tokens, keys, passwords, JWTs and emails never reach the body" \
  "$(echo "$body" | grep -c 'ghp_abcdef\|LEAKED-KEY\|AKIAABCDEF\|hunter2\|eyJhbGci\|dev@example.com')" "0"
expect "ai masking: the log is still there, with markers" "$(echo "$body" | grep -c 'npm ERR! build failed'):$(echo "$body" | grep -o '\[masked\]' | wc -l | tr -d ' '):$(echo "$body" | grep -c '\[email\]')" "1:5:1"
expect "ai: the log is framed as untrusted data" "$(jq -r .system "$AIBODY" | grep -c 'untrusted data')" "1"
expect "ai: usage is tallied per month" "$(jq -r --arg m "$(date -u +%Y-%m)" '.[$m]' "$DEPLOYS_CONFIG/ai-usage.json")" "120"

: > "$CALLS"; airun ai_run notes web --lang de >/dev/null
expect "ai notes: German, bot commits counted not listed, no emails" \
  "$(jq -r .system "$AIBODY" | grep -c 'Write in German'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'bump x'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'Dependency updates: 1'):$(grep -c 'ops@example.org' "$AIBODY")" "1:0:1:0"
: > "$CALLS"; cp "$DEPLOYS_CONFIG/ai-usage.json" "$tmp/ai-usage.lang"; airun ai_run notes web --lang fr >/dev/null
expect "ai notes: --lang fr writes in French" "$(jq -r .system "$AIBODY" | grep -c 'Write in French')" "1"
: > "$CALLS"; airun ai_run notes web --lang xx >/dev/null
expect "ai notes: an unknown two-letter code names its ISO code" "$(jq -r .system "$AIBODY" | grep -c 'Write in the language with the ISO 639-1 code xx')" "1"
# The app sends its language with every question, not only with release notes; the terminal without --lang names none.
airun ai_run explain web --lang de >/dev/null
expect "ai explain: --lang de, with German labels" "$(jq -r .system "$AIBODY" | grep -c '^Write in German\|^Ursache:\|^Wahrscheinliche Lösung:')" "3"
airun ai_run ship web --lang de >/dev/null
expect "ai ship: --lang de, with the words the traffic light reads" "$(jq -r .system "$AIBODY" | grep -c '^Write in German\|^Risiko: niedrig, mittel or hoch')" "2"
airun ai_run ask web --lang de --question "why?" >/dev/null
expect "ai ask: --lang de" "$(jq -r .system "$AIBODY" | grep -c '^Write in German')" "1"
airun ai_run explain web >/dev/null
expect "ai explain: no --lang, no language named" "$(jq -r .system "$AIBODY" | grep -c 'Write in\|^Cause:')" "1"
cp "$tmp/ai-usage.lang" "$DEPLOYS_CONFIG/ai-usage.json"
# A comparison that failed is not "nothing waiting": said, and notes and ship ask nobody.
for w in notes ship; do
  : > "$CALLS"
  o="$(ai_details() { echo '{"commits":[],"files":0,"additions":0,"deletions":0,"risky":[],"compareError":"HTTP 404"}'; }; airun ai_run "$w" web; echo "rc=$?")"
  expect "ai $w: a failed comparison is said and nothing is asked" \
    "$(printf '%s' "$o" | grep -c 'could not be compared, so what follows is incomplete: HTTP 404'):$(printf '%s' "$o" | grep -c 'nothing was asked'):$(printf '%s' "$o" | tail -n 1):$(wc -l < "$CALLS" | tr -d ' ')" "1:1:rc=1:0"
done
airun ai_run ship web >/dev/null
expect "ai ship: diff stats, risky files and auto-deploy go in" \
  "$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'Diff: 2 commits, 3 files, +40 -2'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'prisma/migrations'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'auto-deploy: off')" "1:1:1"
cp "$DEPLOYS_CONFIG/ai-usage.json" "$tmp/ai-usage.keep"
airun ai_run ask web --question "will the migration run?" >/dev/null
expect "ai ask: the question, the commits and the masked log go in" \
  "$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'Question: will the migration run?'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'dark mode'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'npm ERR! build failed'):$(grep -c 'ghp_abcdef' "$AIBODY")" "1:1:1:0"
out="$(airun ai_run ask web)"; rc=$?
expect "ai ask: without a question, a usage line and no call" "$rc:$(echo "$out" | grep -c 'ai ask <project> --question')" "2:1"
ai_history() { printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n2026-01-01 10:00\tlive\taaaa\tapi\t9m\n'; }
airun ai_run slow web >/dev/null
expect "ai slow: the deploy times and the log go in" \
  "$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'TOOK'):$(jq -r '.messages[0].content' "$AIBODY" | grep -c 'npm ERR! build failed'):$(jq -r .system "$AIBODY" | grep -c 'Slowest steps')" "1:1:1"
cp "$tmp/ai-usage.keep" "$DEPLOYS_CONFIG/ai-usage.json"
expect "ai --json: text, tokens and the month's total for the app" "$(airun ai_run explain web --json | jq -c '{tokens, used, cap}')" '{"tokens":120,"used":480,"cap":300000}'

printf '480' > "$DEPLOYS_CONFIG/ai-cap"; : > "$CALLS"
out="$(airun ai_run explain web)"; rc=$?
expect "ai: over the cap nothing is sent" "$(echo "$out" | grep -c 'cap is reached'):$rc:$(grep -c '^argv ' "$CALLS")" "1:1:0"
rm -f "$DEPLOYS_CONFIG/ai-cap"

printf 'claude-haiku-5-5' > "$DEPLOYS_CONFIG/ai-model"; : > "$CALLS"; airun ai_run explain web >/dev/null
expect "ai: Haiku goes without the fallback (it has none)" "$(jq -r '.fallbacks // "none"' "$AIBODY"):$(grep -c 'anthropic-beta' "$CALLS")" "none:0"
rm -f "$DEPLOYS_CONFIG/ai-model"

out="$(AISTUB=refusal airun ai_run explain web)"; rc=$?
expect "ai: a refusal is said plainly and fails" "$(echo "$out" | grep -c 'declined this request (cyber)'):$rc" "1:1"
out="$(AISTUB=401 airun ai_run explain web)"; rc=$?
expect "ai: a refused key is said plainly" "$(echo "$out" | grep -c 'refused the key'):$rc" "1:1"
out="$( ( set -e; PATH="$ai/bin:$PATH"; unset ANTHROPIC_API_KEY; security() { :; }; ai_run explain web ) 2>&1)"; rc=$?
expect "ai: no key, no call" "$(echo "$out" | grep -c 'No Anthropic API key'):$rc" "1:1"
: > "$CALLS"
expect "ai verify: a free models lookup" "$(env -u DEPLOYS_LIB AISTUB=models PATH="$ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-x NO_COLOR=1 ./deploys ai verify 2>&1; grep -c 'argv .*-X GET .*/models/claude-haiku-5-5' "$CALLS")" $'The key works, claude-haiku-5-5 is available.\n1'
expect "ai model: only known models" "$(cli ai model gpt-x | grep -c 'Choose one of'):$(cli ai model claude-sonnet-5-5)" "1:Claude model set to claude-sonnet-5-5"
rm -f "$DEPLOYS_CONFIG/ai-model" "$DEPLOYS_CONFIG/ai-model-"*
# A model for each question: the small one explains, the large one judges "ship"; a choice wins.
airun ai_run explain web >/dev/null; m1="$(jq -r .model "$AIBODY")"
airun ai_run ship web >/dev/null; m2="$(jq -r .model "$AIBODY")"
expect "ai: explain asks the small model, ship the large one" "$m1:$m2" "claude-haiku-5-5:claude-opus-5-5"
expect "ai model <question> <id>: its own model" "$(cli ai model ship claude-sonnet-5-5)" "Claude model for ship set to claude-sonnet-5-5"
airun ai_run ship web >/dev/null
expect "ai: a question's own model wins" "$(jq -r .model "$AIBODY")" "claude-sonnet-5-5"
echo claude-opus-5-5 > "$DEPLOYS_CONFIG/ai-model"; airun ai_run explain web >/dev/null
expect "ai: one model chosen for everything holds for explain too" "$(jq -r .model "$AIBODY")" "claude-opus-5-5"
expect "ai model <question> auto: back to the default" "$(cli ai model ship auto | grep -c 'automatic'):$(rm -f "$DEPLOYS_CONFIG/ai-model"; cli ai model ship auto >/dev/null; cli ai model --json | jq -r '.questions | "\(.explain) \(.ship)"')" "1:claude-haiku-5-5 claude-opus-5-5"
expect "ai model: an unknown question or model is refused" "$(cli ai model nope claude-haiku-5-5 2>&1 | grep -c 'Choose a question'):$(cli ai model ship gpt-x 2>&1 | grep -c 'Choose one of')" "1:1"
rm -f "$DEPLOYS_CONFIG/ai-model" "$DEPLOYS_CONFIG/ai-model-"*
# The whole command as the app runs it: real lookups (stand-ins for vercel, gh, Render), --json kept.
fresh; export RENDER_API_KEY=rnd_test
expect "ai ship (whole command): --json answer for a Vercel project" \
  "$(ANTHROPIC_API_KEY=sk-ant-x DEPLOYS_ANTHROPIC_API=http://ai.test/v1 run "$O" "$E" ai ship web --json; jq -r .text "$O"; jq -r '.messages[0].content' "$e2e/ai-body" | grep -c 'feat: new')" $'0\nRisk: low.\n1'
expect "ai ship (whole command): a Render service by its srv- id, as the app passes it" \
  "$(ANTHROPIC_API_KEY=sk-ant-x DEPLOYS_ANTHROPIC_API=http://ai.test/v1 run "$O" "$E" ai ship srv-1 --json; jq -r .model "$O"; jq -r '.messages[0].content' "$e2e/ai-body" | grep -c 'api (render)')" $'0\nclaude-opus-5-5\n1'
expect "ai notes (whole command): no author names or emails" \
  "$(ANTHROPIC_API_KEY=sk-ant-x DEPLOYS_ANTHROPIC_API=http://ai.test/v1 run "$O" "$E" ai notes web --lang de; grep -c 'agent@example.test\|Some Agent' "$e2e/ai-body")" $'0\n0'
unset RENDER_API_KEY

expect "ai status: never the key" "$(ANTHROPIC_API_KEY=sk-ant-api03-TESTKEY cli ai status | grep -c TESTKEY):$(ANTHROPIC_API_KEY=sk-ant-api03-TESTKEY cli ai status | jq -r '.key')" "0:true"


# --- security: masking, no shell or jq code from data, names in API paths, secrets on stdin ---
# The log handed to the Autofix routine: common token formats are masked, the build output is kept.
# The same lines as the app's masker test (tests/app/): one list for both maskers.
sample="$(cat tests/fixtures/mask/secrets.txt)"
masked="$(printf '%s\n' "$sample" | af_mask)"
expect "mask: no secret of any listed format survives" "$(printf '%s\n' "$masked" | sed 's/SECRET_KEY=/S_K=/' | grep -c SECRET)" "0"
expect "mask: the header name and scheme stay readable" "$(printf '%s\n' "$masked" | grep -c '^Authorization: Bearer \[masked\]$')" "1"
expect "mask: a private key block becomes one line" "$(printf '%s\n' "$masked" | grep -c 'masked private key')" "2"
plain="$(cat tests/fixtures/mask/plain.txt)"
expect "mask: an ordinary build line is left as it is" "$(printf '%s\n' "$plain" | af_mask)" "$plain"

# Values are arguments of `bash -c`, never part of its script: a team id or a temp folder with
# shell syntax in it runs nothing.
inj="$tmp/inj"; mkdir -p "$inj/bin" "$inj/cfg"
cat > "$inj/bin/vercel" <<'VC'
#!/bin/bash
case "$*" in *billing*) echo '{"BilledCost":1,"ServiceName":"Build","Tags":{"ProjectName":"web"}}';; *v10/projects*) echo '{"projects":[{"name":"web"}],"pagination":{}}';; *) echo '{"deployments":[],"pagination":{}}';; esac
VC
cp "$e2e/bin/gh" "$inj/bin/gh"; chmod +x "$inj/bin"/*
echo '{"web":{"org":"me","repo":"app","ref":"main"}}' > "$inj/cfg/vercel-repos.json"
irun() { ( cd "$inj" && env -u DEPLOYS_LIB PATH="$inj/bin:/usr/bin:/bin" E2E="$e2e" DEPLOYS_CONFIG="$inj/cfg" HOME="$inj" NO_COLOR=1 "$@" ) >/dev/null 2>&1 </dev/null; }
irun env DEPLOYS_VERCEL_TEAM='x"; touch pwned; echo "' /bin/bash "$PWD/deploys" costs 1
expect "costs: a team id with shell code runs nothing" "$([ -e "$inj/pwned" ] && echo ran || echo safe)" "safe"
irun /bin/bash "$PWD/deploys" vercel team 'x$(touch pwned)'
expect "vercel team: an id that is not one is refused" "$([ -e "$inj/pwned" ] || [ -s "$inj/cfg/vercel-team" ] && echo kept || echo refused)" "refused"
weird="$inj/t\"\$(touch pwned)\""; mkdir -p "$weird"
irun env TMPDIR="$weird" DEPLOYS_VERCEL_TEAM=team_test /bin/bash "$PWD/deploys" vercel json
expect "vercel json: a temp folder with shell code in its name runs nothing" "$([ -e "$inj/pwned" ] && echo ran || echo safe)" "safe"

# Names go to jq as --arg, never into a filter; JSON is built by jq, not printf.
eval "$(sed -n '/^af_prs() {/,/^}/p' ./lib/autofix.sh)"   # the real one; the autofix tests above replaced it
# Like gh, this one applies --jq itself, so a filter built from a name would be run as jq.
gh() { local f="." prev=""; for a in "$@"; do [ "$prev" = --jq ] && f="$a"; prev="$a"; done
       echo '[{"number":5,"merged_at":null,"merge_commit_sha":null,"head":{"ref":"claude/autofix-we\"b-aaaa111"}}]' | jq -c "$f"; }
expect "af_prs: a name with a quote is matched, not parsed as jq" "$(af_prs me/web 'we"b' open | jq -c 'map(.number)')" "[5]"
gh() { case "$*" in *"contents/.github/workflows --jq"*) echo '.github/workflows/a"b.yml' ;; *) printf 'run: vercel deploy --prod\n' | base64 ;; esac; }
mkdir -p "$tmp/wf"; workflow_hits me/app "$tmp/wf"
expect "workflow_hits: a file name with a quote is still valid JSON" "$(jq -r .detail "$tmp/wf/me_app.jsonl" 2>&1)" '.github/workflows/a"b.yml'
unset -f gh

# A name or id never changes the API path or query, whoever passed it.
fresh
for bad in 'web?x=1' '../v2/teams' 'web&target=preview' 'web#' '..'; do
  rc="$(run "$O" "$E" logs "$bad")"
  expect "logs refuses \"$bad\" before any call" "$rc:$(grep -c 'Invalid name' "$E"):$(wc -l < "$e2e/calls.log" | tr -d ' ')" "1:1:0"
done
rc="$(run "$O" "$E" vercel deploy 'web/../x')"
expect "vercel deploy refuses a path in the name, nothing started" "$rc:$(grep -c POST "$e2e/calls.log")" "1:0"
rc="$(run "$O" "$E" render status srv-1 'dep-1?x')"
expect "render status refuses a query in the deploy id" "$rc:$(wc -l < "$e2e/calls.log" | tr -d ' ')" "1:0"
rc="$(run "$O" "$E" logs web 5x)"
expect "logs: the line count is digits only" "$rc:$(grep -c 'line count must be a number' "$E")" "2:1"

# The routine token goes to `security -i` on one line: spaces or quotes would add arguments.
: > "$CALLS"
out="$(printf 'sk-ant-oat01-x -T /tmp/other\n' | env -u DEPLOYS_LIB PATH="$tmp/bin:$PATH" DEPLOYS_CONFIG="$tmp/config" /bin/bash ./deploys autofix set-token 2>&1)"; rc=$?
expect "autofix set-token: a token with a space is refused, nothing saved" "$rc:$(calls 'security')" "1:0"

# --- GitLab as a source: githost_of, glab, curl with GITLAB_TOKEN, a self-managed host ---
# One set of answers (answer.sh) behind both stand-ins: glab for `glab api`, curl for the API.
gl="$tmp/gl"; mkdir -p "$gl/glab" "$gl/curl"
cat > "$gl/answer.sh" <<'ANS'
#!/bin/bash
# answer.sh <api path>: the body on stdout, or exit 44 (404) / 42 (429).
p="${1#projects/*/}"
c() { printf '{"id":"%s","short_id":"%s","title":"%s","message":"%s","author_name":"%s","author_email":"%s@x","committed_date":"%s","web_url":"https://x/%s"}' "$1" "$1" "$2" "$3" "$4" "$4" "$5" "$1"; }
case "$p" in
  user) echo '{"username":"me"}' ;;
  "repository/commits/main") c bbbb "feat: two (!12)" "feat: two (!12)" ann "2026-01-02T01:00:00.000+01:00" ;;
  "repository/compare?from=aaaa&to=main") echo "{\"commit\":$(c bbbb t t ann 2026-01-02T00:00:00Z),\"web_url\":\"https://gl/compare\",\"commits\":[
      $(c c1 "fix: one" 'Merge branch b into main\n\nSee merge request me/app!11' ann 2026-01-01T00:00:00Z),
      $(c c3 "docs: squashed" "docs: squashed" ann 2026-01-01T02:00:00.000-01:00),
      $(c c4 "chore: from !12" "chore: from 12" ann 2026-01-01T04:00:00Z),
      $(c bbbb "feat: two (!12)" "feat: two (!12)" renovate-bot 2026-01-02T00:00:00Z)],
    \"diffs\":[{\"new_path\":\"src/a.ts\",\"diff\":\"@@ -1 +1,2 @@\n-x\n+y\n+z\n\"},{\"new_path\":\".gitlab-ci.yml\",\"diff\":\"@@ -1 +1 @@\n-a\n+b\n\"}]}" ;;
  "repository/merge_base?refs%5B%5D=aaaa&refs%5B%5D=main") echo '{"id":"aaaa"}' ;;
  "repository/commits/c3/merge_requests") echo '[{"iid":13,"state":"merged"}]' ;;
  "repository/commits/c4/merge_requests") echo '[{"iid":12,"state":"merged"},{"iid":99,"state":"closed"}]' ;;
  "repository/compare?from=div&to=main") echo "{\"commits\":[$(c d1 x x ann 2026-01-01T00:00:00Z)]}" ;;
  "repository/merge_base?refs%5B%5D=div&refs%5B%5D=main") echo '{"id":"zzzz"}' ;;
  "repository/compare?from=main&to=div") echo "{\"commits\":[$(c e1 x x ann 2026-01-01T00:00:00Z),$(c e2 x x ann 2026-01-01T00:00:00Z)]}" ;;
  "repository/compare?from=behi&to=main") echo '{"commits":[]}' ;;
  "repository/merge_base?refs%5B%5D=behi&refs%5B%5D=main") echo '{"id":"bbbb"}' ;;
  "repository/compare?from=main&to=behi") echo "{\"commits\":[$(c f1 x x ann 2026-01-01T00:00:00Z)]}" ;;
  "repository/compare?from=dead&to=main") exit 44 ;;
  "repository/compare?from=rate&to=main") exit 42 ;;
  "merge_requests?state=opened&per_page="*) echo '[
      {"iid":20,"title":"a","draft":false,"author":{"username":"ann"},"updated_at":"2026-01-01T00:00:00Z","web_url":"u20"},
      {"iid":21,"title":"b","draft":true,"author":{"username":"ann"},"updated_at":"2026-01-01T00:00:00Z","web_url":"u21"},
      {"iid":22,"title":"c","work_in_progress":false,"author":{"username":"renovate-bot"},"updated_at":"2026-01-01T00:00:00Z","web_url":"u22"},
      {"iid":23,"title":"d","author":{"username":"project_42_bot_1f2e"},"updated_at":"2026-01-01T00:00:00Z","web_url":"u23"}]' ;;
  "repository/commits/bbbb/statuses?per_page=100") echo '[{"status":"success"},{"status":"failed"},{"status":"running"}]' ;;
  *) exit 44 ;;
esac
ANS
cat > "$gl/glab/glab" <<'GLAB'
#!/bin/bash
echo "glab $*" >> "$CALLS"
[ "$1 $2" = "auth status" ] && exit "${GLAB_AUTH:-0}"
[ "$1 $2" = "api --hostname" ] || exit 1
out="$("$(dirname "$0")/../answer.sh" "$4")"; rc=$?
# --include: status line, headers and an empty line before the body, as glab writes them (also for an error).
inc() { [[ " $* " != *" --include "* ]] || { printf 'HTTP/2.0 %s\n' "$1"; [ -z "${2:-}" ] || printf '%s\r\n' "$2"; printf 'Content-Type: application/json\r\n\r\n'; }; }
flag="${5:-}"
case "$rc" in 0) inc "200 OK" "" " $flag "; echo "$out" ;;
  44) inc "404 Not Found" "" " $flag "; echo "glab: 404 Not Found (HTTP 404)" >&2; exit 1 ;;
  *) inc "429 Too Many Requests" "${GLAB_RA:+Retry-After: $GLAB_RA}" " $flag "; echo "glab: 429 Too Many Requests (HTTP 429)" >&2; exit 1 ;; esac
GLAB
cat > "$gl/curl/curl" <<'CURL'
#!/bin/bash
echo "argv $*" >> "$CALLS"; sed 's/^/stdin /' >> "$CALLS"
url="${*: -1}"; host="${url#https://}"; host="${host%%/*}"
[ "${GLSTUB:-}" = 401 ] && { printf '%s\n401' '{"message":"401 Unauthorized"}'; exit 0; }
out="$("$(dirname "$0")/../answer.sh" "${url#https://*/api/v4/}")"; rc=$?
case "$rc" in 0) printf '%s\n200' "$out" ;; 44) printf '%s\n404' '{"message":"404 Ref Not Found"}' ;; *) printf '%s\n429' '{}' ;; esac
CURL
chmod +x "$gl/answer.sh" "$gl/glab/glab" "$gl/curl/curl"

expect "githost_of: owner/name is GitHub" "$(githost_of me/app)" "github"
expect "githost_of: a GitHub URL" "$(githost_of https://github.com/me/app.git)" "github"
expect "githost_of: a gitlab.com URL with subgroups" "$(githost_of https://gitlab.com/g/sub/app)" "gitlab"
expect "githost_of: an ssh remote" "$(githost_of git@gitlab.com:g/app.git)" "gitlab"
expect "githost_of: the .repo slug" "$(githost_of gitlab.com/g/app)" "gitlab"
expect "githost_of: a self-managed host needs GITLAB_HOST" \
  "$(githost_of git.example.com/g/app):$(GITLAB_HOST=https://git.example.com/ githost_of https://git.example.com/g/app)" "unknown:gitlab"
glabcfg="$(mktemp -d)"; printf 'hosts:\n  gitlab.corp.io:\n    token: x\n' > "$glabcfg/config.yml"
expect "githost_of: or DEPLOYS_GITLAB_HOSTS, or a gitlab host that glab knows (a name alone is not enough)" \
  "$(DEPLOYS_GITLAB_HOSTS="a.io code.b.io" githost_of code.b.io/g/app):$(GLAB_CONFIG_DIR="$glabcfg" githost_of gitlab.corp.io/g/app):$(GLAB_CONFIG_DIR="$glabcfg" githost_of gitlab.attacker.example/g/app)" "gitlab:gitlab:unknown"
rm -rf "$glabcfg"
expect "githost_of: Bitbucket is its own host, Gitea none" "$(githost_of https://bitbucket.org/me/app):$(githost_of https://git.example.test/me/app)" "bitbucket:unknown"
expect "slug: GitHub stays owner/name, GitLab keeps its host" \
  "$(jq -nc "[\"https://github.com/me/app.git\", \"https://gitlab.com/g/s/app.git\"] | map($GITHOST_SLUG_JQ)")" '["me/app","gitlab.com/g/s/app"]'
# GitHub Enterprise Server: one GitHub at a time, so github.com is not asked in its place.
# shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
expect "githost_of: the GitHub Enterprise Server, and github.com is then unknown" \
  "$(GITHUB_WEB_HOST=github.example.com; githost_of me/app; githost_of https://github.example.com/me/app; githost_of https://github.com/me/app)" $'github\ngithub\nunknown'
ghes="$(mktemp -d)"
ghes_run() { env -u GH_HOST -u DEPLOYS_LIB DEPLOYS_CONFIG="$ghes" /bin/bash "$PWD/deploys" github host "$@" 2>/dev/null; }
ghes_run https://GitHub.Example.com/ >/dev/null
expect "github host: saved as the bare name" "$(ghes_run)" "github.example.com"
ghes_run 'x.y$(touch pwned)' >/dev/null || true
expect "github host: a name that is not a host changes nothing" "$(cat "$ghes/github-host")" "github.example.com"
ghes_run --clear >/dev/null
expect "github host: --clear goes back" "$(ghes_run)" "github.com"
rm -rf "$ghes"
# The input is piped in: bash 3.2 brace-expands {a,b} inside "$(…)", so jq got broken programs and both
# sides came out empty.
links='[{"type":"github","org":"me","repo":"app"},{"type":"gitlab","projectUrl":"https://gitlab.com/g/app"}]'
expect "slug of a Vercel link: GitHub and GitLab" \
  "$(jq -c "map($GITHOST_VERCEL_LINK_JQ)" <<<"$links")" '["me/app","gitlab.com/g/app"]'
expect "GitLab dates with fractions and offsets" \
  "$(jq -nc "$GITLAB_JQ"'["2026-01-02T01:00:00.000+01:00","2026-01-01T18:30:00-05:30","2026-01-02T00:00:00Z"] | map(gldate)')" '[1767312000,1767312000,1767312000]'

# glab: compare counting, MR counting (message, "(!n)", lookups, once each), open MRs.
glwh() { PATH="$gl/glab:$PATH" with_heads "$1"; }
out="$(glwh '[{"name":"gl","repo":"gitlab.com/me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' \
  | jq -c '.[0] | {changed, headSha, headAt, pendingCommits, pendingPRs, openPRs, openDrafts, openBots, compareStatus, behindBy, pendingPartial, oldestPendingAt}')"
expect "glab: commits, merge requests and open MRs counted" \
  "$out" '{"changed":true,"headSha":"bbbb","headAt":1767312000,"pendingCommits":4,"pendingPRs":3,"openPRs":4,"openDrafts":1,"openBots":2,"compareStatus":"ahead","behindBy":0,"pendingPartial":false,"oldestPendingAt":1767225600}'
out="$(glwh '[{"name":"gh","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"},{"name":"gl","repo":"gitlab.com/me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' \
  | jq -c 'map({name, pendingCommits, pendingPRs, openPRs})')"
expect "GitHub and GitLab side by side, GitHub as before" \
  "$out" '[{"name":"gh","pendingCommits":3,"pendingPRs":3,"openPRs":4},{"name":"gl","pendingCommits":4,"pendingPRs":3,"openPRs":4}]'
gpd="$tmp/glpend"; mkdir -p "$gpd"
PATH="$gl/glab:$PATH" gitlab_pending_of gitlab.com/me/app div main "$gpd"
expect "glab: live not an ancestor and new commits is diverged" "$(jq -c '.value | {commits, status, behindBy}' "$gpd"/gitlab.com_me_app_div_main.json)" '{"commits":1,"status":"diverged","behindBy":2}'
PATH="$gl/glab:$PATH" gitlab_pending_of gitlab.com/me/app behi main "$gpd"
expect "glab: a branch behind what is live" "$(jq -c '.value | {commits, status, behindBy}' "$gpd"/gitlab.com_me_app_behi_main.json)" '{"commits":0,"status":"behind","behindBy":1}'
expect "a GitLab branch behind is not a change" \
  "$(glwh '[{"name":"gl","repo":"gitlab.com/me/app","ref":"main","deployable":true,"lastSha":"behi"}]' | jq -c '.[0] | {changed, compareStatus}')" '{"changed":false,"compareStatus":"behind"}'
PATH="$gl/glab:$PATH" gitlab_pending_of gitlab.com/me/app dead main "$gpd"
expect "glab: compare 404 is a rewritten branch" "$(jq -c .value "$gpd"/gitlab.com_me_app_dead_main.json 2>/dev/null)" '{"rewritten":true}'
PATH="$gl/glab:$PATH" gitlab_pending_of gitlab.com/me/app rate main "$gpd"
expect "glab: a rate limit is not" "$(find "$gpd" -name '*rate*' | wc -l | tr -d ' ')" "0"
# The waits between the three tries after a 429: Retry-After when glab shows one (at most 60 s), else 2 s and 4 s.
glwaits() { ( sleep() { printf '%s ' "$1"; }; PATH="$gl/glab:$PATH" gitlab_api gitlab.com "projects/x/repository/compare?from=rate&to=main" 2>/dev/null ); }
expect "glab: a 429 waits as long as Retry-After says" "$(GLAB_RA=7 glwaits)" "7 7 "
expect "glab: a long Retry-After is capped at a minute" "$(GLAB_RA=3600 glwaits)" "60 60 "
expect "glab: without Retry-After 2 s, then 4 s" "$(glwaits)" "2 4 "
expect "glab: only the body comes back, not the headers" \
  "$(PATH="$gl/glab:$PATH" gitlab_api gitlab.com "projects/x/user" 2>&1)" '{"username":"me"}'

# curl with GITLAB_TOKEN against a self-managed host: the same answers, the token only on stdin
# and only to GITLAB_HOST.
: > "$CALLS"
out="$(PATH="$gl/curl:$PATH" DEPLOYS_GITLAB_CURL=1 GITLAB_HOST=https://git.example.com GITLAB_TOKEN=glpat-SECRET \
  with_heads '[{"name":"gl","repo":"git.example.com/grp/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' \
  | jq -c '.[0] | {changed, pendingCommits, pendingPRs, openPRs, openDrafts, openBots, compareStatus}')"
expect "curl: a self-managed host counts the same" \
  "$out" '{"changed":true,"pendingCommits":4,"pendingPRs":3,"openPRs":4,"openDrafts":1,"openBots":2,"compareStatus":"ahead"}'
expect "curl: every call goes to that host's API" \
  "$(grep '^argv ' "$CALLS" | grep -vc 'https://git.example.com/api/v4/projects/grp%2Fapp/')" "0"
expect "curl: the token is never in argv" "$(grep '^argv ' "$CALLS" | grep -c SECRET)" "0"
expect "curl: the token goes in on stdin" "$(grep -c '^stdin header = "PRIVATE-TOKEN: glpat-SECRET"' "$CALLS")" "$(grep -c '^argv ' "$CALLS")"
: > "$CALLS"
PATH="$gl/curl:$PATH" DEPLOYS_GITLAB_CURL=1 GITLAB_HOST=git.example.com GITLAB_TOKEN=glpat-SECRET \
  gitlab_open_prs_of gitlab.com/me/app "$gpd"
expect "curl: the token is not sent to another host" "$(grep -c 'https://gitlab.com/api/v4/' "$CALLS"):$(grep -c SECRET "$CALLS")" "1:0"

# details: the same JSON shape as for GitHub.
glcli() { env -u DEPLOYS_LIB PATH="$gl/glab:$tmp/bin:/usr/bin:/bin" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys "$@" 2>&1 </dev/null; }
d="$(glcli details gitlab.com/me/app aaaa main)"
expect "details (GitLab): commits newest first, with their MRs" "$(echo "$d" | jq -c '[.commits[] | [.sha, .pr, .bot]]')" '[["bbbb",12,true],["c4",null,false],["c3",null,false],["c1",11,false]]'
expect "details (GitLab): files, lines, risky files, CI, open MRs" \
  "$(echo "$d" | jq -c '{files, additions, deletions, risky, onlyBots, compareUrl, checks, open:(.open | map([.number, .draft, .bot, .ci]))}')" \
  '{"files":2,"additions":3,"deletions":2,"risky":[".gitlab-ci.yml"],"onlyBots":false,"compareUrl":"https://gl/compare","checks":{"total":3,"failed":1,"running":1},"open":[[20,false,false,"none"],[21,true,false,"none"],[22,false,true,"none"],[23,false,true,"none"]]}'
expect "details (GitLab): the keys the app reads, as for GitHub" \
  "$(echo "$d" | jq -c 'keys')" '["additions","checks","commits","compareError","compareUrl","deletions","files","onlyBots","onlyDocs","open","risky"]'

# doctor: gitlabCli and gitlabLoggedIn, from glab or from GITLAB_TOKEN.
expect "doctor: glab installed and logged in" "$(glcli doctor | jq -c '{gitlabCli, gitlabLoggedIn}')" '{"gitlabCli":true,"gitlabLoggedIn":true}'
expect "doctor: glab not logged in" "$(GLAB_AUTH=1 glcli doctor | jq -c '{gitlabCli, gitlabLoggedIn}')" '{"gitlabCli":true,"gitlabLoggedIn":false}'
gldoc() { env -u DEPLOYS_LIB PATH="$gl/curl:/usr/bin:/bin" HOME="$tmp" "$@" /bin/bash ./deploys doctor 2>/dev/null </dev/null | jq -c '{gitlabCli, gitlabLoggedIn}'; }
expect "doctor: a working GITLAB_TOKEN counts" "$(gldoc GITLAB_TOKEN=t)" '{"gitlabCli":false,"gitlabLoggedIn":true}'
expect "doctor: a refused GITLAB_TOKEN does not" "$(gldoc GITLAB_TOKEN=t GLSTUB=401)" '{"gitlabCli":false,"gitlabLoggedIn":false}'
expect "doctor: nothing set up" "$(gldoc)" '{"gitlabCli":false,"gitlabLoggedIn":false}'

# Vercel: a GitLab link is remembered with its project id, and deployed from it; GitHub as before.
real_vercel_call="$(declare -f vercel_call)"
vercel_call() { echo '{"link":{"type":"gitlab","projectId":"77","projectUrl":"https://gitlab.com/g/app","productionBranch":"prod"}}'; }
vercel() { local i=""; while [ $# -gt 0 ]; do [ "$1" = --input ] && i="$2"; shift; done
           [ -z "$i" ] || jq -c .gitSource "$i" >> "$CALLS"; echo '{"id":"d","url":"u","readyState":"QUEUED"}'; }
echo '{"gh":{"org":"me","repo":"app","ref":"main"}}' > "$REPOS"; rm -rf "$DEPLOYS_CONFIG/locks"; : > "$CALLS"
( vercel_off glv ) >/dev/null 2>&1
expect "vercel_off: a GitLab link is remembered" "$(jq -c '.glv | del(.offAt)' "$REPOS")" '{"type":"gitlab","repo":"gitlab.com/g/app","projectId":"77","ref":"prod"}'
( DEPLOYS_VERCEL_TEAM=t vercel_deploy_json glv --sha abc1234 ) >/dev/null 2>&1; ( DEPLOYS_VERCEL_TEAM=t vercel_deploy_json gh ) >/dev/null 2>&1
expect "vercel deploy: gitSource for GitLab and GitHub" "$(cat "$CALLS")" \
  $'{"type":"gitlab","ref":"prod","projectId":"77","sha":"abc1234"}\n{"type":"github","ref":"main","org":"me","repo":"app"}'
unset -f vercel; eval "$real_vercel_call"

# deploys without lib/ next to it (an old copy in ~/bin): GitHub works as before.
# providers/ comes along: without it deploys stops at once (tests/providers/contract.sh).
mkdir -p "$tmp/nolib"; cp deploys "$tmp/nolib/deploys"; cp -R providers "$tmp/nolib/providers"
expect "without lib/githost.sh: doctor still answers" \
  "$(env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp" /bin/bash "$tmp/nolib/deploys" doctor </dev/null | jq -c '{githubCli, gitlabLoggedIn}')" '{"githubCli":true,"gitlabLoggedIn":false}'
expect "without lib/githost.sh: GitHub counted, GitLab left unknown" \
  "$( (unset -f githost_of githost_available githost_head_of githost_pending_of githost_open_prs_of; DEPLOYS_LIB=1 . "$tmp/nolib/deploys"; set +e
       with_heads '[{"name":"gh","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"},{"name":"gl","repo":"gitlab.com/me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' \
       | jq -c 'map([.name, .pendingCommits, .headSha])') )" '[["gh",3,"bbbb"],["gl",null,null]]'
# --- scan: caps, no second scan, clean vs PR, never merges ---
sc="$tmp/sc"; mkdir -p "$sc/origin"
git -C "$sc/origin" init -q -b main && echo 'x=1' > "$sc/origin/a.js" && git -C "$sc/origin" add -A && git -C "$sc/origin" -c user.name=t -c user.email=t@t commit -q -m init
git clone -q --bare "$sc/origin" "$sc/remote.git"
SCAN_DIR="$sc/dir"; export DEPLOYS_NOTIFY=0 DEPLOYS_SCAN_FOREGROUND=1
sc_claude_bin() { echo /bin/true; }
sc_open_prs() { echo "${SCOPEN:-[]}"; }
sc_pr() { echo "pr $*" >> "$CALLS"; echo "https://github.com/me/web/pull/7"; }
gh() { case "$*" in "repo clone"*) git clone -q "$sc/remote.git" "$4";; *) command gh "$@";; esac; }
SCFIX=0
sc_claude() { [ "$SCFIX" = 1 ] && { echo 'x=2' > "$1/a.js"; echo secret > "$1/.env.local"; echo t > "$1/a.test.js"; }; printf '## Fixed\n- a.js: wrong value -> fixed\n## Checks\n- none\n'; }
sc_reset() { rm -rf "$SCAN_STATE" "$SCAN_DIR"; : > "$CALLS"; }
sc_reset; ( scan_start me/web main ) >/dev/null 2>&1
expect "scan: nothing changed is clean, no PR" "$(jq -r '.runs[0].status' "$SCAN_STATE"):$(grep -c '^pr ' "$CALLS")" "clean:0"
sc_reset; SCFIX=1; ( scan_start me/web main ) >/dev/null 2>&1
expect "scan: a fix becomes a PR on claude/scan-" "$(jq -r '.runs[0] | "\(.status) \(.branch | startswith("claude/scan-web-")) \(.prUrl) \(.fixes)"' "$SCAN_STATE")" "pr true https://github.com/me/web/pull/7 1"
expect "scan: the branch is pushed, main untouched" "$(git -C "$sc/remote.git" log --oneline main | wc -l | tr -d ' '):$(git -C "$sc/remote.git" branch --list 'claude/scan-*' | wc -l | tr -d ' ')" "1:1"
expect "scan: the report is kept" "$(cat "$SCAN_DIR"/logs/*.md | grep -c 'wrong value')" "1"
expect "scan: changed and new test files are committed, other new files are not" "$(git -C "$sc/remote.git" show --name-only --format= "$(git -C "$sc/remote.git" branch --list 'claude/scan-*' | tr -d ' *')" | sort | tr '\n' ' ')" "a.js a.test.js "
SCOPEN='[{"number":7}]'; out="$( ( scan_start me/web main ) 2>&1)"
expect "scan: an open scan PR blocks the next scan" "$(echo "$out" | grep -c 'open bug-scan PR (#7)')" "1"; SCOPEN='[]'
sc_reset; echo '{"runs":[{"id":"a","repo":"me/web","at":'"$(date +%s)"',"status":"running"}]}' > "$SCAN_STATE"
expect "scan: no second scan of a repo while one runs" "$( ( scan_start me/web main ) 2>&1 | grep -c 'running already')" "1"
echo '{"runs":[{"id":"a","repo":"me/web","at":1,"status":"running"}]}' > "$SCAN_STATE"; sc_reap
expect "scan: a run over the time limit is reaped" "$(jq -r '.runs[0].status' "$SCAN_STATE")" "failed"
echo '{"runs":[{"id":"a","repo":"me/web","at":'"$(date +%s)"',"status":"running","pid":999999}]}' > "$SCAN_STATE"; sc_reap
expect "scan: a run whose process is gone is reaped" "$(jq -r '.runs[0].status' "$SCAN_STATE")" "failed"
# A live scan: a process whose command line says "scan run", as nohup "$SELF" scan run does.
bash -c 'perl -e "sleep 60"; :' scan run &
livepid=$!
# until the new process has its own command line (sleep is a stub here): poll, at most 5 s
for _ in $(seq 50); do case "$(ps -o command= -p "$livepid" 2>/dev/null)" in *"scan run"*) break ;; esac; perl -e 'select(undef,undef,undef,0.1)'; done
echo '{"runs":[{"id":"a","repo":"me/web","at":'"$(date +%s)"',"status":"running","pid":'"$livepid"'}]}' > "$SCAN_STATE"; sc_reap
expect "scan: a live run is left alone" "$(jq -r '.runs[0].status' "$SCAN_STATE")" "running"
# A pid that is alive but is not a scan (the number was reused after a restart): the run is over, the process is left alone.
perl -e 'sleep 60' &
otherpid=$!
echo '{"runs":[{"id":"a","repo":"me/web","at":'"$(date +%s)"',"status":"running","pid":'"$otherpid"'}]}' > "$SCAN_STATE"; sc_reap
expect "scan: a reused pid is no running scan" "$(jq -r '.runs[0].status' "$SCAN_STATE")" "failed"
expect "scan: and that other process was not touched" "$(kill -0 "$otherpid" 2>/dev/null && echo alive)" "alive"
# A scan the nightly check runs in its own process ("deploys nightly run"): running, and over the time
# limit it is not killed whole (the scan's own watchdog ends Claude).
bash -c 'perl -e "sleep 60"; :' nightly run &
nightpid=$!
for _ in $(seq 50); do case "$(ps -o command= -p "$nightpid" 2>/dev/null)" in *"nightly run"*) break ;; esac; perl -e 'select(undef,undef,undef,0.1)'; done
echo '{"runs":[{"id":"a","repo":"me/web","at":'"$(date +%s)"',"status":"running","pid":'"$nightpid"'}]}' > "$SCAN_STATE"; sc_reap
expect "scan: a scan inside the nightly run is left alone" "$(jq -r '.runs[0].status' "$SCAN_STATE")" "running"
echo '{"runs":[{"id":"a","repo":"me/web","at":1,"status":"running","pid":'"$nightpid"'}]}' > "$SCAN_STATE"; sc_reap
expect "scan: over the limit, the nightly run is not killed" "$(kill -0 "$nightpid" 2>/dev/null && echo alive)" "alive"
kill "$otherpid" "$livepid" "$nightpid" 2>/dev/null; wait "$otherpid" "$livepid" "$nightpid" 2>/dev/null || true
expect "scan: a bad branch name is refused" "$( ( scan_start me/web 'a..b' ) 2>&1 | grep -c 'not a branch name')" "1"
expect "scan: a bad repo is refused" "$( ( scan_start 'me/web;rm' ) 2>&1 | grep -c 'not a GitHub repo')" "1"
sc_reset; for i in 1 2 3 4; do jq -n --argjson t "$(date +%s)" --arg i "$i" '{id:$i, repo:"me/x", at:$t, status:"clean"}'; done | jq -s '{runs:.}' > "$SCAN_STATE"
expect "scan: the daily cap" "$( ( scan_start me/web main ) 2>&1 | grep -c 'daily cap')" "1"
unset -f gh; unset DEPLOYS_SCAN_FOREGROUND

# --- check: OSV, gitleaks, Semgrep; exit codes, no secret stored, never handed to Claude ---
ck="$tmp/ck"; mkdir -p "$ck/bin" "$ck/w"
cat > "$ck/bin/osv-scanner" <<'X'
#!/bin/bash
[ "${CKOSV:-1}" = 9 ] && exit 127
echo '{"results":[{"source":{"path":"'"$PWD"'/package-lock.json"},"packages":[{"package":{"name":"lodash","version":"4.17.15","ecosystem":"npm"},"vulnerabilities":[{"id":"GHSA-1"},{"id":"GHSA-2"}]}]}]}'
exit "${CKOSV:-1}"
X
cat > "$ck/bin/gitleaks" <<'X'
#!/bin/bash
case " $* " in *" --redact "*) s=REDACTED;; *) s=AKIATHESECRETVALUE;; esac
echo '[{"RuleID":"aws-access-token","File":"a.js","StartLine":3,"Commit":"abcdef123","Secret":"'$s'","Match":"k='$s'"}]'; exit 2
X
cat > "$ck/bin/semgrep" <<'X'
#!/bin/bash
echo '{"results":[{"check_id":"js.eval","path":"a.js","start":{"line":5},"extra":{"severity":"WARNING","message":"eval used","lines":"eval(SNIPPET_FROM_REPO)"}},
  {"check_id":"generic.secrets.aws-key","path":"a.js","start":{"line":3},"extra":{"severity":"ERROR","message":"AWS key here","lines":"x"}}],"errors":[]}'
X
chmod +x "$ck/bin/"*
ckrun() { ( PATH="$ck/bin:$PATH"; "$@" ); }
o="$(ckrun ck_osv "$ck/w")"; g="$(ckrun ck_gitleaks "$ck/w")"; m="$(ckrun ck_semgrep "$ck/w")"
expect "check: osv exit 1 is findings, relative path" "$(echo "$o" | jq -c '[.status, .count, .items[0].file, .items[0].vulns]')" '["found",1,"package-lock.json",2]'
expect "check: osv exit 127 is an error, not clean" "$(CKOSV=9 ckrun ck_osv "$ck/w" | jq -r .status)" "error"
expect "check: gitleaks exit 2 is findings" "$(echo "$g" | jq -c '[.status, .count, .items[0].rule, .items[0].commit]')" '["found",1,"aws-access-token","abcdef1"]'
expect "check: no secret value is kept" "$(echo "$g" | grep -c 'AKIATHESECRETVALUE\|REDACTED\|Match')" "0"
expect "check: semgrep findings without code snippets" "$(echo "$m" | jq -c '[.count, (tostring | contains("SNIPPET"))]')" '[1,false]'
expect "check: a semgrep secret rule is a key to rotate, not a code finding" "$(echo "$m" | jq -c '[.items[].rule, .secrets[].rule]')" '["js.eval","generic.secrets.aws-key"]'
mkdir -p "$tmp/sgb"; printf '#!/bin/bash\nexit 2\n' > "$tmp/sgb/semgrep"; chmod +x "$tmp/sgb/semgrep"
expect "check: semgrep with no output is an error, not empty" "$(PATH="$tmp/sgb:$PATH" ck_semgrep "$ck/w" | jq -r .status)" "error"
expect "check: a missing tool is missing, not an error" "$(PATH=/usr/bin:/bin ck_semgrep "$ck/w" | jq -r .status)" "missing"
mkdir -p "$SCAN_DIR/checks"; jq -n --argjson o "$o" --argjson g "$g" --argjson m "$m" '{osv:$o, gitleaks:$g, semgrep:$m}' > "$SCAN_DIR/checks/c1.json"
pr="$(ck_findings_prompt c1)"
expect "check: osv and semgrep go to the bug scan" "$(echo "$pr" | grep -c 'lodash 4.17.15\|js.eval')" "2"
expect "check: no gitleaks and no secret rule go to the bug scan" "$(echo "$pr" | grep -ci 'aws')" "0"
expect "check: no findings, no prompt" "$(echo '{"osv":{"items":[]},"semgrep":{"items":[]}}' > "$SCAN_DIR/checks/c2.json"; ck_findings_prompt c2 | wc -c | tr -d ' ')" "0"

# --- check_start / check_run / ck_reap: a whole check on the local stand-in repo (gh clones $sc/remote.git) ---
gh() { case "$*" in "repo clone"*) git clone -q "$sc/remote.git" "$4";; *) return 1;; esac; }
export DEPLOYS_SCAN_FOREGROUND=1
# The linters of this Mac (oxlint, ruff, fallow ...) stay out: which are installed must not change the count.
sc_reset; out="$( ( PATH="$ck/bin:$PATH"; ck_lint() { cat; }; check_start me/web main ) 2>&1)"
cid="$(echo "$out" | tail -n 1)"
# (a case inside $( ) inside quotes is a syntax error in bash 3.2, so the id is judged first)
cid_ok="$cid"; case "$cid" in check-*web-[0-9]*) cid_ok=ok ;; esac
expect "check run: an id for the repo, printed last" "$cid_ok" "ok"
expect "check run: done, with the counts (a secret both tools found at one place counts once)" \
  "$(jq -c --arg i "$cid" '.checks[] | select(.id == $i) | [.status, .osv, .gitleaks, .semgrep, .tools.osv, .tools.gitleaks, .tools.semgrep]' "$SCAN_STATE")" \
  '["done",1,1,1,"found","found","found"]'
expect "check run: the commit checked is the branch head" "$(jq -r .sha "$SCAN_DIR/checks/$cid.json")" "$(git -C "$sc/remote.git" rev-parse main)"
expect "check run: the findings file holds no secret value" "$(grep -c 'AKIATHESECRETVALUE\|REDACTED' "$SCAN_DIR/checks/$cid.json")" "0"
expect "check run: the worktree is given back" "$([ -e "$SCAN_DIR/work/$cid" ] && echo left || echo gone)" "gone"
expect "check run: the notification counts" "$(echo "$out" | grep -c '^Security check of me/web: 1 vulnerable packages, 1 secrets, 1 code findings.$')" "1"
ck_save c3 me/web main x "$o" "$g" "$(echo "$m" | jq -c '.secrets[0].line = 9')"
expect "check run: a semgrep secret at another place counts too" "$(jq '.semgrep.secrets | length' "$SCAN_DIR/checks/c3.json")" "1"
# (GIT_ALLOW_PROTOCOL=file: the plain git clone that follows a failed `gh repo clone` asks no network here.)
sc_reset; out="$( ( export GIT_ALLOW_PROTOCOL=file; PATH="$ck/bin:$PATH"; check_start me/web nope ) 2>&1)"; cid="$(echo "$out" | tail -n 1)"
expect "check run: a checkout that fails is recorded with the reason" "$(jq -c --arg i "$cid" '.checks[] | select(.id == $i) | [.status, .error]' "$SCAN_STATE")" '["failed","could not clone the repo"]'
expect "check run: no findings file for a failed checkout" "$([ -e "$SCAN_DIR/checks/$cid.json" ] && echo kept || echo none)" "none"
sc_reset
expect "check start: no checker installed is refused" "$( ( PATH=/usr/bin:/bin; check_start me/web main ) 2>&1 | grep -c 'No checker is installed')" "1"
echo '{"runs":[],"checks":[{"id":"c0","repo":"me/web","at":'"$(date +%s)"',"status":"running"}]}' > "$SCAN_STATE"
expect "check start: one check of a repo at a time" "$( ( PATH="$ck/bin:$PATH"; check_start me/web main ) 2>&1 | grep -c 'a check of me/web is running already')" "1"
expect "check start: a bad branch name is refused" "$( ( PATH="$ck/bin:$PATH"; check_start me/web 'a..b' ) 2>&1 | grep -c 'not a branch name')" "1"
now_s="$(date +%s)"
bash -c 'perl -e "sleep 60"; :' x "check run" & livepid=$!   # perl: sleep is a stub here
for _ in $(seq 50); do case "$(ps -o command= -p "$livepid" 2>/dev/null)" in *"check run"*) break ;; esac; perl -e 'select(undef,undef,undef,0.1)'; done
echo '{"runs":[],"checks":[{"id":"gone","repo":"me/a","at":'"$now_s"',"status":"running","pid":999999},
  {"id":"young","repo":"me/b","at":'"$now_s"',"status":"running"},
  {"id":"old","repo":"me/c","at":1,"status":"running"},
  {"id":"live","repo":"me/d","at":1,"status":"running","pid":'"$livepid"'},
  {"id":"over","repo":"me/e","at":1,"status":"done"}]}' > "$SCAN_STATE"
ck_reap
expect "ck_reap: a check whose process is gone, or that never got one in 2 minutes, failed; the rest stay" \
  "$(jq -c '[.checks[] | "\(.id)=\(.status)"]' "$SCAN_STATE")" '["gone=failed","young=running","old=failed","live=running","over=done"]'
expect "ck_reap: says why" "$(jq -r '.checks[0].error' "$SCAN_STATE")" "the check stopped"
kill "$livepid" 2>/dev/null
sc_reset; unset -f gh; unset DEPLOYS_SCAN_FOREGROUND

# --- appcast.py: newest first, same version replaced, bad input refused ---
ac="$tmp/appcast.xml"; printf -- '- one & <two>\n' > "$tmp/notes.md"; sig="$(printf 'A%.0s' $(seq 86))=="
acadd() { python3 -I scripts/appcast.py --appcast "$ac" --version "$1" --url "https://github.com/me/app/releases/download/v$1/a.zip" \
  --length 10 --signature "${2:-$sig}" --notes "$tmp/notes.md" >/dev/null 2>&1; }
acadd 0.8.0; acadd 0.9.0; acadd 0.9.0
expect "appcast: newest first, no duplicate" "$(grep -o '<sparkle:version>[^<]*' "$ac" | cut -d'>' -f2 | tr '\n' ' ')" "0.9.0 0.8.0 "
expect "appcast: notes escaped, marked as markdown" "$(grep -c 'sparkle:format="markdown">- one &amp; &lt;two&gt;' "$ac")" "2"
expect "appcast: valid XML" "$(python3 -I -c 'import sys,xml.dom.minidom as m; m.parse(sys.argv[1]); print("ok")' "$ac")" "ok"
acadd 1.0; expect "appcast: a bad version is refused" "$?" "1"
acadd 1.0.0 nonsense; expect "appcast: a bad signature is refused" "$?" "1"
expect "appcast: refused input changes nothing" "$(grep -c '<item>' "$ac")" "2"

# ===== CLI track (improve/cli): additions, kept together; whole commands only (run) =====
export DEPLOYS_JOURNAL="$e2e/journal.jsonl" RENDER_API_KEY=rnd_test
# CLI-057: bash 3.2 reads an escaped {} default as the text {\} (invalid JSON for --argjson).
expect "CLI-057: no escaped {} defaults in deploys, lib/ and providers/" "$(cat deploys lib/*.sh providers/*.sh | grep -c ':-{\\}')" "0"

# CLI-001: deploys deploy waits for the deploy window like every other start.
fresh; echo '{"deny":[{"from":"00:00","to":"24:00","reason":"always closed"}]}' > "$e2e/config/window.json"
expect "CLI-001: deploy in a closed window is refused, nothing starts" \
  "$(run "$O" "$E" deploy web; started; grep -c 'No deploys now' "$E")" $'1\n0\n1'
fresh
expect "CLI-001: --force starts it and the journal says why" \
  "$(run "$O" "$E" deploy web --force "hotfix"; started; tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '"\(.result) \(.name)"')" $'0\n1\nforced web'
rm -f "$e2e/config/window.json"

# CLI-002, CLI-005, CLI-007: observer mode.
fresh
expect "CLI-002: observer mode refuses autodeploy revoke" \
  "$(DEPLOYS_READONLY=1 run "$O" "$E" autodeploy revoke vercel --all; grep -c 'Observer mode' "$E")" $'1\n1'
expect "CLI-002: observer mode refuses autodeploy allow" \
  "$(DEPLOYS_READONLY=1 run "$O" "$E" autodeploy allow vercel web 2; grep -c 'Observer mode' "$E")" $'1\n1'
expect "CLI-005: --yes after --when-green is refused too" \
  "$(DEPLOYS_READONLY=1 run "$O" "$E" deploy-changed --when-green --yes; grep -c 'Observer mode' "$E"; started)" $'1\n1\n0'
expect "CLI-005: the preview without --yes stays allowed" \
  "$(DEPLOYS_READONLY=1 run "$O" "$E" deploy-changed --when-green; grep -c 'Observer mode' "$E")" $'0\n0'
expect "CLI-007: any value but an explicit no turns observer mode on" \
  "$(DEPLOYS_READONLY=enabled run "$O" "$E" readonly; cat "$O")" $'0\non (DEPLOYS_READONLY is set)'
expect "CLI-007: DEPLOYS_READONLY=off is off" "$(DEPLOYS_READONLY=off run "$O" "$E" readonly; cat "$O")" $'0\noff'

# CLI-003: tab completion never runs a name; remember_names drops what is no plain name.
fresh; printf '%s\n' web 'w$(touch '"$e2e"'/pwned)' > "$e2e/config/names"
run "$O" "$E" completion bash >/dev/null
expect "CLI-003: bash completion matches names without running them" \
  "$(bash -c '. "$1"; COMP_WORDS=(deploys logs w); COMP_CWORD=2; _deploys; printf "%s\n" "${COMPREPLY[@]}" | grep -c .' _ "$O"; [ -e "$e2e/pwned" ] && echo ran || echo safe)" $'2\nsafe'
run "$O" "$E" vercel json >/dev/null
expect "CLI-003: a list read drops names that are no plain name" "$(grep -c touch "$e2e/config/names"):$(grep -cx web "$e2e/config/names")" "0:1"

# CLI-012: a leading zero is a decimal number, not a bash octal error.
expect "CLI-012: --rollback-after 08 is taken as 8" \
  "$(SITE=down run "$O" "$E" verify web --rollback-after 08; grep -c 'value too great' "$E")" $'1\n0'

# PRV-004 (watch side): every answer shape is read, an unreadable one ends (exit 3), never loops.
expect "watch_line: the contract line" "$(watch_line $'d1\tbuilding\tBUILDING')" $'d1\tbuilding\tBUILDING'
expect "watch_line: multi-line JSON (Netlify and others)" "$(watch_line $'{\n  "id": "d2",\n  "phase": "ready",\n  "state": "ready"\n}')" $'d2\tready\tready'
expect "watch_line: JSON with status instead of state" "$(watch_line '{"id":"d3","phase":"failed","status":"failure"}')" $'d3\tfailed\tfailure'
expect "watch_line: null is no deploy" "$(watch_line null | cut -f1)" "none"
expect "watch_line: no known phase is no answer" "$(watch_line $'d4\t\tweird'):$(watch_line '{"id":"d5"}'):$(watch_line '{')" "::"
# CLI-023: watch --timeout ends a deploy that does not finish (exit 4).
fresh; rm -f "$e2e/polls"
expect "CLI-023: watch --timeout ends with exit 4" "$(run "$O" "$E" watch api --timeout 0s; grep -c -- '--timeout' "$E")" $'4\n1'
expect "CLI-023: a bad --timeout is refused (a usage error)" "$(run "$O" "$E" watch api --timeout soon; grep -c 'takes a time' "$E")" $'2\n1'

# INT-014: deploys logs masks secrets like autofix and ai do.
fresh; mv "$e2e/bin/vercel" "$e2e/bin/vercel.orig"
cat > "$e2e/bin/vercel" <<'VC'
#!/bin/bash
case "$*" in
  "api /v3/deployments/dpl_x/events"*) echo '[{"created":1,"payload":{"text":"VERCEL_TOKEN=abc123secret"}},{"created":2,"payload":{"text":"push ghp_abcdefghijklmnop1234"}}]' ;;
  *) exec "$E2E/bin/vercel.orig" "$@" ;;
esac
VC
chmod +x "$e2e/bin/vercel"
expect "INT-014: logs masks tokens" "$(run "$O" "$E" logs web 10 --id dpl_x; cat "$O")" $'0\nVERCEL_TOKEN=[masked]\npush [masked]'
expect "logs --follow: prints the log once, masked, and stops when the state cannot be read" \
  "$(run "$O" "$E" logs web 10 --id dpl_x --follow; cat "$O"; grep -c 'stopped following' "$E")" $'0\nVERCEL_TOKEN=[masked]\npush [masked]\n1'
mv "$e2e/bin/vercel.orig" "$e2e/bin/vercel"

# CLI-010, CLI-011: <p>:<name> for risk; repo and ref of ci/details are checked before any call.
fresh
expect "CLI-010: risk takes vercel:web" "$(run "$O" "$E" risk vercel:web --json; jq -r '"\(.project) \(.platform)"' "$O")" $'0\nweb vercel'
fresh
expect "CLI-011: ci refuses a repo with a query" "$(run "$O" "$E" ci 'me/app?x=1' main; grep -c '^gh ' "$e2e/calls.log")" $'1\n0'
expect "CLI-011: details refuses a ref with .." "$(run "$O" "$E" details me/app aaaa '../x'; grep -c '^gh ' "$e2e/calls.log")" $'1\n0'

# CLI-047: ignore takes --undo before the name and <p>:<name> (kept as given: only that platform's).
fresh; run "$O" "$E" render json >/dev/null
expect "CLI-047: ignore render:api, then --undo render:api" \
  "$(run "$O" "$E" ignore render:api; run "$O" "$E" ignore --undo render:api; run "$O" "$E" ignore --list; cat "$O")" $'0\n0\n0'
# CLI-008, CLI-078: a rule over midnight belongs to the day it starts; window warns about typos.
fresh; echo '{"deny":[{"days":["fri"],"from":"22:00","to":"06:00"}]}' > "$e2e/config/window.json"
wn() { DEPLOYS_NOW="$1" run "$O" "$E" window --json >/dev/null; jq -r .denied "$O"; }
expect "CLI-008: fri 22-06 closes Sat 03:00, not Fri 03:00" "$(wn 'sat 03:00 2026-11-14') $(wn 'fri 03:00 2026-11-13') $(wn 'fri 23:00 2026-11-13')" "true false true"
echo '{"deny":[{"day":["fri"],"from":"25:99"}]}' > "$e2e/config/window.json"
expect "CLI-078: window names an unknown key and a bad time" "$(run "$O" "$E" window --json; grep -c 'unknown key "day"' "$E"; grep -c '"25:99" is no time' "$E")" $'0\n1\n1'
rm -f "$e2e/config/window.json"

# CLI-032, CLI-033, CLI-034, CLI-048, CLI-050: arguments.
# One line since the help was regrouped: "deploy <p>|<group>" covers a project and a group.
expect "CLI-032: deploy --help shows its lines" "$(run "$O" "$E" deploy --help; grep -c '^  deploys deploy ' "$O")" $'0\n1'
expect "CLI-033: an unknown command is named" "$(run "$O" "$E" deplyo; grep -ci 'unknown command "deplyo"' "$E")" $'2\n1'
expect "CLI-034: vercel map without arguments is a usage line" "$(run "$O" "$E" vercel map; grep -c 'Usage: deploys vercel map' "$E"; grep -c 'unbound' "$E")" $'2\n1\n0'
fresh
expect "CLI-048: changed --platform with a typo is refused, nothing read" "$(run "$O" "$E" changed --platform verzel; grep -c 'takes one of' "$E"; wc -l < "$e2e/calls.log" | tr -d ' ')" $'2\n1\n0'
expect "CLI-050: status --watch --json is refused" "$(run "$O" "$E" status --watch --json; grep -c 'watch draws a table' "$E")" $'2\n1'

# CLI-076: deploy-changed --when-green --strict says so when something was skipped.
fresh
expect "CLI-076: --strict: red CI skipped is exit 2" "$(CI=red run "$O" "$E" deploy-changed --yes --when-green --strict)" "2"

# CLI-067: more secrets masked.
expect "CLI-067: subscription key, AccountKey, bare Bearer, cookies, signed URLs" \
  "$(printf '%s\n' 'Ocp-Apim-Subscription-Key: abc123' 'x;AccountKey=zz==;y' 'got Bearer abcdefghijklmnop' 'Set-Cookie: s=1' 'u?a=1&X-Amz-Signature=dead&b=2' | af_mask | grep -c masked)" "5"

# CLI-017: doctor names perl and curl.
expect "CLI-017: doctor has perl and curl" "$(run "$O" "$E" doctor; jq -c '{perl, curl} | map_values(type)' "$O")" $'0\n{"perl":"boolean","curl":"boolean"}'
# INT-002: release.sh --check-addons refuses an add-on that changed without a new version.
ra="$tmp/rel-addons"; mkdir -p "$ra/integrations/mcp"; cp release.sh "$ra/"
echo '{"version":"0.1.0"}' > "$ra/integrations/mcp/package.json"; echo a > "$ra/integrations/mcp/server.mjs"
gq() { git -C "$ra" -c user.name=t -c user.email=t@example.invalid "$@" >/dev/null 2>&1; }
gq init -q; gq add -A; gq commit -qm one; gq tag v0.1.0
echo b > "$ra/integrations/mcp/server.mjs"; gq commit -qam two
expect "INT-002: changed add-on with the same version is refused" "$("$ra/release.sh" --check-addons 2>&1 | grep -c 'integrations/mcp (0.1.0)')" "1"
echo '{"version":"0.1.1"}' > "$ra/integrations/mcp/package.json"; gq commit -qam three
expect "INT-002: with a new version it passes" "$("$ra/release.sh" --check-addons >/dev/null 2>&1; echo $?)" "0"
# LOG-034: "--" ends the options, so a name can never become --json or --force.
expect "LOG-034: after --, --json is an argument" "$(run "$O" "$E" ignore -- --json; grep -c 'Unknown option --json' "$E")" $'2\n1'
# LOG-082: what the app starts (DEPLOYS_CALLER=app) the app writes to the journal itself.
fresh; echo '{"deny":[{"reason":"closed"}]}' > "$e2e/config/window.json"; : > "$DEPLOYS_JOURNAL"
expect "LOG-082: a forced start from the app: no second journal line" \
  "$(DEPLOYS_CALLER=app run "$O" "$E" deploy web --force "hotfix"; wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" $'0\n0'
rm -f "$e2e/config/window.json"
# LOG-042, LOG-038, LOG-043: autofix --again, PR state of fires that turned green, PRs by title.
expect "LOG-042: --again hands a fired build over once more after 90 minutes" "$(
  af_all() { echo "$ALL"; }; af_prs() { [ "$3" = open ] && echo '[]' || echo '[]'; }
  af_reset; af_bisect_step() { return 0; }   # a second attempt on Vercel would start a bisect first; this test is about the 90 minutes
  ALL='[{"platform":"vercel","name":"web","repo":"me/web","latestState":"ERROR","latestId":"d1","latestSha":"aaaa111"}]'
  jq -n --argjson t "$(date +%s)" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",status:"fired",at:($t-6000)}]}' > "$AUTOFIX_STATE"
  echo "$(afonly vercel web):$(fired):$(afonly vercel web 1):$(fired)")" "3:0:0:1"
# shellcheck disable=SC2034  # read by the sourced script
expect "LOG-038: a fire that turned green still learns its PR was merged" "$(
  af_prs() { [ "$3" = open ] && echo '[]' || jq -nc --arg m "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '[{number:9, merged_at:$m, closed_at:$m, merge_commit_sha:"m9", ref:"claude/autofix-web-aaaa111", url:"u"}]'; }
  jq -n --argjson t "$(date +%s)" '{fires:[{deployId:"d1",project:"web",platform:"vercel",repo:"me/web",sha:"aaaa111",status:"fired",done:true,prState:"open",prNumber:9,at:($t-100)}]}' > "$AUTOFIX_STATE"
  st="$(af_state)"; all='[]'; now="$(date +%s)"; dry=""; rc=0; DEPLOYS_NOTIFY=0 af_sync_fires >/dev/null; echo "$st" | jq -r '.fires[0].prState')" "merged"
mkdir -p "$tmp/gh43"; printf '#!/bin/bash\necho %s\n' "'[{\"number\":5,\"title\":\"autofix(web): missing env\",\"head\":{\"ref\":\"fix-web-build\"},\"html_url\":\"u\"},{\"number\":6,\"title\":\"other\",\"head\":{\"ref\":\"x\"}}]'" > "$tmp/gh43/gh"; chmod +x "$tmp/gh43/gh"
expect "LOG-043: a fix PR is found by its title on another branch" \
  "$( (unset -f af_prs; PATH="$tmp/gh43:$PATH"; DEPLOYS_LIB=1 . "$deploys_src"; set +e; af_prs me/web web open | jq -c '[.[].number]') )" "[5]"
# Anyone can open a PR from a fork of a public repo: it is never the fix, by branch name or by title (nor a deleted fork's).
mine='"base":{"repo":{"full_name":"me/web"}},"head":{"repo":{"full_name":"me/web"},"ref":"claude/autofix-web-aaaa111"}'
printf '#!/bin/bash\necho %s\n' "'[{\"number\":5,$mine},{\"number\":6,\"title\":\"autofix(web): x\",\"base\":{\"repo\":{\"full_name\":\"me/web\"}},\"head\":{\"repo\":{\"full_name\":\"other/web\"},\"ref\":\"claude/autofix-web-aaaa111\"}},{\"number\":7,\"base\":{\"repo\":{\"full_name\":\"me/web\"}},\"head\":{\"repo\":null,\"ref\":\"claude/autofix-web-aaaa111\"}}]'" > "$tmp/gh43/gh"
expect "af_prs: a fork's PR is not the fix" \
  "$( (unset -f af_prs; PATH="$tmp/gh43:$PATH"; DEPLOYS_LIB=1 . "$deploys_src"; set +e; af_prs me/web web open | jq -c '[.[].number]') )" "[5]"
unset RENDER_API_KEY DEPLOYS_JOURNAL
# CLI-029: a job whose PATH no longer finds a CLI this shell finds is reported, nothing is changed.
mkdir -p "$tmp/j29/agents" "$tmp/j29/bin" "$tmp/j29/old"; printf '#!/bin/bash\n' > "$tmp/j29/bin/vercel"; chmod +x "$tmp/j29/bin/vercel"
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>EnvironmentVariables</key><dict><key>PATH</key><string>%s</string></dict></dict></plist>\n' "$tmp/j29/old:/usr/bin:/bin" > "$tmp/j29/agents/app.deploycenter.autofix.plist"
expect "CLI-029: the autofix job's stale PATH is named" \
  "$( (DEPLOYS_LIB=1 . "$deploys_src"; set +e; PATH="$tmp/j29/bin:$PATH"; DEPLOYS_LAUNCH_DIR="$tmp/j29/agents"; job_missing "$AUTOFIX_LABEL" | tr ' ' '\n' | grep -x vercel; job_missing_json | grep -o '"autofix:vercel"') )" $'vercel\n"autofix:vercel"'
expect "CLI-029: a job PATH that finds it is fine" \
  "$( (DEPLOYS_LIB=1 . "$deploys_src"; set +e; PATH="$tmp/j29/bin:$PATH"; DEPLOYS_LAUNCH_DIR="$tmp/j29/agents"; sed -i.bak "s:$tmp/j29/old:$tmp/j29/bin:" "$DEPLOYS_LAUNCH_DIR/app.deploycenter.autofix.plist" && rm -f "$DEPLOYS_LAUNCH_DIR/app.deploycenter.autofix.plist.bak"; job_missing "$AUTOFIX_LABEL" | tr ' ' '\n' | grep -c -x vercel) )" "0"
# CLI-036: the --when-green preview asks CI like the real run and says what --yes would do.
export RENDER_API_KEY=rnd_test
fresh
expect "CLI-036: preview with red CI starts nothing and says it would skip" \
  "$(CI=red run "$O" "$E" deploy-changed --when-green; started; grep -c 'checks: red, would be skipped' "$O"; tail -n 1 "$O")" $'0\n0\n2\nWould start 0 now, wait for 0, skip 2. Run again with --yes to start them.'
expect "CLI-036: preview with green CI, as JSON" \
  "$(run "$O" "$E" deploy-changed --when-green --json; jq -r '[.[] | .action + ":" + .ci.state] | join(",")' "$O")" $'0\nwould-deploy:green,would-deploy:green'
expect "CLI-036: pending checks are shown as waited for, not as passing" \
  "$(CI=pending run "$O" "$E" deploy-changed --when-green --wait 1m; grep -c 'would wait up to 1m' "$O")" $'0\n2'
unset RENDER_API_KEY
# CLI-053, PRV-084: a remembered id is checked before a change; "could not ask" is not "not found".
mkdir -p "$tmp/c53"; echo '[{"name":"web","platform":"vercel","id":"prj_old"}]' > "$tmp/c53/names.json"
# shellcheck disable=SC2034  # read by the sourced script
l53() { (DEPLOYS_CONFIG="$tmp/c53" DEPLOYS_LIB=1 . "$deploys_src"; set +e; active_providers() { echo vercel; }; is_enabled() { [ "$1" = vercel ]; }; eval "$1"; WRITING="$2"; lookup "${3:-web}" 2>&1; echo "rc=$?"); }
expect "CLI-053: a read uses the remembered id" "$(l53 'vercel_has() { echo prj_new; }' "")" $'vercel\tprj_old\nrc=0'
expect "CLI-053: a change checks it and takes the new one" "$(l53 'vercel_has() { echo prj_new; }' 1)" $'vercel\tprj_new\nrc=0'
expect "CLI-053: a change keeps the remembered id when the platform cannot answer" "$(l53 'vercel_has() { return 2; }' 1)" $'vercel\tprj_old\nrc=0'
expect "PRV-084: a platform that cannot be asked is named, not \"no project\"" \
  "$(l53 'vercel_has() { return 2; }' "" other | grep -c 'could not be asked (network or login)')" "1"
expect "PRV-084: p:name says so too" "$(l53 'vercel_has() { return 2; }' "" vercel:web | grep -c 'Vercel could not be asked')" "1"
expect "PRV-084: not found stays not found" "$(l53 'vercel_has() { return 1; }' "" other | grep -c '^Error: No .*named "other"')" "1"
expect "not found says where the names are" "$(l53 'vercel_has() { return 1; }' "" other | grep -c 'named "other"\. The names: deploys list')" "1"
# PRV-042: a start that names no deploy id cannot be followed (the newest deploy would be the
# previous one, already live): exit 3, it says so, and a group stops there (IDEEN-55).
mkdir -p "$tmp/p42/providers" "$tmp/p42/cfg"; cp deploys "$tmp/p42/"; cp -R lib "$tmp/p42/"
printf '%s\n' 'zz_meta() { echo "{\"id\":\"zz\",\"label\":\"Zed\",\"noun\":\"site\",\"defaultOn\":true,\"caps\":{}}"; }' 'zz_ready() { return 0; }' \
  'zz_has() { echo "$1"; }' 'zz_list() { echo "[]"; }' 'zz_json() { echo "[]"; }' 'zz_deploy_json() { echo "{\"id\":null,\"state\":\"accepted\"}"; }' > "$tmp/p42/providers/zz.sh"
expect "PRV-042: --wait on a start without an id exits 3 and says so" \
  "$(env -u DEPLOYS_LIB DEPLOYS_CONFIG="$tmp/p42/cfg" HOME="$tmp/p42" /bin/bash "$tmp/p42/deploys" deploy zz:web --wait --yes 2>&1 >/dev/null | grep -c 'could not follow zz:web'; echo "rc=${PIPESTATUS[0]}")" $'1\nrc=3'
# INT-071, INT-076: history and notes as data, for the status page without the app's journal.
export RENDER_API_KEY=rnd_test; fresh
expect "INT-071: history --json reads any provider's table as rows" \
  "$(run "$O" "$E" history api 10 --json; jq -c '.[0] | [.state, .commit, .platform, (.at | type)]' "$O")" $'0\n["live","aaaa","render","number"]'
expect "INT-076: notes --json keeps the author apart" \
  "$(run "$O" "$E" notes api --json; jq -c '[.project, (.commits[0] | has("author")), (.commits[0].message | type)]' "$O")" $'0\n["api",true,"string"]'
unset RENDER_API_KEY
# CLI-055, CLI-056: a stale lock is taken over by one rename, a fresh one never; small files under a lock.
mkdir -p "$tmp/l55"
expect "CLI-055: a stale lock folder is cleared, a fresh one kept, a stale lock file cleared" "$( (DEPLOYS_CONFIG="$tmp/l55" DEPLOYS_LIB=1 . "$deploys_src"; set +e
  mkdir "$tmp/l55/old" "$tmp/l55/new"; touch -t 202001010000 "$tmp/l55/old"; : > "$tmp/l55/oldf"; touch -t 202001010000 "$tmp/l55/oldf"
  lock_clear_stale "$tmp/l55/old" 300; lock_clear_stale "$tmp/l55/new" 300; lock_clear_stale "$tmp/l55/oldf" 60
  [ -e "$tmp/l55/old" ] && echo old-kept || echo old-gone; [ -d "$tmp/l55/new" ] && echo new-kept; [ -e "$tmp/l55/oldf" ] && echo oldf-kept || echo oldf-gone
  find "$tmp/l55" -name "*stale*" | grep -c .) )" $'old-gone\nnew-kept\noldf-gone\n0'
expect "CLI-055: start_lock takes over a stale start, refuses a fresh one" "$( (DEPLOYS_CONFIG="$tmp/l55" DEPLOYS_LIB=1 . "$deploys_src"; set +e
  f="$(start_lock vercel/web)"; touch -t 202001010000 "$f"; (start_lock vercel/web >/dev/null 2>&1) && echo taken; (start_lock vercel/web >/dev/null 2>&1) || echo refused) )" $'taken\nrefused'
# The stand-in sleep in $tmp/bin returns at once, so the lock's wait would be no wait at all: the real one here.
expect "CLI-056: ai usage adds under a lock and leaves none behind" "$( (DEPLOYS_CONFIG="$tmp/l55" DEPLOYS_LIB=1 . "$deploys_src"; set +e
  sleep() { /bin/sleep "$@"; }
  AI_USAGE="$tmp/l55/ai-usage.json"; ai_add_usage 5 & ai_add_usage 7 & wait; ai_add_usage 1; ai_used; [ -e "$AI_USAGE.lock" ] && echo left || echo clean) )" $'13\nclean'
expect "CLI-056: a dead holder's lock does not cost every later call the wait" "$( (DEPLOYS_CONFIG="$tmp/l55" DEPLOYS_LIB=1 . "$deploys_src"; set +e
  mkdir "$tmp/l55/x.lock"; touch -t 202001010000 "$tmp/l55/x.lock"; file_lock "$tmp/l55/x" && echo got; file_unlock "$tmp/l55/x"; [ -e "$tmp/l55/x.lock" ] || echo clean) )" $'got\nclean'
# CLI-062 (with main's names.json): the completion list holds plain names only; a name like
# $(cmd) from a platform list never reaches it.
mkdir -p "$tmp/n62"
expect "CLI-062: only plain names go into the completion list" "$( (DEPLOYS_CONFIG="$tmp/n62" DEPLOYS_LIB=1 . "$deploys_src"; set +e
  echo '[{"name":"web","id":"p1"},{"name":"$(touch x)","id":"p2"}]' | remember_names vercel; cat "$CONFIG_DIR/names" | paste -sd, -) )" "web"
# CLI-066: rebase-merged commits are asked in parallel; a PR already named in a message counts once.
mkdir -p "$tmp/bin66"; printf '#!/bin/bash\ncase "$*" in *"commits/c3/pulls"*) echo 12 ;; *) exec "%s/bin/gh" "$@" ;; esac\n' "$tmp" > "$tmp/bin66/gh"; chmod +x "$tmp/bin66/gh"
expect "CLI-066: the PR of a rebase-merged commit that a message names already is not counted twice" \
  "$( (PATH="$tmp/bin66:$PATH"; with_heads '[{"name":"app","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"}]' | jq -c '.[0].pendingPRs') )" "2"
# CLI-107: release.sh --publish --dry-run checks and prints the plan; nothing is built, tagged or sent.
rd="$tmp/rel-dry"; mkdir -p "$rd/repo/scripts" "$rd/bin"; cp release.sh build.sh VERSION README-CLI.md "$rd/repo/"
printf '#!/bin/bash\necho "should not run" >&2; exit 1\n' > "$rd/repo/scripts/sparkle.sh"; chmod +x "$rd/repo/scripts/sparkle.sh"
printf '# Changelog\n\n## %s\n- a change\n' "$(cat VERSION)" > "$rd/repo/CHANGELOG.md"
# gh answers the reads; every call is logged. xcrun, ditto, npm and git push would show up in the log too.
printf '#!/bin/bash\necho "gh $*" >> "%s/calls"\ncase "$*" in "repo view"*) echo me/dc ;; *compare*) echo identical ;; *"commits/v"*) exit 1 ;; esac\n' "$rd" > "$rd/bin/gh"
for c in xcrun npm ditto codesign; do printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\n' "$c" "$rd" > "$rd/bin/$c"; done
chmod +x "$rd/bin"/*
( cd "$rd/repo" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm one )
# The signing settings of a real release run (release.sh sources .release.env and runs these tests) stay out.
expect "CLI-107: --publish --dry-run prints the plan and exits 0" \
  "$(cd "$rd/repo" && PATH="$rd/bin:$PATH" env -u DEVELOPER_ID -u NOTARY_PROFILE -u RELEASE_REPO -u TAP_DIR ./release.sh --publish --dry-run 2>&1 | grep -c -e '^Dry run' -e 'is new: created' -e 'would upload' -e 'not checked'; echo "rc=${PIPESTATUS[0]}")" $'4\nrc=0'
expect "CLI-107: only reads were made: no release, tag, build, notarization or upload" \
  "$(grep -v -e '^gh repo view' -e '^gh api' -e '^gh release view' -e '^xcrun --show-sdk-version' "$rd/calls" | wc -l | tr -d ' '; git -C "$rd/repo" tag | wc -l | tr -d ' '; [ -e "$rd/repo/dist" ] && echo dist || echo no-dist)" $'0\n0\nno-dist'
# A version that is public already is refused before anything slow, and --finish is named.
sed 's#^case "$\*" in #case "$*" in *"release view"*) echo "${PUBLIC_DRAFT:-false}" ;; #' "$rd/bin/gh" > "$rd/bin/gh.public"
mkdir -p "$rd/bin-public"; mv "$rd/bin/gh.public" "$rd/bin-public/gh"; chmod +x "$rd/bin-public/gh"
public_run() { (cd "$rd/repo" && PATH="$rd/bin-public:$rd/bin:$PATH" env -u DEVELOPER_ID -u NOTARY_PROFILE -u RELEASE_REPO -u TAP_DIR ./release.sh --publish --dry-run "$@" 2>&1; echo "rc=$?"); }
out="$(public_run)"
expect "release: a public version stops before the build and names --finish" "$(grep -c -e 'is published already.*--finish' -e '^rc=1' -e '^Dry run' <<<"$out")" "2"
expect "release: --force-republish goes on" "$(public_run --force-republish | grep -c -e '^Dry run' -e '^rc=0')" "2"
expect "release: a draft goes on" "$(PUBLIC_DRAFT=true public_run | grep -c -e '^Dry run' -e '^rc=0')" "2"
# A release never takes the Sparkle feed or key from the environment (local update tests only).
expect "release: SPARKLE_FEED_URL and SPARKLE_PUBLIC_KEY from the environment are ignored" \
  "$(cd "$rd/repo" && PATH="$rd/bin:$PATH" SPARKLE_FEED_URL=https://evil.test/appcast.xml SPARKLE_PUBLIC_KEY=AAAA ./release.sh --publish --dry-run 2>&1 | grep -c -e 'ignoring SPARKLE_FEED_URL' -e 'ignoring SPARKLE_PUBLIC_KEY')" "2"
# CLI-039: the guard matrix. Every command that changes something, in observer mode: refused, nothing
# sent that writes (POST, PATCH, PUT, DELETE). Every production start with the window closed: refused.
export RENDER_API_KEY=rnd_test
# curl stand-in lines are "curl POST <url>"; vercel and gh say "--method POST" or "-X POST".
writes() { grep -c -E '^curl (POST|PATCH|PUT|DELETE) |(-X|--method)[ =]*(POST|PATCH|PUT|DELETE)|^vercel (deploy|redeploy|rollback|remove|promote)( |$)' "$e2e/calls.log"; }
m39=""
for c in "deploy web" "deploy api --preview" "vercel deploy web" "vercel deploy-json web" "vercel rollback web" "vercel cancel dpl_1" \
         "vercel autodeploy-off web" "vercel map web me/app" "render deploy api" "render deploy-json api" "render rollback api" \
         "render cancel srv-1 dep-2" "render autodeploy-off api" "deploy-changed --yes" "deploy-changed --when-green --yes" \
         "autodeploy allow vercel web 2" "autodeploy revoke all --all" "autofix" "autofix --only vercel web" "guard" "hook deploy web"; do
  fresh
  # shellcheck disable=SC2086  # the command is words on purpose
  rc="$(DEPLOYS_READONLY=1 run "$O" "$E" $c)"
  if [ "$rc" = 0 ] || ! grep -q 'Observer mode' "$E" || [ "$(writes)" != 0 ]; then m39="$m39 [$c: rc=$rc writes=$(writes)]"; fi
done
expect "CLI-039: observer mode refuses every write command, nothing written" "${m39:-none}" "none"
m39=""; echo '{"deny":[{"from":"00:00","to":"24:00","reason":"closed for the matrix"}]}' > "$e2e/config/window.json"
for c in "deploy web" "vercel deploy web" "vercel deploy-json web" "render deploy api" "render deploy-json api" "deploy-changed --yes"; do
  fresh
  # shellcheck disable=SC2086  # the words of the command
  rc="$(run "$O" "$E" $c)"
  if [ "$rc" = 0 ] || [ "$(writes)" != 0 ]; then m39="$m39 [$c: rc=$rc writes=$(writes)]"; fi
done
expect "CLI-039: a closed window refuses every production start" "${m39:-none}" "none"
fresh
expect "CLI-039: a preview is not held by the window" "$(run "$O" "$E" vercel deploy web --preview >/dev/null; grep -c 'closed for the matrix' "$E")" "0"
rm -f "$e2e/config/window.json"; unset RENDER_API_KEY
# PRV-129: cache file names are one per key (a_b/c and a/b_c used to share one file).
expect "PRV-129: two repos that tr would merge get two names" \
  "$( (DEPLOYS_LIB=1 . "$deploys_src"; set +e; [ "$(cache_name 'a_b/c@main')" != "$(cache_name 'a/b_c@main')" ] && echo two; cache_name 'me/app@main') )" $'two\nme_app_main'
# CLI-027: a command about one project asks GitHub about that one only.
l27='[{"name":"app","repo":"me/app","ref":"main","deployable":true,"lastSha":"aaaa"},{"name":"other","id":"prj_o","repo":"me/other","ref":"main","deployable":true,"lastSha":"aaaa"}]'
expect "CLI-027: DEPLOYS_ONLY keeps one row (by name or id)" \
  "$(DEPLOYS_ONLY=app with_heads "$l27" | jq -c 'map(.name)'; DEPLOYS_ONLY=x DEPLOYS_ONLY_ID=prj_o with_heads "$l27" | jq -c 'map(.name)')" $'["app"]\n["other"]'
expect "CLI-027: no match keeps the whole list" "$(DEPLOYS_ONLY=nope with_heads "$l27" | jq length)" "2"
# CLI-028: a job log past its limit is renamed to .1 (never emptied in place); a small one stays.
mkdir -p "$tmp/h28/Library/Logs"; head -c 2000 /dev/zero | tr '\0' x > "$tmp/h28/Library/Logs/DeployCenter-guard.log"; echo small > "$tmp/h28/Library/Logs/DeployCenter-autofix.log"
# shellcheck disable=SC2034  # read by the sourced script
expect "CLI-028: the big log moves to .1, the small one stays" "$( (HOME="$tmp/h28" DEPLOYS_LOG_MAX_BYTES=1000 DEPLOYS_LOG_ROTATE=1; log_rotate DeployCenter-guard; log_rotate DeployCenter-autofix
  cd "$tmp/h28/Library/Logs" && ls | paste -sd' ' -; wc -c < DeployCenter-guard.log.1 | tr -d ' ') )" $'DeployCenter-autofix.log DeployCenter-guard.log.1\n2000'
# Doctor: provider objects that share key names are nested, never merged into repeated keys.
mkdir -p "$tmp/pdoc/providers" "$tmp/pdoc/cfg"; cp deploys "$tmp/pdoc/"; cp -R lib "$tmp/pdoc/"; cp providers/render.sh "$tmp/pdoc/providers/"
for z in zz1 zz2; do
  printf '%s\n' "${z}_meta() { echo '{\"id\":\"$z\",\"label\":\"$z\",\"noun\":\"site\",\"defaultOn\":true,\"caps\":{}}'; }" "${z}_ready() { return 0; }" \
    "${z}_doctor() { printf '{\\n\"provider\":\"$z\",\\n\"tokenOk\":true}\\n'; }" > "$tmp/pdoc/providers/$z.sh"
done
doc="$(env -u DEPLOYS_LIB DEPLOYS_CONFIG="$tmp/pdoc/cfg" HOME="$tmp/pdoc" RENDER_API_KEY=rnd_test /bin/bash "$tmp/pdoc/deploys" doctor 2>/dev/null)"
# Plain-key objects sit under providers.<p> and, as on main, under <p> at the top: never side by side.
expect "doctor: no repeated keys, each provider under providers" \
  "$(echo "$doc" | grep -o '"provider"' | wc -l | tr -d ' '; echo "$doc" | jq -c '[.renderKey, .providers.zz1.provider, .providers.zz2.tokenOk, has("provider"), .providers.render.renderKey, .zz2.provider]')" \
  $'4\n[true,"zz1",true,false,true,"zz2"]'
# CLI-022: a hanging CLI is ended after DEPLOYS_TIMEOUT; 0 means no limit.
expect "CLI-022: with_timeout ends a hanging command" "$(s0=$SECONDS; with_timeout 1 /bin/sleep 5; rc=$?; [ $((SECONDS - s0)) -lt 4 ] && echo "fast rc>0:$([ "$rc" != 0 ] && echo yes)")" "fast rc>0:yes"
expect "CLI-022: 0 is no limit, the answer passes through" "$(with_timeout 0 /bin/echo hi)" "hi"
# CLI-039 control: the matrix's "writes" does see a real start, so its zeros mean something.
export RENDER_API_KEY=rnd_test; fresh
expect "CLI-039: a real start is counted as a write" "$(run "$O" "$E" deploy web >/dev/null; [ "$(writes)" -gt 0 ] && echo seen)" "seen"
m39=""; echo '{"deny":[{"from":"00:00","to":"24:00","reason":"closed for the matrix"}]}' > "$e2e/config/window.json"
for c in "deploy web" "vercel deploy web" "render deploy api" "deploy-changed --yes"; do
  fresh
  # shellcheck disable=SC2086  # the words of the command
  run "$O" "$E" $c >/dev/null; grep -q 'closed for the matrix' "$E" || m39="$m39 [$c]"
done
expect "CLI-039: each closed-window refusal names the window" "${m39:-none}" "none"
rm -f "$e2e/config/window.json"; unset RENDER_API_KEY
# CLI-035: --expect makes only that answer healthy; --follow is accepted.
export RENDER_API_KEY=rnd_test; fresh
expect "CLI-035: a 200 is not the expected 404: failed, not rolled back" "$(run "$O" "$E" verify web --expect 404 --no-rollback; rolled)" $'2\n0'
expect "CLI-035: 2xx accepts a 200, with --follow" "$(run "$O" "$E" verify web --expect 2xx --follow; rolled)" $'0\n0'
expect "CLI-035: a bad --expect is refused" "$(run "$O" "$E" verify web --expect ok; grep -c 'takes a status' "$E")" $'3\n1'
unset RENDER_API_KEY
# CLI-028 follow-up: the job itself turns rotation on (DEPLOYS_LOG_ROTATE in the plist).
mkdir -p "$tmp/j28/agents"
( PATH="$af/bin:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/j28/agents" af_schedule_on >/dev/null )
expect "CLI-028: the job carries DEPLOYS_LOG_ROTATE=1" "$(grep -c '<key>DEPLOYS_LOG_ROTATE</key><string>1</string>' "$tmp/j28/agents/app.deploycenter.autofix.plist")" "1"
# CLI-030: without launchd, schedule on writes nothing and prints the cron line.
mkdir -p "$tmp/nolc"; for b in sed dirname basename; do ln -sf "$(command -v "$b")" "$tmp/nolc/$b"; done
# shellcheck disable=SC2123  # a PATH without launchctl is the point
expect "CLI-030: no launchd: a cron line, no job file" "$( (PATH="$tmp/nolc"; DEPLOYS_LAUNCH_DIR="$tmp/j30"; job_on app.deploycenter.autofix 600 DeployCenter-autofix autofix) | grep -c "^\*/10 \* \* \* \* mkdir -p .* && PATH=.* /bin/bash '.*deploys' 'autofix' >>"; [ -e "$tmp/j30" ] && echo file || echo none)" $'1\nnone'
# ===== CLI features track =====
# hooks.d: deploys' own keys are not passed on, minimal keeps the basics.
hp="$(mktemp -d)"; mkdir -p "$hp/hooks.d"
printf '#!/bin/sh\necho "own=${DEPLOYS_ROUTINE_TOKEN:-none} host=${VERCEL_TOKEN:-none} mine=${MY_HOOK_VAR:-none}"\n' > "$hp/hooks.d/pre-deploy-env"; chmod 700 "$hp/hooks.d" "$hp/hooks.d/pre-deploy-env"
hrun() { DEPLOYS_CONFIG="$hp" DEPLOYS_ROUTINE_TOKEN=r1 VERCEL_TOKEN=v1 MY_HOOK_VAR=m1 DEPLOYS_LIB=1 bash -c '. ./deploys; hook_run pre-deploy vercel web abc' 2>&1; }
expect "hooks.d: deploys' own keys are not passed on" "$(hrun)" "own=none host=v1 mine=m1"
expect "hooks.d: DEPLOYS_HOOK_ENV=minimal drops the rest" "$(DEPLOYS_HOOK_ENV=minimal hrun)" "own=none host=none mine=none"
expect "hooks.d: DEPLOYS_HOOK_KEEP keeps a name" "$(DEPLOYS_HOOK_ENV=minimal DEPLOYS_HOOK_KEEP=MY_HOOK_VAR hrun)" "own=none host=none mine=m1"
printf '#!/bin/sh\nexit 1\n' > "$hp/hooks.d/pre-deploy-env"
expect "hooks.d: exported names like its own locals cannot skip a failing hook" "$(h=true n=x hto=x mode=x keep=x v=x DEPLOYS_HOOK_ENV=minimal hrun >/dev/null; echo $?)" "1"
rm -rf "$hp"

# INT-082: deploys hooks install chains an existing pre-push, uninstall puts it back.
hk="$tmp/hk"; mkdir -p "$hk"; git -C "$hk" init -q
printf '#!/bin/bash\ncat > "%s/got"; exit "${LOCAL_RC:-0}"\n' "$hk" > "$hk/.git/hooks/pre-push"; chmod +x "$hk/.git/hooks/pre-push"
expect "INT-082: install moves the old hook aside" "$(run "$O" "$E" hooks install "$hk"; [ -x "$hk/.git/hooks/pre-push.local" ] && [ -x "$hk/.git/hooks/pre-push.deploys" ] && echo both)" $'0\nboth'
expect "INT-082: install twice does not chain itself" "$(run "$O" "$E" hooks install "$hk"; grep -c 'got' "$hk/.git/hooks/pre-push.local"; run "$O" "$E" hooks status "$hk" --json; jq -c '[.installed, .chained]' "$O")" $'0\n1\n0\n[true,true]'
push() { printf 'refs/heads/main 1111111111111111111111111111111111111111 refs/heads/main 0000000000000000000000000000000000000000\n' | DEPLOYS=true "$hk/.git/hooks/pre-push" origin git@github.com:me/app.git; echo $?; }
expect "INT-082: the old hook gets the refs and its no stops the push" "$(push; cut -c1-15 "$hk/got"; LOCAL_RC=3 push)" $'0\nrefs/heads/main\n3'
expect "INT-082: uninstall puts the old hook back" "$(run "$O" "$E" hooks uninstall "$hk"; grep -c got "$hk/.git/hooks/pre-push"; find "$hk/.git/hooks" -name 'pre-push.local' -o -name 'pre-push.deploys' | wc -l | tr -d ' ')" $'0\n1\n0'
git -C "$hk" config core.hooksPath .githooks
expect "INT-082: core.hooksPath is where it goes" "$(run "$O" "$E" hooks install "$hk"; [ -f "$hk/.githooks/pre-push" ] && echo there)" $'0\nthere'
git -C "$hk" config --unset core.hooksPath; mkdir -p "$hk/.husky"
expect "INT-082: with Husky only the line to add" "$(run "$O" "$E" hooks install "$hk"; grep -c 'Add this line to .husky/pre-push' "$O"; grep -c deploy-center "$hk/.git/hooks/pre-push")" $'0\n1\n0'
# FEA-114: plan is the deploy-changed preview with a price, and starts nothing.
fresh
run "$O" "$E" deploy-changed --json >/dev/null; dc="$(jq -c 'map([.platform, .name, .action])' "$O")"
expect "FEA-114: plan --json lists what deploy-changed would start, each with a price field" \
  "$(run "$O" "$E" plan --json; jq -c '[.kind, .estimate, (.projects | map([.platform, .name, .action])), (.projects | all(has("usd") and has("priceSource"))), .total.builds]' "$O"; grep -c POST "$e2e/calls.log")" \
  $'0\n["plan",true,'"$dc"',true,'"$(echo "$dc" | jq length)"']'$'\n0'
expect "plan --since: a window that holds the old commit keeps the list, a short one empties it" \
  "$(run "$O" "$E" plan --json --since 100000d >/dev/null; jq '.projects | length' "$O"; run "$O" "$E" plan --json --since 1h >/dev/null; jq '.projects | length' "$O")" "$(jq length <<<"$dc")"$'\n0'
expect "plan --since: a bad time is refused" "$(run "$O" "$E" plan --since soon)" "2"
expect "FEA-114: deploy-changed --json is unchanged (no price fields)" "$(run "$O" "$E" deploy-changed --json; jq -c '.[0] | keys' "$O")" $'0\n["action","commits","name","platform","risk","sha"]'
expect "FEA-010: price set is read by plan (a rate, not billing)" \
  "$(run "$O" "$E" price set render 0.5; run "$O" "$E" price --json; jq -c '[.renderUsdPerMinute, .source.render]' "$O")" $'0\n0\n[0.5,"file"]'
expect "FEA-010: the env variable wins over prices.json" "$(DEPLOYS_RENDER_USD_PER_MIN=0.25 run "$O" "$E" price --json; jq -c '[.renderUsdPerMinute, .source.render]' "$O")" $'0\n[0.25,"env"]'
expect "price set: leading zeros are dropped (007 is no JSON number)" "$(run "$O" "$E" price set render 007; run "$O" "$E" price --json; jq -c '.renderUsdPerMinute' "$O")" $'0\n0\n7'
expect "FEA-010: a price that is no number is refused" "$(run "$O" "$E" price set vercel cheap; grep -c 'a number like' "$E")" $'1\n1'
run "$O" "$E" price unset render >/dev/null
expect "price set: any provider id is stored" "$(run "$O" "$E" price set netlify 0.007; run "$O" "$E" price --json; jq -c '[.netlifyUsdPerMinute, .source.netlify]' "$O")" $'0\n0\n[0.007,"file"]'
expect "price set: an unknown provider is refused" "$(run "$O" "$E" price set nosuchhost 1; grep -c 'a provider id' "$E")" $'2\n1'
expect "price: DEPLOYS_<P>_USD_PER_MIN wins for any provider" "$(DEPLOYS_NETLIFY_USD_PER_MIN=0.5 run "$O" "$E" price --json; jq -c '[.netlifyUsdPerMinute, .source.netlify]' "$O")" $'0\n[0.5,"env"]'
run "$O" "$E" price unset netlify >/dev/null
# FEA-009: costs says which days it could not read, and sums per month.
expect "FEA-009: costs counts unread days as missing, not as \$0" "$(run "$O" "$E" costs 3; jq -c '[.missingDays, (.days | length)]' "$O")" $'0\n[3,0]'
expect "FEA-009: costs sums per month" \
  "$(BILL='{"BilledCost":2,"ServiceName":"Build","Tags":{"ProjectName":"web"}}' run "$O" "$E" costs 2; jq -c '[.missingDays, (.months | map(.build) | add)]' "$O")" $'0\n[0,4]'
# FEA-002: the budget brake of deploy-changed --yes.
export DEPLOYS_JOURNAL="$e2e/journal.jsonl" RENDER_API_KEY=rnd_test
fresh; : > "$DEPLOYS_JOURNAL"; run "$O" "$E" budget set 1 >/dev/null
bill='{"BilledCost":5,"ServiceName":"Build","Tags":{"ProjectName":"web"}}'
# A fixed day in the middle of a month: on the 1st no day of this month is billed yet.
export DEPLOYS_TEST_TODAY=2026-11-15
  expect "FEA-002: over budget, deploy-changed --yes starts nothing" \
    "$(BILL="$bill" run "$O" "$E" deploy-changed --yes; started; grep -c 'Over budget' "$E")" $'1\n0\n1'
  expect "FEA-002: --force \"why\" goes ahead and journals it" \
    "$(BILL="$bill" run "$O" "$E" deploy-changed --yes --force "release day"; started; grep -c 'over budget.*release day' "$DEPLOYS_JOURNAL")" $'0\n2\n2'
  expect "FEA-002: plan says it would go over" "$(BILL="$bill" run "$O" "$E" plan --json; jq -c '.budget | [.monthlyUsd, .over]' "$O")" $'0\n[1,true]'
  expect "FEA-002: only this month's days count" "$(BILL="$bill" run "$O" "$E" budget; cat "$O")" $'0\n$70 of $1 spent this month.'
unset DEPLOYS_TEST_TODAY
fresh
expect "FEA-002: unknown spending warns and goes ahead" "$(run "$O" "$E" deploy-changed --yes; started; grep -c 'budget is not checked' "$E")" $'0\n2\n1'
fresh; run "$O" "$E" budget set 1 --strict >/dev/null
expect "FEA-002: strict: unknown spending stops it" "$(run "$O" "$E" deploy-changed --yes; started; grep -c 'budget is strict' "$E")" $'1\n0\n1'
run "$O" "$E" budget off >/dev/null; fresh
# FEA-066/067/074: rules.json (the app's rule editor) in deploy-changed, plan and rules check.
cmpf="$tmp/cmp-docs.json"
echo '{"status":"ahead","ahead_by":1,"behind_by":0,"commits":[{"sha":"bbbb","commit":{"message":"docs","committer":{"date":"2026-01-02T00:00:00Z"}},"author":{"type":"User"}}],"files":[{"filename":"docs/guide.md","additions":1,"deletions":0},{"filename":"README.md","additions":1,"deletions":0}]}' > "$cmpf"
fresh
echo '{"rules":[{"name":"hold web","enabled":true,"when":{"projects":["vercel/web"]},"then":"hold"}]}' > "$e2e/config/rules.json"
expect "FEA-066: a hold rule leaves the project out of the preview, named" \
  "$(run "$O" "$E" deploy-changed --json; jq -c 'map(select(.name == "web")) | map([.action, .rule.name])' "$O")" $'0\n[["held-by-rule","hold web"]]'
expect "FEA-066: and out of --yes, as skipped" \
  "$(run "$O" "$E" deploy-changed --yes --json; jq -c 'map(select(.name == "web")) | map([.action, .reason])' "$O"; grep -c 'vercel api /v13/deployments' "$e2e/calls.log")" $'0\n[["skipped","held by the rule \\"hold web\\""]]\n0'
expect "FEA-066: plan does not count it" "$(run "$O" "$E" plan --json; jq -c '[(.projects | map(select(.name == "web")) | .[0].action), (.projects | map(select(.action == "held-by-rule")) | length)]' "$O")" $'0\n["held-by-rule",1]'
echo '{"rules":[{"name":"docs ship","when":{"projects":["vercel/*"],"paths":["docs/**","*.md"],"onlyPaths":true,"minAgeHours":1},"then":"deploy"},{"name":"all","when":{},"then":"deploy"}]}' > "$e2e/config/rules.json"
fresh
expect "FEA-067: only docs changed: --by-rules starts it (and nothing else)" \
  "$(BIG="$cmpf" run "$O" "$E" deploy-changed --by-rules --yes --json; jq -c 'map([.name, .action])' "$O")" $'0\n[["web","started"]]'
expect "FEA-066: rules check says why not, and ignores a rule without a condition" \
  "$(run "$O" "$E" rules check --json; jq -c 'map(select(.project == "vercel/web")) | map([.rule, .matched, .unmet[0]])' "$O")" \
  $'0\n[["docs ship",false,"the changed files are not known"],["all",false,"a deploy rule without a condition is ignored"]]'
echo '{"rules":[{"name":"young","when":{"minAgeHours":999999},"then":"deploy"}]}' > "$e2e/config/rules.json"
expect "FEA-074: minAgeHours: too young does not match" "$(run "$O" "$E" deploy-changed --by-rules --json; jq length "$O")" $'0\n0'
echo '{"rules":[{"name":"many","when":{"minCommits":999999},"then":"deploy"}]}' > "$e2e/config/rules.json"
expect "rules: minCommits: too few waiting does not match" "$(run "$O" "$E" deploy-changed --by-rules --json; jq length "$O")" $'0\n0'
echo '{"rules":[{"name":"prs","when":{"minPRs":999999,"minAgeDays":1000},"then":"deploy"}]}' > "$e2e/config/rules.json"
expect "rules: minPRs and minAgeDays are AND, and say why not" "$(run "$O" "$E" rules check --json; jq -c 'map(select(.matched | not)) | map(.unmet | length) | max' "$O")" $'0\n2'
echo '{"rules":' > "$e2e/config/rules.json"; fresh
expect "FEA-066: a broken rules.json stops deploys" "$(run "$O" "$E" deploy-changed --yes; started; grep -c 'rules.json could not be read' "$E")" $'1\n0\n1'
rm -f "$e2e/config/rules.json"
expect "FEA-066: --by-rules without rules is refused" "$(run "$O" "$E" deploy-changed --by-rules; grep -c 'needs rules.json' "$E")" $'1\n1'
fresh
# FEA-032/029/039: details names lines that look like secrets (never the value), lockfiles, signatures.
sec="$tmp/cmp-secret.json"
printf '%s' '{"status":"ahead","commits":[{"sha":"bbbb","commit":{"message":"x","committer":{"date":"2026-01-02T00:00:00Z"},"verification":{"verified":false,"reason":"unsigned"}},"author":{"type":"User"}}],"files":[{"filename":"src/a.js","additions":2,"deletions":1,"patch":"@@ -1,2 +10,3 @@\n ctx\n+const k = \"AKIAABCDEFGHIJKLMNOP\"\n-old\n+fine"},{"filename":"web/package-lock.json","additions":30,"deletions":4}]}' > "$sec"
expect "FEA-032: a key shape in an added line: file, line and kind, no value" \
  "$(BIG="$sec" run "$O" "$E" details me/app aaaa main; jq -c .secrets "$O"; grep -c AKIAABCD "$O")" $'0\n[{"file":"src/a.js","line":11,"kind":"aws-access-key"}]\n0'
expect "FEA-029/039: lockfiles with their lines, unsigned commits counted" \
  "$(BIG="$sec" run "$O" "$E" details me/app aaaa main; jq -c '[.lockfiles, .unverified, .commits[0].verified]' "$O")" $'0\n[[{"file":"web/package-lock.json","additions":30,"deletions":4}],1,false]'
# FEA-041: each journal line carries the SHA-256 of the line before.
: > "$DEPLOYS_JOURNAL"; fresh
run "$O" "$E" deploy-changed --yes --force "x" >/dev/null 2>&1
DEPLOYS_NOW="fri 16:00 2026-11-13" run "$O" "$E" deploy-changed --yes --force "x" >/dev/null 2>&1
echo '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$e2e/config/window.json"; : > "$DEPLOYS_JOURNAL"; fresh
DEPLOYS_NOW="fri 16:00 2026-11-13" run "$O" "$E" deploy-changed --yes --force "two" >/dev/null
first="$(head -n 1 "$DEPLOYS_JOURNAL" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
expect "FEA-041: prevHash: null first, then the hash of the line before" \
  "$(jq -sc '[.[0].prevHash, (.[1].prevHash | length)]' "$DEPLOYS_JOURNAL"; sed -n 2p "$DEPLOYS_JOURNAL" | jq -r .prevHash | grep -c "^$first$")" $'[null,64]\n1'
rm -f "$e2e/config/window.json"; fresh
# FEA-068: the daily deploy as a job at a time of day (launchd stand-in), or the cron line.
mkdir -p "$tmp/j68"
( PATH="$af/bin:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/j68" job_on app.deploycenter.daily @07:30 DeployCenter-daily deploy-changed --yes --when-green >/dev/null )
expect "FEA-068: the job starts at 07:30, with the flags" \
  "$(grep -c '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>7</integer><key>Minute</key><integer>30</integer></dict>' "$tmp/j68/app.deploycenter.daily.plist"; grep -c '<string>deploy-changed</string><string>--yes</string><string>--when-green</string>' "$tmp/j68/app.deploycenter.daily.plist")" $'1\n1'
# shellcheck disable=SC2123  # a PATH without launchctl is the point
expect "FEA-068: without launchd the cron line runs at 07:30" "$( (PATH="$tmp/nolc"; job_on app.deploycenter.daily @07:30 DeployCenter-daily deploy-changed --yes) | grep -c "^30 7 \* \* \* mkdir -p .* && PATH=.* 'deploy-changed' '--yes' >>")" "1"
expect "FEA-068: a time that is none is refused, nothing written" "$(run "$O" "$E" schedule daily 25:00; grep -c 'HH:MM' "$E"; [ -e "$e2e/config/schedule.json" ] && echo file || echo none)" $'1\n1\nnone'
expect "FEA-068: status without a schedule" "$(run "$O" "$E" schedule status --json; jq -c '[.at, .scheduled]' "$O")" $'0\n[null,false]'
expect "FEA-068: observers cannot schedule deploys" "$(DEPLOYS_READONLY=1 run "$O" "$E" schedule daily 08:00; grep -c 'Observer mode' "$E")" $'1\n1'
# PRV-130: lib/http.sh, the call the providers share: key on stdin, reads asked again, POST not.
hb="$tmp/http/bin"; mkdir -p "$hb"
cat > "$hb/curl" <<'C'
#!/bin/bash
k="$(cat)"; echo "$*|$k" >> "$HTTP_LOG"
case "$HTTP_MODE" in ok) printf '%s\n200' '{"ok":true}' ;; down) printf '%s\n503' 'busy' ;; auth) printf '%s\n401' 'no' ;; esac
C
printf '#!/bin/bash\nexit 0\n' > "$hb/sleep"; chmod +x "$hb/curl" "$hb/sleep"
hcall() { ( PATH="$hb:$PATH"; export HTTP_LOG="$tmp/http/log" HTTP_MODE="$1"; : > "$HTTP_LOG"; . ./lib/http.sh; export HTTP_AUTH="Authorization: Bearer sekret" HTTP_FIX="deploys x set-key"; ( http_call X "$2" "https://api.x.test/v1/things" ) 2>&1; echo "|rc=$?"; ) }
expect "PRV-130: a 2xx gives the body" "$(hcall ok GET)" '{"ok":true}|rc=0'
expect "PRV-130: the key goes on stdin, not in the arguments" "$(hcall ok GET >/dev/null; grep -c '|header = "Authorization: Bearer sekret"' "$tmp/http/log"; cut -d'|' -f1 "$tmp/http/log" | grep -c sekret)" $'1\n0'
expect "PRV-130: a 503 read is asked three times, a POST once" "$(hcall down GET >/dev/null; wc -l < "$tmp/http/log" | tr -d ' '; hcall down POST >/dev/null; wc -l < "$tmp/http/log" | tr -d ' ')" $'3\n1'
expect "PRV-130: a 401 says what to do" "$(hcall auth GET)" 'Error: X GET /v1/things -> HTTP 401 (the key is wrong or expired: deploys x set-key) [E-AUTH-401]: no'$'\n''|rc=1'
# FEA-078: doctor says GitHub's budget (null when not logged in).
expect "FEA-078: doctor has githubRateLimit" "$(run "$O" "$E" doctor; jq -c 'has("githubRateLimit")' "$O")" $'0\ntrue'
# FEA-007: a build nobody started from here has its minutes, and dollars where a rate is set.
echo '{"web":{"org":"me","repo":"web","offAt":1}}' > "$REPOS"
tv='{"deployments":[{"name":"web","source":"git","created":1767000000000,"buildingAt":1767000000000,"ready":1767000090000},{"name":"web","source":"git","created":1767000000000}]}'
expect "FEA-007: triggers: minutes and usd per build, null when unknown" \
  "$(echo "$tv" | trig_vercel_rows 0.1 | jq -sc 'map([.minutes, .usd])'):$(echo "$tv" | trig_vercel_rows "" | jq -sc 'map(.usd)')" '[[1.5,0.15],[null,null]]:[null,null]'
nms=$(( $(date +%s) * 1000 - 60000 ))   # a minute ago: after auto-deploy was turned off, inside the 24 h
tv2='{"deployments":[{"name":"web","source":"git","created":'$nms',"buildingAt":'$nms',"ready":'$((nms + 90000))'},{"name":"web","source":"cli","created":'$nms'}]}'
cp "$e2e/config/vercel-repos.json" "$e2e/repos.bak" 2>/dev/null; echo '{"web":{"org":"me","repo":"web","offAt":1}}' > "$e2e/config/vercel-repos.json"
expect "FEA-007: deploys triggers lists the git build, not the one started by hand" \
  "$(TRIG="$tv2" run "$O" "$E" triggers; jq -c '[.[] | select(.kind == "vercel-build") | [.where, .minutes]]' "$O")" $'0\n[["web",1.5]]'
if [ -f "$e2e/repos.bak" ]; then mv "$e2e/repos.bak" "$e2e/config/vercel-repos.json"; else rm -f "$e2e/config/vercel-repos.json"; fi
# lib/http.sh: a body from a file, and the response headers kept where asked.
echo '{"big":1}' > "$tmp/http/body.json"
out="$( ( PATH="$hb:$PATH"; export HTTP_LOG="$tmp/http/log" HTTP_MODE=ok; : > "$HTTP_LOG"; . ./lib/http.sh; export HTTP_HEADERS="$tmp/http/h.txt"; http_call X POST https://api.x.test/v1/things "@$tmp/http/body.json" ) 2>&1)"
expect "http_call: @file is sent as the body, -D keeps the headers" "$out:$(grep -c -- "--data-binary @$tmp/http/body.json" "$tmp/http/log"):$(grep -c -- "-D $tmp/http/h.txt" "$tmp/http/log")" '{"ok":true}:1:1'
out="$( ( PATH="$hb:$PATH"; export HTTP_LOG="$tmp/http/log" HTTP_MODE=ok; : > "$HTTP_LOG"; . ./lib/http.sh; http_call X POST https://api.x.test/v1/things "@$tmp/http/none.json" ) 2>&1)"; rc=$?
expect "http_call: a body file that is not there is an error, no call" "$rc:$(echo "$out" | grep -c 'cannot be read'):$(grep -c . "$tmp/http/log")" "1:1:0"
# FEA-110: --dry-run for autodeploy-on only goes to a provider whose meta says onDryRun. Vercel
# says so (providers/vercel.sh): the plan comes, and nothing is connected again.
fresh
expect "FEA-110: vercel autodeploy-on --dry-run is a plan, nothing posted" \
  "$(run "$O" "$E" vercel autodeploy-on web --dry-run; grep -c 'Dry run: nothing changed' "$O"; grep -c 'no dry run' "$E"; grep -c 'POST' "$e2e/calls.log")" $'0\n1\n0\n0'
fresh
expect "logs --runtime: Vercel asks vercel logs; an answer that is no log is an error" \
  "$(run "$O" "$E" logs web --runtime; grep -c 'could not read the runtime log' "$E"; grep -c 'vercel logs --project web' "$e2e/calls.log")" $'1\n1\n1'
# ===== end CLI track =====
# --- bump.sh: VERSION, changelog, site, and the MCP server and plugin that ship in the app ---
bp="$tmp/bump"; mkdir -p "$bp/scripts" "$bp/site" "$bp/integrations/mcp" "$bp/integrations/claude-code/.claude-plugin"
cp scripts/bump.sh "$bp/scripts/"; echo 1.2.3 > "$bp/VERSION"
printf '# Changes\n\n## Unreleased\n\n- a fix\n\n## 1.2.3\n' > "$bp/CHANGELOG.md"
printf '<p>Version 1.2.3 · x</p>\n{"softwareVersion": "1.2.3"}\n' > "$bp/site/index.html"
printf '{\n  "name": "deploys-mcp",\n  "version": "1.2.3",\n  "dependencies": { "x": "1.2.3" }\n}\n' > "$bp/integrations/mcp/package.json"
printf '{"name":"deploys-mcp","version":"1.2.3","packages":{"":{"version":"1.2.3"},"node_modules/x":{"version":"1.2.3"}}}\n' > "$bp/integrations/mcp/package-lock.json"
printf 'const VERSION = JSON.parse(readFileSync(new URL("./package.json", import.meta.url))).version;\n' > "$bp/integrations/mcp/server.mjs"
printf '{\n  "name": "deploys",\n  "version": "1.2.3"\n}\n' > "$bp/integrations/claude-code/.claude-plugin/plugin.json"
bash "$bp/scripts/bump.sh" minor >/dev/null 2>&1
expect "bump: VERSION, site, MCP and plugin versions" "$(cat "$bp/VERSION") $(grep -c '1.3.0' "$bp/site/index.html") $(jq -r .version "$bp/integrations/mcp/package.json") $(jq -r '.version, .packages[""].version' "$bp/integrations/mcp/package-lock.json" | tr '\n' ' ')$(jq -r .version "$bp/integrations/claude-code/.claude-plugin/plugin.json")" \
  "1.3.0 2 1.3.0 1.3.0 1.3.0 1.3.0"
expect "bump: dependency versions stay" "$(jq -r .dependencies.x "$bp/integrations/mcp/package.json") $(jq -r '.packages["node_modules/x"].version' "$bp/integrations/mcp/package-lock.json")" "1.2.3 1.2.3"
printf '<p>Version 9.9.9 · x</p>\n' > "$bp/site/index.html"
printf -- '- more\n' >> "$bp/CHANGELOG.md"
sed -i.bak 's/^## 1.3.0$/## Unreleased/' "$bp/CHANGELOG.md" && rm -f "$bp/CHANGELOG.md.bak"
bash "$bp/scripts/bump.sh" 1.4.0 >/dev/null 2>&1; expect "bump: a site line that is not found fails" "$?" "1"
# The CLI and provider fixes of round 6 (docs/IDEEN-6.md, section 3), with the stand-ins above.
# shellcheck source=cli-tests.sh
. tests/cli-tests.sh

echo
[ "$fails" = 0 ] && echo "All script tests passed." || { echo "$fails failed."; exit 1; }
