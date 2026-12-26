#!/bin/bash
# Tests for team mode (lib/team.sh): the merge order of the shared config, observer mode, and
# the two-person rule. No network: `gh` and `vercel` are stand-ins that answer from
# tests/fixtures/team. Run: tests/team-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# No test may wait on the terminal: stand-ins such as the fake `security` read stdin.
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in: $(printf '%s' "$2" | head -c 600)" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in: $(printf '%s' "$2" | head -c 600)" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" FIX="$PWD/tests/fixtures/team" CALLS="$tmp/calls.log"
# On a Mac the history is the app's own file, not one in DEPLOYS_CONFIG: keep the tests out of it.
export DEPLOYS_JOURNAL="$tmp/config/journal.jsonl"
export DEPLOYS_VERCEL_TEAM=tm1 GH_USER=dev-one GH_HEAD=""
# A fixed clock inside the repo file's window (mon–thu 09:00–16:00 UTC): the tests must not
# depend on when they run. Tests of the window itself set their own DEPLOYS_NOW (it counts
# only with DEPLOYS_TESTING=1).
export DEPLOYS_TESTING=1 DEPLOYS_NOW="tue 10:00 2026-11-10"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"; : > "$CALLS"

# gh: `gh api [flags] <path>`. Files in a repo come from fixtures/team/files, everything else
# from fixtures/team/api; GH_DOWN=<owner/repo> makes that repo answer 500, GH_USER is the login.
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) jqx="$2"; shift;; -H|--cache) shift;; --paginate) ;; -*) ;; *) path="$1";; esac; shift
done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
# The repo itself (not a path below it): readable unless named in GH_HIDDEN (a private repo seen as 404).
if [[ "$path" =~ ^repos/[^/]+/[^/]+$ ]]; then
  [ "$path" != "repos/${GH_HIDDEN:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  echo '{"full_name":"x"}' | answer; exit 0
fi
case "$path" in
  user) echo "{\"login\":\"$GH_USER\"}" | answer; exit 0 ;;
  repos/*/contents/*)
    repo="${path#repos/}"; repo="${repo%%/contents/*}"; file="${path#*/contents/}"
    [ "$repo" != "${GH_DOWN:-}" ] || { echo "gh: Server Error (HTTP 500)" >&2; exit 1; }
    [ -f "$FIX/files/$repo/$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -n --rawfile c "$FIX/files/$repo/$file" '{sha:"f1x", content:($c | @base64)}' | answer; exit 0 ;;
  repos/*/collaborators/*/permission)
    who="${path#*/collaborators/}"; who="${who%/permission}"
    [ "$who" != "${GH_PERM_DOWN:-}" ] || { echo "gh: Server Error (HTTP 500)" >&2; exit 1; }
    r=write; [ ! -f "$FIX/perm/$who" ] || r="$(cat "$FIX/perm/$who")"
    jq -n --arg r "$r" '{role_name:$r}' | answer; exit 0 ;;
  repos/acme/shop/commits/main|repos/acme/shop/commits/release)
    [ -n "$GH_HEAD" ] || exit 1; echo "{\"sha\":\"$GH_HEAD\"}" | answer; exit 0 ;;
  # The commit checked before a pinned production deploy: on the branch (providers/vercel.sh).
  repos/acme/shop/compare/*) echo '{"status":"identical"}' | answer; exit 0 ;;
esac
case "$path" in repos/*/pulls/*/reviews*) [ -z "${GH_REVIEWS_DOWN:-}" ] || { echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1; } ;; esac
# GH_BROKEN: every address holding it answers with a server error (GH_BROKEN_HTTP: with that status instead).
if [ -n "${GH_BROKEN:-}" ]; then case "$path" in *"$GH_BROKEN"*) echo "gh: Server Error (HTTP ${GH_BROKEN_HTTP:-500})" >&2; echo '{"message":"x"}'; exit 1 ;; esac; fi
f="$FIX/api/$(printf '%s' "$path" | tr '/?&=' '____').json"
[ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
answer < "$f"
GH
# vercel: the project exists; a deploy is logged with the commit it pins, and answers an id.
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
url="$2"; m=GET; input=""; shift 2
while [ $# -gt 0 ]; do case "$1" in --method) m="$2"; shift;; --input) input="$2"; shift;; esac; shift; done
case "$m $url" in
  "POST /v13/deployments"*) echo "vercel POST sha=$(jq -r '.gitSource.sha // "none"' "$input") ref=$(jq -r .gitSource.ref "$input") target=$(jq -r '.target // "preview"' "$input")" >> "$CALLS"
    echo '{"id":"dpl_1","url":"web-1.vercel.app","readyState":"QUEUED"}' ;;
  "GET /v9/projects/web"*|"GET /v9/projects/docs"*) echo '{"name":"x","id":"p1"}' ;;
  *) echo '{"error":{"message":"not found"}}'; exit 1 ;;
esac
VC
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
D=(bash ./deploys)
fresh() { rm -rf "$DEPLOYS_CONFIG/team-cache" "$DEPLOYS_CONFIG/locks"; }

# --- the merge order: repo file < this Mac's files ---
cat > "$DEPLOYS_CONFIG/vercel-repos.json" <<'EOF'
{"web":{"org":"acme","repo":"shop","ref":"main"},"docs":{"org":"acme","repo":"shop","ref":"main"}}
EOF
echo '["old-site"]' > "$DEPLOYS_CONFIG/ignored.json"
echo '{"projects":{"web":{"health":"/up","approvals":0},"playground":{"ignored":false}}}' > "$DEPLOYS_CONFIG/overrides.json"
printf 'acme/tools\nacme/empty\nacme/hidden\n' > "$DEPLOYS_CONFIG/team-repos"

# A repo added while GitHub is not asked is saved and said so, not silently.
expect "team add without GitHub says the repo was added" "$(DEPLOYS_NO_GITHUB=1 "${D[@]}" team add acme/later 2>&1 | grep -c '^acme/later: added')" "1"
printf 'acme/tools\nacme/empty\nacme/hidden\n' > "$DEPLOYS_CONFIG/team-repos"
export GH_HIDDEN=acme/hidden
cfg="$("${D[@]}" config --json)"; rc=$?
expect "config --json answers" "$rc" "0"
q() { echo "$cfg" | jq -r "$1"; }
expect "a project's repo file is found through vercel-repos.json" "$(q '.sources[] | select(.repo=="acme/shop") | "\(.found) \(.path)"')" "true deploy-center.json"
expect ".deploy-center.json is read when deploy-center.json is not there" "$(q '.sources[] | select(.repo=="acme/tools") | .path')" ".deploy-center.json"
expect "397: a repo GitHub hides (404) is an error, not 'no file'" "$(q '.sources[] | select(.repo=="acme/hidden") | "\(.found) \(.error // "")"' | cut -c1-56)" "false could not read: the repo cannot be read (HTTP 404)"
expect "a repo without a file is found:false, not an error" "$(q '.sources[] | select(.repo=="acme/empty") | "\(.found) \(.error)"')" "false null"
expect "branch: vercel-repos.json wins over the repo file" "$(q '.projects.web.branch | "\(.value) \(.from)"')" "main vercel-repos.json"
expect "health: overrides.json wins over the project entry" "$(q '.projects.web.health | "\(.value) \(.from)"')" "/up overrides.json"
expect "health: the file's default fills a project without one" "$(q '.projects.docs.health | "\(.value) \(.from)"')" "/api/health acme/shop:deploy-center.json"
expect "approvals: the file default applies to its projects" "$(q '.projects.web.approvals | "\(.value) \(.from)"')" "1 acme/shop:deploy-center.json"
expect "approvals: a project entry in the file may lower it" "$(q '.projects.docs.approvals.value')" "0"
# config --diff: only what this Mac's files change against the shared ones; team validate reads a repo's file.
diff="$("${D[@]}" config --diff --json)"
expect "config --diff: this Mac's health for web, with the shared value and the file" "$(echo "$diff" | jq -r '.[] | select(.project == "web" and .key == "health") | "\(.shared) \(.here) \(.from)"')" "/healthz /up overrides.json"
expect "config --diff: a lower approval here does not count, so it is no difference" "$(echo "$diff" | jq '[.[] | select(.key == "approvals")] | length')" "0"
expect "config --diff: nothing from the shared files alone" "$(echo "$diff" | jq '[.[] | select(.project == "docs" and .key == "health")] | length')" "0"
expect "config --diff: as a table" "$("${D[@]}" config --diff | grep -cE '^web +health +/healthz +/up +overrides.json')" "1"
out="$("${D[@]}" team validate acme/shop 2>&1)"; rc=$?
expect "team validate <repo>: names the file it read" "$rc:$(echo "$out" | grep -c '^acme/shop:deploy-center.json: ')" "0:1"
out="$("${D[@]}" team validate acme/empty 2>&1)"; rc=$?
expect "team validate <repo>: no file there" "$rc:$(echo "$out" | grep -c 'no deploy-center.json there')" "1:1"
out="$(GH_DOWN=acme/shop "${D[@]}" team validate acme/shop 2>&1)"; rc=$?
expect "team validate <repo>: an old copy is not checked in place of the file" "$rc:$(echo "$out" | grep -c ': ok$')" "1:0"
# A name that means two projects here: said as a note, the file stays ok.
printf '%s' '{"projects":{"web":{},"api":{"platform":"render"},"docs":{}}}' > "$tmp/names-team.json"
cp "$DEPLOYS_CONFIG/names.json" "$tmp/names.bak" 2>/dev/null || true
printf '%s' '[{"name":"web","platform":"vercel","id":"prj_1"},{"name":"web","platform":"render","id":"srv-1"},{"name":"api","platform":"render","id":"srv-2"},{"name":"api","platform":"render","id":"srv-3"},{"name":"docs","platform":"vercel","id":"prj_2"}]' > "$DEPLOYS_CONFIG/names.json"
out="$("${D[@]}" team validate "$tmp/names-team.json" 2>&1)"; rc=$?
expect "team validate: a name on two platforms or in two workspaces is noted, exit 0" \
  "$rc:$(echo "$out" | grep -c '^note: projects\.')$(echo "$out" | grep -c 'projects\.web .*Set "platform"')$(echo "$out" | grep -c 'projects\.api .*srv-2, render srv-3.*Rename one')" "0:211"
rm -f "$DEPLOYS_CONFIG/names.json"; [ ! -f "$tmp/names.bak" ] || cp "$tmp/names.bak" "$DEPLOYS_CONFIG/names.json"
expect "team validate: without names.json nothing is noted" "$("${D[@]}" team validate "$tmp/names-team.json" 2>&1 | grep -c '^note:')" "0"
# FEA-112: team init prints a deploy-center.json from these settings and writes nothing.
before="$(find "$DEPLOYS_CONFIG" -type f ! -path '*/team-cache/*' ! -path '*/locks/*' | sort | xargs cat 2>/dev/null | cksum)"
init="$("${D[@]}" team init acme/shop 2>/dev/null)"; rc=$?
expect "FEA-112: team init: this repo's projects with branch and health, the schema" \
  "$rc:$(echo "$init" | jq -c '[.version, (.projects | keys), .projects.web.branch, .projects.web.health, .projects.web.platform, (."$schema" | test("schema.json"))]')" \
  '0:[1,["api","docs","web"],"main","/up","vercel",true]'
expect "FEA-112: team init writes nothing" "$(find "$DEPLOYS_CONFIG" -type f ! -path '*/team-cache/*' ! -path '*/locks/*' | sort | xargs cat 2>/dev/null | cksum)" "$before"
out="$("${D[@]}" team init 2>&1)"; rc=$?
expect "FEA-112: team init without a repo is a usage line" "$rc:$(echo "$out" | grep -c 'team init <owner/repo>')" "2:1"
# team propose: the same file, checked; without --yes nothing is written and no pull request is opened.
: > "$CALLS"
out="$("${D[@]}" team propose acme/shop 2>&1)"; rc=$?
expect "team propose: prints the checked file, writes nothing" "$rc:$(echo "$out" | grep -c 'Checked: ok')" "0:1"
expect "team propose: without --yes no write call goes to GitHub" "$(grep -cE 'api (-X|--method) (POST|PUT)' "$CALLS")" "0"
out="$("${D[@]}" team propose 2>&1)"; rc=$?
expect "team propose without a repo is a usage line" "$rc:$(echo "$out" | grep -c 'team propose <owner/repo>')" "2:1"
out="$("${D[@]}" team propose acme/nothing-here 2>&1)"; rc=$?
expect "team propose for a repo with no project here says so" "$rc:$(echo "$out" | grep -c 'nothing to propose')" "1:1"
expect "approvals: the project entry wins over the file default" "$(q '.projects.api.approvals.value')" "2"
expect "a project named only in a file deploys from that repo" "$(q '.projects.api.repo | "\(.value) \(.from)"')" "acme/shop acme/shop:deploy-center.json"
expect "a project in another repo's file takes that repo" "$(q '.projects.cli | "\(.repo.value) \(.branch.value)"')" "acme/tools stable"
expect "window from the repo file" "$(q '.projects.web.window | "\(.value.from)-\(.value.to) \(.from)"')" "09:00-16:00 acme/shop:deploy-center.json"
expect "ignored: overrides.json counts a team-ignored project again" "$(q '.projects.playground.ignored | "\(.value) \(.from)"')" "false overrides.json"
expect "ignored: ignored.json still works" "$(q '.projects["old-site"].ignored | "\(.value) \(.from)"')" "true ignored.json"
expect "groups from the file" "$(q '.groups.shop.value | join(",")')" "api,web"
expect "observers of all files are joined" "$(q '.observers.value | join(",")')" "dev-five,dev-watcher"
expect "not an observer by default" "$(q '.readonly | "\(.value) \(.from)"')" "false default"

echo '{"days":["fri"],"from":"10:00","to":"12:00","tz":"UTC"}' > "$DEPLOYS_CONFIG/window.json"
echo '{"approvals":3,"projects":{"docs":{"approvals":1}}}' > "$DEPLOYS_CONFIG/overrides.json"
cfg="$("${D[@]}" config --json)"
expect "window.json wins over the repo file's window" "$(q '.projects.web.window | "\(.value.days[0]) \(.from)"')" "fri window.json"
expect "a higher local approvals number tightens" "$(q '.projects.web.approvals | "\(.value) \(.from)"')" "3 overrides.json"
# --- config --report: the files read and when, and where this Mac differs from the team ---
rep="$("${D[@]}" config --report --json)"; rc=$?
r() { echo "$rep" | jq -r "$1"; }
expect "config --report answers" "$rc" "0"
expect "config --report: a read file has its time" "$(r '.sources[] | select(.repo=="acme/shop") | "\(.found) \(.fetchedAt > 0)"')" "true true"
expect "config --report: window.json over the team window" "$(r '.differences[] | select(.project=="web" and .key=="window") | "\(.mac.days[0]) \(.team.days[0]) \(.files[0])"')" "fri mon window.json"
expect "config --report: a tighter number is named with the team's" "$(r '.differences[] | select(.project=="web" and .key=="approvals") | "\(.mac) \(.team) \(.files[0])"')" "3 1 overrides.json"
expect "config --report: a looser number does not count, so it is no difference" "$(r '[.differences[] | select(.project=="api" and .key=="approvals" and .mac < .team)] | length')" "0"
out="$("${D[@]}" config --report)"
has "config --report: says which file" "$out" "web  approvals: 3 (team: 1)  [overrides.json]"
has "config --report: lists the files read" "$out" "acme/shop  deploy-center.json  read 20"
cp "$DEPLOYS_CONFIG/window.json" "$tmp/window.keep"
echo '{"deny":[{"days":["sat"]}]}' > "$DEPLOYS_CONFIG/window.json"
has "config --report: closed times in window.json are named" "$("${D[@]}" config --report)" "every project  window: adds its own closed times  [window.json]"
cp "$tmp/window.keep" "$DEPLOYS_CONFIG/window.json"
expect "config: an unknown option is a usage error" "$("${D[@]}" config --nope >/dev/null 2>&1; echo $?)" "2"
expect "a higher local number for one project tightens it" "$(q '.projects.docs.approvals | "\(.value) \(.from)"')" "3 overrides.json"
# A local freeze (a deny list, also an emptied one) leaves the shared window in place.
for w in '{"deny":[]}' '{"deny":[{"days":["sun"]}]}' '{}' '{"tz":"UTC"}'; do
  echo "$w" > "$DEPLOYS_CONFIG/window.json"; cfg="$("${D[@]}" config --json)"
  expect "window.json $w keeps the shared window" "$(q '.projects.web.window | "\(.value.from)-\(.value.to) \(.from)"')" "09:00-16:00 acme/shop:deploy-center.json"
done
rm -f "$DEPLOYS_CONFIG/window.json"
echo '{"projects":{"web":{"health":"/up","approvals":0},"playground":{"ignored":false}}}' > "$DEPLOYS_CONFIG/overrides.json"
printf 'acme/tools\nacme/empty\n' > "$DEPLOYS_CONFIG/team-repos"; unset GH_HIDDEN   # an unreadable repo is never cached

# The cache: read once in ten minutes; a failure keeps the old copy, marked stale.
: > "$CALLS"; "${D[@]}" config --json >/dev/null
expect "the shared files are cached (no second read)" "$(grep -c 'contents/' "$CALLS")" "0"
c="$DEPLOYS_CONFIG/team-cache/acme_shop.json"; jq -c '.fetchedAt = 1577836800' "$c" > "$c.t" && mv "$c.t" "$c"; touch -t 202001010000 "$c"
cfg="$(GH_DOWN=acme/shop "${D[@]}" config --json)"
expect "GitHub down: the old copy is used, marked stale" "$(q '.sources[] | select(.repo=="acme/shop") | "\(.found) \(.stale)"'):$(q '.projects.web.approvals.value')" "true true:1"
rm -f "$DEPLOYS_CONFIG/team-cache/acme_tools.json"
cfg="$(GH_DOWN=acme/tools "${D[@]}" config --json)"
has "GitHub down and no copy: the error is named" "$(q '.sources[] | select(.repo=="acme/tools") | .error')" "HTTP 500"
cfg="$(DEPLOYS_NO_GITHUB=1 "${D[@]}" config --json)"
expect "DEPLOYS_NO_GITHUB reads the cache only" "$(q '.sources | length')" "3"
human="$("${D[@]}" config 2>&1)"
has "config prints each value with where it came from" "$human" "vercel-repos.json"

# ignore --undo on a project a shared file leaves out is written to overrides.json.
echo 'playground' > "$DEPLOYS_CONFIG/names"
echo '{}' > "$DEPLOYS_CONFIG/overrides.json"
"${D[@]}" ignore playground --undo >/dev/null
expect "ignore --undo of a team-ignored project overrides it" "$(jq -r '.projects.playground.ignored' "$DEPLOYS_CONFIG/overrides.json")" "false"
"${D[@]}" ignore playground >/dev/null
expect "ignore again removes that override" "$(jq -r '.projects.playground.ignored // "gone"' "$DEPLOYS_CONFIG/overrides.json")" "gone"
echo '{"projects":{"web":{"health":"/up"}}}' > "$DEPLOYS_CONFIG/overrides.json"

# --- observer mode ---
fresh; : > "$CALLS"
for cmd in "deploy web" "vercel deploy web" "vercel rollback web" "vercel autodeploy-off --all" "vercel map web acme/shop" \
           "render deploy api" "render rollback api" "render cancel s1 d1" "hook deploy site" "deploy-changed --yes" "autofix" \
           "autofix --only vercel web" "guard" "vercel autodeploy-on web" "render autodeploy-on api" "netlify deploy site" \
           "deploy-changed --when-green --yes" "deploy-changed --json --yes" "autodeploy allow vercel web 2" \
           "autodeploy revoke vercel web" "verify web"; do
  # shellcheck disable=SC2086  # the words of the command
  out="$(DEPLOYS_READONLY=1 "${D[@]}" $cmd 2>&1)"; rc=$?
  expect "DEPLOYS_READONLY=1 refuses: $cmd" "$rc:$(echo "$out" | grep -c 'Observer mode (DEPLOYS_READONLY is set)')" "1:1"
done
expect "observer mode made no call to Vercel, Render or GitHub" "$(grep -c . "$CALLS")" "0"
for cmd in "guard --dry-run" "autofix --dry-run" "autofix --only vercel web --dry-run" "guard status"; do
  # shellcheck disable=SC2086  # the words of the command
  out="$(DEPLOYS_READONLY=1 "${D[@]}" $cmd 2>&1)"
  hasnt "DEPLOYS_READONLY=1 lets a read through: $cmd" "$out" "Observer mode"
done
out="$(DEPLOYS_READONLY=1 "${D[@]}" deploy-changed 2>&1)"
hasnt "deploy-changed without --yes only shows, and is not refused" "$out" "Observer mode"
out="$(DEPLOYS_READONLY=0 "${D[@]}" readonly 2>&1)"
expect "DEPLOYS_READONLY=0 is off" "$out" "off"
"${D[@]}" readonly on >/dev/null
out="$("${D[@]}" vercel deploy web --yes 2>&1)"; rc=$?
expect "the readonly file refuses too" "$rc:$(echo "$out" | grep -c 'deploys readonly off')" "1:1"
expect "doctor says readonly" "$("${D[@]}" doctor | jq .readonly)" "true"
out="$("${D[@]}" ignore old-site --undo 2>&1)"; rc=$?
expect "this Mac's own settings stay allowed" "$rc" "0"
"${D[@]}" readonly off >/dev/null
expect "readonly off" "$("${D[@]}" readonly):$("${D[@]}" doctor | jq .readonly)" "off:false"
# [dc-task:3121039225] loosening a rule leaves a line in the team journal: what, before, after
expect "readonly off: written to the team journal" "$(jq -r 'select(.kind == "rule" and .what == "readonly") | "\(.before)>\(.after)"' "$DEPLOYS_CONFIG/team-journal.jsonl" | tail -n 1)" "on>off"

# An observer by the shared list: the gh login is in observers.
fresh; rm -f "$DEPLOYS_CONFIG/team-cache/me"
cfg="$(GH_USER=dev-watcher "${D[@]}" config --json)"
expect "a login in observers is an observer" "$(q '.readonly | "\(.value) \(.from)"')" "true observers in acme/shop:deploy-center.json"
out="$(GH_USER=dev-watcher "${D[@]}" vercel deploy web --yes 2>&1)"; rc=$?
expect "an observer by list cannot deploy" "$rc:$(echo "$out" | grep -c 'Observer mode (observers in acme/shop')" "1:1"
fresh

# --- the two-person rule ---
# The function first, for each fixture commit (the deployer is dev-one).
(
  export DEPLOYS_LIB=1
  # shellcheck source=../deploys
  . ./deploys; set +e
  n() { team_approvals acme/shop "$1" dev-one | jq -r '[.have[].user] | join(",")'; }
  expect "an approving review counts" "$(n aaaa111aaaa111aaaa111aaaa111aaaa111aaaa)" "dev-two"
  expect "the deployer's own review and a review later turned to changes do not count" "$(n bbbb222bbbb222bbbb222bbbb222bbbb222bbbb)" ""
  expect "a label counts only when its person added it" "$(n cccc333cccc333cccc333cccc333cccc333cccc)" "dev-four"
  mkdir -p "$FIX/perm"; echo triage > "$FIX/perm/dev-two"
  expect "an approval from an account without write access does not count" "$(n aaaa111aaaa111aaaa111aaaa111aaaa111aaaa)" ""
  expect "a label from an account without write access does not count" "$(n dddd444dddd444dddd444dddd444dddd444dddd)" ""
  rm -f "$FIX/perm/dev-two"
  expect "a label on an open issue naming the commit counts" "$(n dddd444dddd444dddd444dddd444dddd444dddd)" "dev-two"
  # dismissStale: PR #15 at ffff666 (head commit 2026-11-09 12:00): dev-two approved without GitHub naming the commit,
  # dev-five on the head; dev-three's label came before the head commit, dev-four's after it.
  s() { team_approvals acme/shop ffff666ffff666ffff666ffff666ffff666ffff dev-one "$1" | jq -r '[.have[].user] | join(",")'; }
  expect "dismissStale off: every approval counts" "$(s false)" "dev-five,dev-four,dev-three,dev-two"
  expect "dismissStale on: only what came after the head commit" "$(s true)" "dev-five,dev-four"
  expect "dismissStale on: a label on an issue naming the commit still counts" "$(team_approvals acme/shop dddd444dddd444dddd444dddd444dddd444dddd dev-one true | jq -r '[.have[].user] | join(",")')" "dev-two"
  # approvalComment: on PR #15 dev-five's review has a text, dev-two's is blank; dev-four commented next to the label
  # (as Dev-Four), dev-three's comment is blank. dev-one is the deployer and its comment counts for no one.
  w() { team_approvals acme/shop ffff666ffff666ffff666ffff666ffff666ffff dev-one false "$1"; }
  expect "approvalComment off: no word of it, every approval counts" "$(w false | jq -c '[[.have[].user], has("unexplained")]')" '[["dev-five","dev-four","dev-three","dev-two"],false]'
  expect "approvalComment on: only approvals with a written reason count" "$(w true | jq -c '[[.have[].user], [.unexplained[].user]]')" '[["dev-five","dev-four"],["dev-three","dev-two"]]'
  expect "approvalComment on: no helper field leaks" "$(w true | jq -c '[.have[], .unexplained[] | has("nr")] | any')" "false"
  expect "approvalComment and dismissStale together" "$(team_approvals acme/shop ffff666ffff666ffff666ffff666ffff666ffff dev-one true true | jq -c '[[.have[].user], [.unexplained[].user]]')" '[["dev-five","dev-four"],[]]'
  expect "approvalComment on: a label without any comments file does not count" "$(team_approvals acme/shop dddd444dddd444dddd444dddd444dddd444dddd dev-one false true | jq -c '[[.have[].user], [.unexplained[].user]]')" '[[],["dev-two"]]'
  # IDEEN-74 items 222, 224, 225, 227 on a pull request of their own (#16 at eeee555, in a copy of the fixtures):
  # an outside contributor, one person with two reviews, an approval later dismissed, a bot, and an approval of an
  # older head (the branch was pushed to, or force-pushed, after it).
  ( cp -R "$FIX" "$tmp/fixe"; export FIX="$tmp/fixe"; E=eeee555eeee555eeee555eeee555eeee555eeee
    jq -n --arg h "$E" '[{number:16, html_url:"https://github.com/acme/shop/pull/16", head:{sha:$h}, labels:[]}]' > "$FIX/api/repos_acme_shop_commits_${E}_pulls.json"
    jq -n --arg h "$E" '[
      {user:{login:"dev-ext"}, state:"APPROVED", author_association:"CONTRIBUTOR", commit_id:$h, submitted_at:"2026-11-09T10:00:00Z"},
      {user:{login:"dev-twice"}, state:"APPROVED", author_association:"MEMBER", commit_id:$h, submitted_at:"2026-11-09T10:01:00Z"},
      {user:{login:"dev-twice"}, state:"APPROVED", author_association:"MEMBER", commit_id:$h, submitted_at:"2026-11-09T10:05:00Z"},
      {user:{login:"dev-gone"}, state:"APPROVED", author_association:"MEMBER", commit_id:$h, submitted_at:"2026-11-09T10:02:00Z"},
      {user:{login:"dev-gone"}, state:"DISMISSED", author_association:"MEMBER", commit_id:$h, submitted_at:"2026-11-09T11:00:00Z"},
      {user:{login:"helper[bot]"}, state:"APPROVED", author_association:"MEMBER", commit_id:$h, submitted_at:"2026-11-09T10:03:00Z"},
      {user:{login:"dev-old"}, state:"APPROVED", author_association:"OWNER", commit_id:"9999999999999999999999999999999999999999", submitted_at:"2026-11-08T10:00:00Z"},
      {user:{login:"dev-own"}, state:"APPROVED", author_association:"OWNER", commit_id:$h, submitted_at:"2026-11-09T10:04:00Z"}]' > "$FIX/api/repos_acme_shop_pulls_16_reviews.json"
    u() { team_approvals acme/shop "$E" dev-one false false "$1" | jq -r '[.have[].user] | join(",")'; }
    expect "edge: one person with two approving reviews counts once; dismissed, bot and older-head approvals do not" "$(u false)" "dev-ext,dev-own,dev-twice"
    expect "edge: with membersOnly an outside contributor's review does not count" "$(u true)" "dev-own,dev-twice"
    echo '[]' > "$FIX/api/repos_acme_shop_commits_ffff000ffff000ffff000ffff000ffff000ffff_pulls.json"
    expect "edge: a commit in no pull request (pushed past it) has no review approvals" "$(team_approvals acme/shop ffff000ffff000ffff000ffff000ffff000ffff dev-one | jq -c '[.have, .prs]')" "[[],[]]"
    exit "$fails" ); fails=$?
  # IDEEN-74 185/186: requireCodeOwner. PR #30 of abab777 changes README.md (*.md @acme/writers) and a migration (no owner).
  S=abab777abab777abab777abab777abab777abab
  expect "185: requireCodeOwner: an owner through an active team membership counts, others move to notOwner" \
    "$(team_codeowner_only acme/shop $S '{"have":[{"user":"dev-two"},{"user":"dev-three"}]}' | jq -c '[[.have[].user], [.notOwner[].user]]')" '[["dev-two"],["dev-three"]]'
  expect "185: changed files that cannot be read: no approval counts" \
    "$(team_codeowner_only acme/shop eeee555 '{"have":[{"user":"dev-two"}]}' | jq -c '[(.have | length), (.notOwner | length)]')" '[0,1]'
  expect "186: a tab between pattern and owner separates them, as on GitHub" \
    "$(printf '*.js\t@org/web\n' | jq -Rsc --argjson files '["a.js"]' "$TEAM_GLOB_JQ$TEAM_CODEOWNERS_JQ")" '["@org/web"]'
  expect "186: the last matching CODEOWNERS line wins" \
    "$(printf '*.md @acme/writers\ndocs/ @dev-x\n' | jq -Rsc --argjson files '["docs/a.md","b.md"]' "$TEAM_GLOB_JQ$TEAM_CODEOWNERS_JQ")" '["@acme/writers","@dev-x"]'
  expect "186: docs/* owns the files in docs, not below it (as GitHub); docs/ owns everything below" \
    "$(printf 'docs/* @dev-flat\nlib/ @dev-deep\n' | jq -Rsc --argjson files '["docs/a/b.md","lib/x/y.sh"]' "$TEAM_GLOB_JQ$TEAM_CODEOWNERS_JQ")" '["@dev-deep"]'
  # The first CODEOWNERS file that exists is used, even an empty one (then nobody owns anything).
  mkdir -p "$FIX/files/acme/empty/.github"; : > "$FIX/files/acme/empty/.github/CODEOWNERS"; printf '* @dev-two\n' > "$FIX/files/acme/empty/CODEOWNERS"
  printf '[{"number":30}]\n' > "$FIX/api/repos_acme_empty_commits_${S}_pulls.json"
  cp "$FIX/api/repos_acme_shop_pulls_30_files_per_page_100_page_1.json" "$FIX/api/repos_acme_empty_pulls_30_files_per_page_100_page_1.json"
  expect "185: an empty .github/CODEOWNERS is the file: nobody owns, nothing counts" \
    "$(team_codeowner_only acme/empty $S '{"have":[{"user":"dev-two"}]}' | jq -c '[(.have | length), (.notOwner | length)]')" '[0,1]'
  rm -rf "$FIX/files/acme/empty" "$FIX/api/repos_acme_empty_"*
  # IDEEN-74 235: hotfixApprovals. PR #30 carries the label Hotfix.
  hf='{"version":{"value":1},"projects":{"web":{"approvals":{"value":2},"hotfixApprovals":{"value":1}}}}'
  team_policy_gate vercel web acme/shop main $S "$hf" 2>/dev/null
  expect "235: a pull request labelled hotfix needs hotfixApprovals" "$TEAM_POLICY_NEED $TEAM_POLICY_WHY" "1 hotfixApprovals"
  team_policy_gate vercel web acme/shop main aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "$hf" 2>/dev/null
  expect "235: without the label the number stays" "[$TEAM_POLICY_NEED]" "[]"
  team_policy_gate vercel web acme/shop main $S '{"version":{"value":1},"projects":{"web":{"approvals":{"value":1},"hotfixApprovals":{"value":3}}}}' 2>/dev/null
  expect "235: hotfixApprovals never raises" "[$TEAM_POLICY_NEED]" "[]"
  out="$(team_gate render api acme/shop main aaaa111aaaa111aaaa111aaaa111aaaa111aaaa 2>&1)"; rc=$?
  expect "two needed, one there: refused" "$rc:$(echo "$out" | grep -c 'needs 2 approval')" "1:1"
  # 290: GitHub not readable is not "no approvals" (there is no fixture for this commit: a 404).
  # The issues are asked by approval label, not all of them; the answer is the same. Labels not listed: every open issue.
  (
    all="$(team_approvals acme/shop dddd444dddd444dddd444dddd444dddd444dddd dev-one)"
    lf="$tmp/label-fix"; cp -R "$FIX" "$lf"; FIX="$lf"; export FIX
    echo '[{"name":"bug"},{"name":"deploy-approved-by:dev-two"},{"name":"deploy-approved-by:a,b"}]' > "$lf/api/repos_acme_shop_labels_per_page_100.json"
    mv "$lf/api/repos_acme_shop_issues_state_open_per_page_100.json" "$lf/api/repos_acme_shop_issues_state_open_per_page_100_labels_deploy-approved-by%3Adev-two.json"
    : > "$CALLS"
    expect "approval labels: asked by label, the same answer" "$(team_approvals acme/shop dddd444dddd444dddd444dddd444dddd444dddd dev-one)" "$all"
    expect "approval labels: the approval is in it" "$(jq -r '.have[0].via' <<< "$all")" "label on #20"
    expect "approval labels: one question for issues, by label" "$(grep -c 'issues?state=open' "$CALLS"):$(grep -c 'labels=deploy-approved-by%3Adev-two$' "$CALLS")" "1:1"
    echo '[{"name":"bug"}]' > "$lf/api/repos_acme_shop_labels_per_page_100.json"; : > "$CALLS"
    expect "approval labels: a repo without any asks for no issues, and nobody approved" \
      "$(team_approvals acme/shop dddd444dddd444dddd444dddd444dddd444dddd dev-one | jq -c .have):$(grep -c 'issues?state=open' "$CALLS")" "[]:0"
    exit "$fails"
  ); fails=$?
  expect "290: a GitHub error is an error, not an empty list" "$(team_approvals acme/shop eeee555 dev-one | jq -r '.error')" "gh: Not Found (HTTP 404)"
  out="$(team_gate render api acme/shop main eeee555 2>&1)"; rc=$?
  expect "290: team_gate says GitHub could not be read" "$rc:$(echo "$out" | grep -c 'could not be read to check them'):$(echo "$out" | grep -c 'Found none')" "1:1:0"
  # A freeze is checked again with the name the platform answered (a Render srv- id finds no project
  # before), also when no approval is needed (docs needs 0).
  cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.gate"
  jq -c '. + {projects:((.projects // {}) + {docs:{freeze:{from:"2026-11-09", to:"2026-11-11", reason:"Audit"}}})}' "$tmp/overrides.gate" > "$DEPLOYS_CONFIG/overrides.json"
  rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
  out="$(team_gate render docs acme/shop main 2>&1)"; rc=$?
  expect "freeze: team_gate refuses with 0 approvals needed" "$rc:$(echo "$out" | grep -c 'No deploys of docs now: the shared deploy freeze "Audit"')" "1:1"
  out="$(forced=1 force_reason="hotfix" team_gate render docs acme/shop main 2>&1)"; rc=$?
  expect "freeze: team_gate lets a forced start through and journals it" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/journal.jsonl" | jq -r '"\(.result) \(.name)"')" "0:forced docs"
  cp "$tmp/overrides.gate" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
  # blockOnChangesRequested: dev-two asked for changes on PR #13; only with the switch on does that hold a deploy back.
  expect "changes requested are listed apart" "$(team_approvals acme/shop bbbb222bbbb222bbbb222bbbb222bbbb222bbbb dev-one | jq -r '[.blocked[] | "\(.user) \(.via)"] | join(",")')" "dev-two changes requested on PR #13"
  out="$(team_gate render api acme/shop main bbbb222bbbb222bbbb222bbbb222bbbb222bbbb 2>&1)"
  hasnt "blockOnChangesRequested off: no word of it" "$out" "changes were requested"
  # Reviews or a blocker's permission that cannot be read are no answer, never "nobody asked for changes".
  expect "reviews not readable: an error, not an empty list" "$(GH_REVIEWS_DOWN=1 team_approvals acme/shop bbbb222bbbb222bbbb222bbbb222bbbb222bbbb dev-one | jq -r .error)" \
    "reviews of #13: gh: API rate limit exceeded (HTTP 403)"
  expect "a blocker's permission not readable: an error" "$(GH_PERM_DOWN=dev-two team_approvals acme/shop bbbb222bbbb222bbbb222bbbb222bbbb222bbbb dev-one | jq -r .error)" \
    "the permission of dev-two could not be read"
  # Approvals that cannot be read are an error too, never "Found none": the label search, the label's history, the
  # comments (approvalComment) and the approver's permission.
  L=dddd444dddd444dddd444dddd444dddd444dddd
  unread() { team_approvals acme/shop $L dev-one false "${1:-false}" | jq -r '.error // "read: \([.have[].user] | join(","))"'; }
  expect "labeled issues not readable: an error" "$(GH_BROKEN='issues?state=open' unread)" "approval labels: gh: Server Error (HTTP 500)"
  expect "issues switched off (HTTP 410): none, not an error" "$(GH_BROKEN='issues?state=open' GH_BROKEN_HTTP=410 unread)" "read: "
  has "a label's history not readable: an error" "$(GH_BROKEN=/events unread)" "labels of #"
  has "comments not readable: an error" "$(GH_BROKEN=/comments unread true)" "comments of #"
  expect "an approver's permission not readable: an error" "$(GH_PERM_DOWN=dev-two unread)" "the permission of dev-two could not be read"
  out="$(GH_BROKEN='issues?state=open' team_gate render api acme/shop main $L 2>&1)"; rc=$?
  expect "team_gate: unreadable labels are said, not 'Found none'" "$rc:$(echo "$out" | grep -c 'could not be read to check them'):$(echo "$out" | grep -c 'Found none')" "1:1:0"
  jq -c '. + {projects:((.projects // {}) + {api:{blockOnChangesRequested:true}})}' "$tmp/overrides.gate" > "$DEPLOYS_CONFIG/overrides.json"
  rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
  out="$(team_gate render api acme/shop main bbbb222bbbb222bbbb222bbbb222bbbb222bbbb 2>&1)"; rc=$?
  expect "blockOnChangesRequested on: refused, and says who asked" "$rc:$(echo "$out" | grep -c 'changes were requested on')" "1:1"
  expect "blockOnChangesRequested on: the refusal is journaled as such" "$(tail -n 1 "$DEPLOYS_CONFIG/journal.jsonl" | jq -r '"\(.result) \(.detail)"')" "skipped Changes requested by dev-two for bbbb222bbbb222bbbb222bbbb222bbbb222bbbb"
  out="$(forced=1 force_reason="hotfix" DEPLOYS_FORCE_REASON="hotfix" team_gate render api acme/shop main bbbb222bbbb222bbbb222bbbb222bbbb222bbbb 2>&1)"; rc=$?
  expect "blockOnChangesRequested: --force goes past it and journals who asked" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \([.changesRequested[].user] | join(","))"')" "0:forced dev-two"
  cp "$tmp/overrides.gate" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
  [ "$fails" = 0 ] || exit 1
) || fails=$((fails + 1))

# Then through `deploys deploy`, with a Vercel stand-in that logs what it was asked to build.
: > "$CALLS"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "no approval: refused" "$rc" "1"
has "it says what is missing" "$out" "needs 1 approval(s) from someone other than you (dev-one) before bbbb222 goes live."
has "it names the PR a review would count on" "$out" "approving review on PR #13"
has "it names the label" "$out" "deploy-approved-by:<their login>"
has "it names --force" "$out" '--force "reason"'
has "the verdict is the last line (the app shows the end)" "$(echo "$out" | tail -n 1)" "Error: web needs 1 approval(s)"
expect "refused: nothing was sent to Vercel" "$(grep -c 'vercel POST' "$CALLS")" "0"
expect "refused: journaled as skipped, with what it needs and the PR (for the chat)" "$(tail -n 1 "$DEPLOYS_CONFIG/journal.jsonl" | jq -r '"\(.result) \(.name) \(.detail)"')" "skipped web Waiting for approval: 0 of 1 for bbbb222bbbb222bbbb222bbbb222bbbb222bbbb (https://github.com/acme/shop/pull/13)"

fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "approved: started" "$rc:$(echo "$out" | grep -c 'Vercel: web started')" "0:1"
has "approved: it says by whom" "$out" "approved by dev-two (review on PR #12)"
expect "the approved commit is the one deployed (pinned)" "$(grep 'vercel POST' "$CALLS")" "vercel POST sha=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa ref=main target=production"
expect "an approved deploy is journaled" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.project) \(.by) \(.approvals[0].user)"')" "approved web dev-one dev-two"

# team ask: what a deploy still needs, for the team chat. Starts nothing; the ask is journaled.
fresh; : > "$CALLS"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" team ask web 2>&1)"; rc=$?
expect "team ask: not yet approved, says what counts" "$rc:$(echo "$out" | head -n 1)" "0:web at bbbb222 (acme/shop main): 0 of 1 approval(s)."
has "team ask: the PR to approve" "$out" "Approve: an approving review on PR #13"
expect "team ask: nothing was deployed" "$(grep -c 'vercel POST' "$CALLS")" "0"
expect "team ask: journaled as asked" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.project) \(.by) \(.sha[0:7])"')" "asked web dev-one bbbb222"
before="$(wc -l < "$DEPLOYS_CONFIG/team-journal.jsonl")"
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --no-journal --json 2>/dev/null)"
expect "team ask --no-journal: the same answer, nothing journaled" "$(jq -c '[.ready, .need]' <<< "$j"):$(wc -l < "$DEPLOYS_CONFIG/team-journal.jsonl")" "[true,1]:$before"
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: approved, with who and the button's link" "$(jq -c '[.ready, .need, [.have[].user], (.approveUrl | test("/pull/12$"))]' <<< "$j")" '[true,1,["dev-two"],true]'
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.ask"
jq -c '. + {projects:((.projects // {}) + {web:(((.projects // {}).web // {}) + {blockOnChangesRequested:true})})}' "$tmp/overrides.ask" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: changes requested are named and hold it back" "$(jq -c '[.ready, .blockOnChangesRequested, [.changesRequested[].user]]' <<< "$j")" '[false,true,["dev-two"]]'
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" team ask web 2>&1)"
has "team ask: says who asked for changes" "$out" "Changes requested by: dev-two (changes requested on PR #13)"
expect "team ask: the ask journals who asked for changes" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '[.changesRequested[].user] | join(",")')" "dev-two"
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: no request for changes, still ready" "$(jq -c '[.ready, .changesRequested]' <<< "$j")" '[true,[]]'
cp "$tmp/overrides.ask" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: switched off, no word of it" "$(jq -c '[has("changesRequested"), has("blockOnChangesRequested")]' <<< "$j")" '[false,false]'
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.stale"
jq -c '. + {projects:((.projects // {}) + {web:(((.projects // {}).web // {}) + {dismissStale:true})})}' "$tmp/overrides.stale" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask: dismissStale from overrides.json counts only fresh approvals" "$(jq -c '[.ready, [.have[].user]]' <<< "$j")" '[true,["dev-five","dev-four"]]'
expect "config: dismissStale and where it comes from" "$("${D[@]}" config --json | jq -r '.projects.web.dismissStale | "\(.value) \(.from)"')" "true overrides.json"
jq -c '. + {dismissStale:false}' "$DEPLOYS_CONFIG/overrides.json" > "$tmp/ov.s" && cp "$tmp/ov.s" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "config: overrides.json cannot turn dismissStale off again" "$("${D[@]}" config --json | jq -r '.projects.web.dismissStale.value')" "true"
cp "$tmp/overrides.stale" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
# membersOnly from overrides.json: on, and not off again.
jq -c '. + {projects:((.projects // {}) + {web:(((.projects // {}).web // {}) + {membersOnly:true})})}' "$tmp/overrides.stale" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "config: membersOnly and where it comes from" "$("${D[@]}" config --json | jq -r '.projects.web.membersOnly | "\(.value) \(.from)"')" "true overrides.json"
jq -c '. + {membersOnly:false}' "$DEPLOYS_CONFIG/overrides.json" > "$tmp/ov.s" && cp "$tmp/ov.s" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "config: overrides.json cannot turn membersOnly off again" "$("${D[@]}" config --json | jq -r '.projects.web.membersOnly.value')" "true"
# approvalsByDay (IDEEN-74 236, 237): more approvals on a weekday (DEPLOYS_NOW is a tuesday), only ever more.
cp "$tmp/overrides.stale" "$DEPLOYS_CONFIG/overrides.json"
jq -c '. + {projects:((.projects // {}) + {web:(((.projects // {}).web // {}) + {approvalsByDay:{tue:2, wed:3, tz:"Europe/Berlin"}})})}' "$tmp/overrides.stale" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "approvalsByDay: tuesday asks for 2, one approval is not enough" "$(jq -c '[.ready, .need, (.have | length)]' <<< "$j")" '[false,2,1]'
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "approvalsByDay: the gate holds the deploy and says why" "$rc:$(echo "$out" | grep -c 'approvalsByDay.tue (overrides.json)')" "1:1"
expect "approvalsByDay: the time zone of a user file does not count, the days do" "$("${D[@]}" config --json | jq -c '.projects.web.approvalsByDay.value')" '{"tue":2,"wed":3}'
j="$(DEPLOYS_NOW="thu 10:00 2026-11-12" GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "approvalsByDay: another day keeps the usual count" "$(jq -c '[.ready, .need]' <<< "$j")" '[true,1]'
cp "$tmp/overrides.stale" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
cp "$tmp/overrides.stale" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
# approvalComment from overrides.json: dev-two and dev-three approved without a reason.
jq -c '. + {projects:((.projects // {}) + {web:(((.projects // {}).web // {}) + {approvalComment:true})})}' "$tmp/overrides.stale" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: approvalComment names who gave no reason" "$(jq -c '[.approvalComment, [.have[].user], [.unexplained[].user]]' <<< "$j")" '[true,["dev-five","dev-four"],["dev-three","dev-two"]]'
has "team ask: says which approvals lack a reason" "$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web 2>&1)" "Without a reason (approvalComment): dev-three (label on #15), dev-two (review on PR #15)"
expect "config: approvalComment and where it comes from" "$("${D[@]}" config --json | jq -r '.projects.web.approvalComment | "\(.value) \(.from)"')" "true overrides.json"
jq -c '. + {approvalComment:false}' "$DEPLOYS_CONFIG/overrides.json" > "$tmp/ov.s" && cp "$tmp/ov.s" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "config: overrides.json cannot turn approvalComment off again" "$("${D[@]}" config --json | jq -r '.projects.web.approvalComment.value')" "true"
cp "$tmp/overrides.stale" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "team ask: a project needing none says so" "$("${D[@]}" team ask docs 2>&1 | head -n 1)" "docs needs no approval."
# phone: what the iPhone app may do, as it reads "iphone" (a project's keys replace the top's one by one).
j="$("${D[@]}" team ask docs --json 2>/dev/null)"
expect "team ask --json: phone, the project turns it off, the top's hours stay" "$(jq -c '[.phone.allowDeploy, .phone.hours.from, (.phone.from | test("acme/shop"))]' <<< "$j")" '[false,"08:00",true]'
has "team ask: says the phone may not deploy it" "$("${D[@]}" team ask docs 2>&1)" "From the iPhone app: no production deploys"
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask --json: phone, the top's hours" "$(jq -c '[.phone.allowDeploy, .phone.hours.to]' <<< "$j")" '[true,"18:00"]'
has "team ask: names the phone's hours" "$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web 2>&1)" "From the iPhone app: production deploys only in its hours"
expect "team ask: the journal has no phone field" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq 'has("phone")')" "false"
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.phone"
jq -c '. + {iphone:{allowDeploy:false}, projects:((.projects // {}) + {docs:(((.projects // {}).docs // {}) + {iphone:{allowDeploy:true, hours:[]}})})}' "$tmp/overrides.phone" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
expect "team ask: this Mac can turn the phone off" "$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null | jq -c '[.phone.allowDeploy, .phone.hours.to, (.phone.from | test("overrides.json"))]')" '[false,"18:00",true]'
expect "team ask: but not on again, nor the hours away" "$("${D[@]}" team ask docs --json 2>/dev/null | jq -c '[.phone.allowDeploy, .phone.hours.to]')" '[false,"18:00"]'
# The other "iphone" keys (ideas 74 B125-B127, B135): this Mac tightens rollback and biometrics, never the rest.
jq -c '. + {iphone:{allowRollback:false, biometricsOnly:true, maxBulk:50, breakGlassPerDay:9}, projects:((.projects // {}) + {docs:(((.projects // {}).docs // {}) + {iphone:{allowRollback:true, biometricsOnly:false}})})}' "$tmp/overrides.phone" > "$DEPLOYS_CONFIG/overrides.json"
rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
j="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" team ask web --json 2>/dev/null)"
expect "team ask: this Mac turns phone rollbacks off and asks for biometrics, but sets no bulk or break glass" "$(jq -c '[.phone.allowRollback, .phone.biometricsOnly, .phone.maxBulk, .phone.breakGlassPerDay]' <<< "$j")" '[false,true,null,null]'
expect "team ask: nor turns them back on for a project" "$("${D[@]}" team ask docs --json 2>/dev/null | jq -c '[.phone.allowRollback, .phone.biometricsOnly]')" '[false,true]'
has "team ask: names the phone's rollbacks" "$("${D[@]}" team ask docs 2>&1)" "From the iPhone app: no rollbacks"
has "team ask: names biometrics" "$("${D[@]}" team ask docs 2>&1)" "On the iPhone app: Face ID or Touch ID only"
cp "$tmp/overrides.phone" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache/eff."*
printf '%s' '{"iphone": {"maxBulk": 3, "breakGlassPerDay": 1, "allowRollback": false, "biometricsOnly": true}}' > "$tmp/phone-ok.json"
expect "team validate: the iphone keys" "$("${D[@]}" team validate "$tmp/phone-ok.json" >/dev/null 2>&1; echo $?)" "0"
printf '%s' '{"iphone": {"maxBulk": 0, "breakGlassPerDay": "1", "allowRollback": 0, "faceId": true}}' > "$tmp/phone-bad.json"
out="$("${D[@]}" team validate "$tmp/phone-bad.json" 2>&1)"
expect "team validate: wrong iphone keys are named" "$(printf '%s\n' "$out" | grep -cE 'iphone\.(maxBulk|breakGlassPerDay|allowRollback|faceId)')" "4"
out="$("${D[@]}" team ask nope 2>&1)"; rc=$?
expect "team ask: an unknown project is refused" "$rc:$(echo "$out" | grep -c 'not in the team config')" "1:1"

# A shared freeze: every Mac that reads the file refuses, even an approved commit; this Mac can add one, not lift one.
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.keep"
jq -c '. + {freeze:[{from:"2026-11-09", to:"2026-11-11", reason:"Release week"}]}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
cfg="$("${D[@]}" config --json)"
expect "freeze: from overrides.json, with its source" "$(q '.projects.web.freeze.value | map("\(.reason) \(.source)") | join("|")')" "Release week overrides.json"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "freeze: an approved deploy is refused inside it" "$rc:$(echo "$out" | grep -c 'No deploys of web now: the shared deploy freeze "Release week" (until 2026-11-11')" "1:1"
expect "freeze: nothing was sent to Vercel" "$(grep -c 'vercel POST' "$CALLS")" "0"
jq -c '. + {freeze:[{from:"2026-11-11", to:"2026-11-12", reason:"Later"}]}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "freeze: outside it the deploy starts" "$rc:$(grep -c 'vercel POST' "$CALLS")" "0:1"
jq -c '. + {projects:(.projects + {web:(.projects.web + {freeze:{from:"2026-11-10 09:00", to:"2026-11-10 11:00"}})})}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "freeze: one project, by the hour (10:00 inside 09:00-11:00)" "$rc:$(echo "$out" | grep -c 'shared deploy freeze (until 2026-11-10 11:00')" "1:1"
jq -c '. + {projects:(.projects + {web:(.projects.web + {freeze:{from:"2026-11-10 08:00", to:"2026-11-10 10:00"}})})}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "freeze: its last minute is included (10:00 with to 10:00)" "$rc:$(grep -c 'vercel POST' "$CALLS")" "1:0"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes --force "release fix" 2>&1)"; rc=$?
expect "freeze: --force with a reason goes through" "$rc:$(grep -c 'vercel POST' "$CALLS")" "0:1"
cp "$tmp/overrides.keep" "$DEPLOYS_CONFIG/overrides.json"
# Approvals that expire: approvalsValidHours. The review of aaaa111 was given 2026-11-01 10:00, the clock says 2026-11-10 10:00.
expect "an approved deploy journals when each approval was given" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '.approvals[0].at')" "2026-11-01T10:00:00Z"
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/overrides.keep"
jq -c '. + {approvalsValidHours:24}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "expiry: an approval older than approvalsValidHours does not count" "$rc:$(grep -c 'vercel POST' "$CALLS")" "1:0"
has "expiry: it says which expired and how old" "$out" "Expired (approvals count for 24 h): dev-two (review on PR #12, 216 h ago). Ask again."
expect "expiry: an approval without a time does not count as just given" \
  "$( (DEPLOYS_LIB=1 . ./deploys; team_now() { echo 1000000; }; team_expire '{"projects":{"web":{"approvalsValidHours":{"value":"24","from":"t"}}}}' web '{"have":[{"by":"a"}]}' ) | jq -c '[(.have | length), (.expired | length)]')" "[0,1]"
jq -c '. + {approvalsValidHours:300}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "expiry: within the hours it counts" "$rc:$(grep -c 'vercel POST' "$CALLS")" "0:1"
expect "expiry: the journal says for how long approvals count" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -c '[.validHours, (.expired | length)]')" "[300,0]"
jq -c '. + {approvalsValidHours:24}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh; : > "$CALLS"
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes --force "release needs it" 2>&1)"; rc=$?
expect "expiry: --force journals the expired approvals" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -c '[.kind, .expired[0].user, .expired[0].ageHours]')" '0:["forced","dev-two",216]'
jq -c '. + {approvalsValidHours:0}' "$tmp/overrides.keep" > "$DEPLOYS_CONFIG/overrides.json"
fresh
out="$(GH_HEAD=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "expiry: 0 hours is refused as a broken file" "$rc:$(echo "$out" | grep -c 'it must be a whole number of hours')" "1:1"
cp "$tmp/overrides.keep" "$DEPLOYS_CONFIG/overrides.json"
# The merge itself: a shared limit can be shortened on this Mac, not lengthened.
merge_hours() {  # merge_hours <shared hours> <local hours>
  ( export CONFIG_DIR="$tmp/merge"; . lib/team.sh 2>/dev/null; . lib/x-identity.sh
    jq -n --argjson files "[{\"repo\":\"acme/shop\",\"path\":\"deploy-center.json\",\"config\":{\"approvalsValidHours\":$1,\"projects\":{\"web\":{}}}}]" \
      --argjson repos '{}' --argjson ign '[]' --argjson win null --argjson ov "{\"approvalsValidHours\":$2}" --argjson extra '{}' \
      --arg ro "" --arg me "dev-one" --argjson teams null --arg dir "$tmp" "$IDENTITY_ROLE_JQ$TEAM_MERGE" | jq -r '.projects.web.approvalsValidHours | "\(.value) \(.from)"' )
}
expect "expiry: this Mac can shorten the shared hours" "$(merge_hours 48 12)" "12 overrides.json"
expect "expiry: this Mac cannot lengthen them" "$(merge_hours 48 500)" "48 acme/shop:deploy-center.json"
# approvalsFromGroups (IDEEN-74 item 189): approvals from different groups of approverGroups, read from the team's file.
# ffff666 is approved by dev-two, dev-three, dev-four and dev-five (PR #15).
( cp -R "$FIX" "$tmp/fixg"; export FIX="$tmp/fixg"; f="$FIX/files/acme/shop/deploy-center.json"; cp "$f" "$tmp/shop.keep"
  setg() { jq -c ". + {approverGroups:$1} | .projects.web += {approvalsFromGroups:$2}" "$tmp/shop.keep" > "$f"; rm -rf "$DEPLOYS_CONFIG/team-cache" "$DEPLOYS_CONFIG/locks"; }
  setg '{"dev":["Dev-Two","dev-three"],"ops":["dev-five"]}' 2
  j="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web --json 2>/dev/null)"
  expect "groups: two groups approved it, ready (logins in any case)" "$(jq -c '[.ready, .need, .groups]' <<< "$j")" '[true,2,{"need":2,"have":["dev","ops"],"missing":[]}]'
  setg '{"dev":["dev-two","dev-three"],"ops":["ops-one"]}' 2
  j="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web --json 2>/dev/null)"
  expect "groups: four approvals from one group are not ready" "$(jq -c '[.ready, (.have | length), .groups.missing]' <<< "$j")" '[false,4,["ops"]]'
  : > "$CALLS"; out="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" deploy web --yes 2>&1)"; rc=$?
  expect "groups: the deploy is refused, nothing started" "$rc:$(grep -c 'vercel POST' "$CALLS")" "1:0"
  has "groups: it names the groups found and still open" "$out" "Groups (approvalsFromGroups): approvals from 2 different groups of approverGroups count; found 1 (dev). Still open: ops."
  has "groups: the verdict says groups" "$out" "Error: web needs approvals from 2 different groups (approvalsFromGroups)"
  : > "$CALLS"; out="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" deploy web --yes --force "ops is away" 2>&1)"; rc=$?
  expect "groups: --force goes past it and journals the groups" "$rc:$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -c '[.kind, .groups]')" '0:["forced",["dev"]]'
  setg '{"dev":["dev-two"]}' 2
  out="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" deploy web --yes 2>&1)"; rc=$?
  expect "groups: more groups asked for than named shuts it" "$rc:$(echo "$out" | grep -c 'names 1 group(s): it can never be met')" "1:1"
  setg '{"dev":["dev-two"],"ops":["Dev-Two"]}' 2
  out="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" deploy web --yes 2>&1)"; rc=$?
  expect "groups: one person in two groups shuts it (they would cover both alone)" "$rc:$(echo "$out" | grep -c 'one person in more than one group: dev-two (dev, ops)')" "1:1"
  # overrides.json can raise approvalsFromGroups, never lower it or bring its own groups.
  setg '{"dev":["dev-two"],"ops":["dev-five"]}' 1
  cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/ov.g" 2>/dev/null || echo '{}' > "$tmp/ov.g"
  jq -c '. + {approvalsFromGroups:2, approverGroups:{"x":["dev-three"],"y":["dev-four"]}}' "$tmp/ov.g" > "$DEPLOYS_CONFIG/overrides.json"
  expect "groups: overrides.json raises it, its own groups are ignored" "$("${D[@]}" config --json | jq -c '.projects.web | [.approvalsFromGroups.value, .approvalsFromGroups.from, (.approverGroups.value | keys)]')" '[2,"overrides.json",["dev","ops"]]'
  jq -c '. + {approvalsFromGroups:0}' "$tmp/ov.g" > "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"
  expect "groups: overrides.json cannot lower it" "$("${D[@]}" config --json | jq -r '.projects.web.approvalsFromGroups.value')" "1"
  cp "$tmp/ov.g" "$DEPLOYS_CONFIG/overrides.json"
  # GitHub teams in approverGroups and observers: members read from GitHub, not readable stays closed.
  members() { local t="$1"; shift; jq -nc '$ARGS.positional | map({login:.})' --args "$@" > "$FIX/api/orgs_acme_teams_${t}_members_per_page_100.json"; }
  ask() { rm -rf "$DEPLOYS_CONFIG/team-cache"; GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" team ask web --json 2>/dev/null | jq -c '[.ready, .groups.have]'; }
  setg '{"dev":["@acme/dev"],"ops":["@Acme/Ops"]}' 2
  members dev Dev-Two dev-three; members ops dev-five
  expect "group teams: their members' approvals count for the group" "$(ask)" '[true,["dev","ops"]]'
  members ops dev-two; members dev dev-two
  expect "group teams: one person in both teams covers one group only" "$(ask)" '[false,["dev"]]'
  rm "$FIX/api/orgs_acme_teams_ops_members_per_page_100.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"
  : > "$CALLS"; out="$(GH_HEAD=ffff666ffff666ffff666ffff666ffff666ffff "${D[@]}" deploy web --yes 2>&1)"; rc=$?
  expect "group teams: an unreadable team shuts the deploy" "$rc:$(grep -c 'vercel POST' "$CALLS")" "1:0"
  has "group teams: it names the team" "$out" 'The members of @acme/ops ("approverGroups") could not be read'
  # A GitHub team says nothing about GitLab usernames: for a GitLab repo it counts nobody.
  members ops dev-two
  got="$(export DEPLOYS_LIB=1; . ./deploys >/dev/null 2>&1; set +e
    team_groups '{"projects":{"web":{"approvalsFromGroups":{"value":1},"approverGroups":{"value":{"ops":["@acme/ops"]}}}}}' web '{"have":[{"user":"dev-two"}]}' gitlab.com/acme/shop | jq -c .groupsHave)"
  expect "group teams: not counted for a GitLab repo" "$got" '[]'
  cp "$tmp/shop.keep" "$f"
  echo '{"observers":["@acme/interns"]}' > "$DEPLOYS_CONFIG/overrides.json"
  ro() { rm -rf "$DEPLOYS_CONFIG/team-cache"; "${D[@]}" config --json | jq -r '.readonly | "\(.value) \(.from)"'; }
  members interns Dev-One
  expect "observer team: a member is an observer" "$(ro)" "true observers in overrides.json"
  members interns someone-else
  expect "observer team: not a member, not an observer" "$(ro)" "false default"
  rm "$FIX/api/orgs_acme_teams_interns_members_per_page_100.json"
  has "observer team: not readable counts as observer" "$(ro)" "true observers listed, and the members of @acme/interns cannot be read"
  cp "$tmp/ov.g" "$DEPLOYS_CONFIG/overrides.json"; rm -rf "$DEPLOYS_CONFIG/team-cache"
  printf '%s\n' '{"version":1,"approverGroups":{"ops":["@acme", 3, "dev-one"],"dev":["Dev-One"]},"projects":{"a":{"approvalsFromGroups":11}}}' > "$tmp/grp-bad.json"
  out="$("${D[@]}" team validate "$tmp/grp-bad.json" 2>&1)"; rc=$?
  expect "validate: approverGroups takes logins, approvalsFromGroups 0 to 10" "$rc:$(echo "$out" | grep -c 'is not a GitHub login\|approvalsFromGroups: must be a whole number\|dev-one is in dev and ops; a person belongs to one group')" "1:4"
  exit "$fails"
); fails=$?

fresh
out="$(GH_HEAD=cccc333cccc333cccc333cccc333cccc333cccc "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "approved by a label its person added: started" "$rc" "0"
fresh
out="$(GH_HEAD=dddd444dddd444dddd444dddd444dddd444dddd "${D[@]}" deploy web --yes 2>&1)"; rc=$?
expect "approved on an issue: started" "$rc" "0"

fresh; : > "$CALLS"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes --force 2>&1)"; rc=$?
expect "--force without a reason is refused" "$rc:$(echo "$out" | grep -c 'needs a reason')" "2:1"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes --force "  " 2>&1)"; rc=$?
expect "--force with a blank reason is refused" "$rc" "2"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes --force "hotfix for the outage" 2>&1)"; rc=$?
expect "--force with a reason: started" "$rc:$(grep -c 'vercel POST sha=bbbb222' "$CALLS")" "0:1"
expect "--force is journaled with its reason" "$(tail -n 1 "$DEPLOYS_CONFIG/team-journal.jsonl" | jq -r '"\(.kind) \(.reason) \(.need) \(.approvals | length)"')" "forced hotfix for the outage 1 0"
has "team journal lists it" "$("${D[@]}" team journal --json | jq -r '.[-1].reason')" "hotfix"

fresh; : > "$CALLS"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes --preview 2>&1)"; rc=$?
expect "a preview needs no approval" "$rc:$(grep -c 'target=preview' "$CALLS")" "0:1"
fresh; : > "$CALLS"
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy docs --yes 2>&1)"; rc=$?
expect "a project with approvals 0 deploys as before (no pin)" "$rc:$(grep -c 'vercel POST sha=none' "$CALLS")" "0:1"
fresh
out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" vercel deploy-json web 2>&1)"; rc=$?
expect "the app's path (vercel deploy-json) is checked too" "$rc:$(echo "$out" | grep -c 'needs 1 approval')" "1:1"

# The other hosts have no team_gate of their own: the same rule holds for a deploy hook (team_gate_start).
printf '#!/bin/bash\ncat >/dev/null\necho "curl hook" >> "$CALLS"\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
echo '[{"name":"site","method":"POST","headers":{},"repo":"acme/shop","ref":"main"}]' > "$DEPLOYS_CONFIG/hooks.json"
"${D[@]}" providers enable hook >/dev/null
for how in "deploy hook:site" "hook deploy site" "hook deploy-json site"; do
  read -ra words <<< "$how"; [[ "$how" == *json* ]] || words+=(--yes)
  fresh; : > "$CALLS"
  out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb DEPLOYS_HOOK_STORE=file "${D[@]}" "${words[@]}" 2>&1)"; rc=$?
  expect "approvals hold for another host: $how" "$([ "$rc" != 0 ] && echo refused):$(echo "$out" | grep -c 'needs 1 approval'):$(grep -c 'curl hook' "$CALLS")" "refused:1:0"
done
"${D[@]}" providers disable hook >/dev/null; rm -f "$tmp/bin/curl" "$DEPLOYS_CONFIG/hooks.json" "$DEPLOYS_CONFIG/names.json"

# A copy of the script without lib/team.sh: observer mode still holds.
# providers/ comes along (without it deploys stops at once); lib/ does not.
mkdir -p "$tmp/alone"; cp deploys "$tmp/alone/deploys"; cp -R providers "$tmp/alone/providers"
out="$(DEPLOYS_READONLY=1 bash "$tmp/alone/deploys" vercel deploy web --yes 2>&1)"; rc=$?
expect "without lib/team.sh observer mode still refuses" "$rc:$(echo "$out" | grep -c 'Observer mode')" "1:1"
# 524: this Mac uses a team file (team-repos, overrides.json or a cached shared file), and lib/ is
# gone: a deploy stops instead of skipping the two-person rule; reading still works.
# No real keychain or network: security finds nothing, curl answers nothing, no Render key.
mkdir -p "$tmp/b524"; printf '#!/bin/bash\ncat >/dev/null; exit 44\n' > "$tmp/b524/security"; printf '#!/bin/bash\nexit 7\n' > "$tmp/b524/curl"
chmod +x "$tmp/b524"/*; OLDPATH="$PATH"; export PATH="$tmp/b524:$PATH"; unset RENDER_API_KEY
out="$(bash "$tmp/alone/deploys" vercel deploy web --yes 2>&1)"; rc=$?
expect "524: without lib/team.sh and a team file, a deploy is refused" "$rc:$(echo "$out" | grep -c 'lib/team.sh is missing')" "1:1"
out="$(DEPLOYS_TEAM_LIB=/nonexistent bash ./deploys deploy-changed --yes 2>&1)"; rc=$?
expect "524: deploy-changed --yes too" "$rc:$(echo "$out" | grep -c 'is missing, so its approvals')" "1:1"
out="$(DEPLOYS_TEAM_LIB=/nonexistent bash ./deploys doctor 2>&1)"; rc=$?
expect "524: doctor still runs" "$rc" "0"
export PATH="$OLDPATH"

# The fixtures follow the schema (when python3 with jsonschema is there; CI on macOS may lack it).
if python3 -c 'import jsonschema' 2>/dev/null; then
  out="$(python3 -I - docs/deploy-center.schema.json "$FIX"/files/*/*/*.json "$FIX"/files/*/*/.*.json <<'PY' 2>&1
import json, sys, jsonschema
schema = json.load(open(sys.argv[1])); jsonschema.Draft202012Validator.check_schema(schema)
for f in sys.argv[2:]: jsonschema.validate(json.load(open(f)), schema)
print("valid")
PY
)"
  expect "the schema is valid and the fixtures follow it" "$out" "valid"
else echo "skip schema check (no python3 jsonschema)"; fi

# ===== CLI track (improve/cli): additions, kept together =====
# CLI-004: an approvals value that is no whole number keeps the rule shut, also with --force.
for bad in '"two"' '"2x"' '1.5'; do
  fresh; : > "$CALLS"
  echo "{\"projects\":{\"web\":{\"approvals\":$bad}}}" > "$DEPLOYS_CONFIG/overrides.json"
  out="$(GH_HEAD=bbbb222bbbb222bbbb222bbbb222bbbb222bbbb "${D[@]}" deploy web --yes --force "why" 2>&1)"; rc=$?
  expect "approvals $bad: refused, nothing sent" "$rc:$(echo "$out" | grep -c 'must be a whole number'):$(grep -c 'vercel POST' "$CALLS")" "1:1:0"
done
echo '{"projects":{"web":{"health":"/up","approvals":0},"playground":{"ignored":false}}}' > "$DEPLOYS_CONFIG/overrides.json"
fresh
# CLI-040: an approving review of an older head does not approve what was pushed after it.
mkdir -p "$tmp/fix40"; cp -R "$FIX/." "$tmp/fix40/"
echo '[{"number":12,"html_url":"https://github.com/acme/shop/pull/12","labels":[],"head":{"sha":"newhead"}}]' \
  > "$tmp/fix40/api/repos_acme_shop_commits_aaaa111aaaa111aaaa111aaaa111aaaa111aaaa_pulls.json"
jq '(.[] | select(.state == "APPROVED")) += {commit_id:"oldhead"}' "$FIX/api/repos_acme_shop_pulls_12_reviews.json" > "$tmp/fix40/api/repos_acme_shop_pulls_12_reviews.json"
(
  export DEPLOYS_LIB=1 FIX="$tmp/fix40"
  # shellcheck source=../deploys
  . ./deploys; set +e
  expect "CLI-040: a review of an older head does not count" "$(team_approvals acme/shop aaaa111aaaa111aaaa111aaaa111aaaa111aaaa dev-one | jq -c '[.have[].user]')" "[]"
  jq '(.[] | select(.state == "APPROVED")) += {commit_id:"newhead"}' "$FIX/api/repos_acme_shop_pulls_12_reviews.json" > "$tmp/r.json" && mv "$tmp/r.json" "$FIX/api/repos_acme_shop_pulls_12_reviews.json"
  expect "CLI-040: a review of the final head counts" "$(team_approvals acme/shop aaaa111aaaa111aaaa111aaaa111aaaa111aaaa dev-one | jq -c '[.have[].user]')" '["dev-two"]'
  [ "$fails" = 0 ] || exit 1
) || fails=$((fails + 1))
# LOG-078: where observer mode comes from, as a field (the from text is for people).
expect "LOG-078: readonly.source env" "$(DEPLOYS_READONLY=1 "${D[@]}" config --json | jq -r .readonly.source)" "env"
fresh
expect "LOG-078: readonly.source team" "$(GH_USER=dev-watcher "${D[@]}" config --json | jq -r .readonly.source)" "team"
# CLI-090: one team merge per command; the subshells read it, a write or another environment does not.
fresh
(
  export DEPLOYS_LIB=1
  # shellcheck source=../deploys
  . ./deploys; set +e
  n90="$tmp/n90"; : > "$n90"
  eval "orig_sources() $(declare -f team_sources | tail -n +2)"
  team_sources() { echo x >> "$n90"; orig_sources "$@"; }
  team_eff_forget; a="$(team_ignored)"; b="$(team_group nope)"; c="$(repos_json)"
  expect "CLI-090: three readers in subshells, one merge" "$(wc -l < "$n90" | tr -d ' ')" "1"
  d="$(DEPLOYS_NO_GITHUB=1 team_ignored)"
  expect "CLI-090: another environment merges again" "$(wc -l < "$n90" | tr -d ' ')" "2"
  team_eff_forget; e="$(team_ignored)"
  expect "CLI-090: after a write it merges again" "$(wc -l < "$n90" | tr -d ' ')" "3"
  expect "CLI-090: the same answer from the memo" "$a" "$e"
  : "$b$c$d"
  [ "$fails" = 0 ] || exit 1
) || fails=$((fails + 1))
# CLI-090 follow-up: a file left by an earlier run with the same pid is never read.
fresh
(
  export DEPLOYS_LIB=1
  # shellcheck source=../deploys
  . ./deploys; set +e
  mkdir -p "$TEAM_CACHE"; printf '%s\n%s\n' "$(team_eff_key)" '{"planted":true}' > "$TEAM_CACHE/eff.$$"
  expect "CLI-090: an old eff.<pid> file is not taken" "$(team_effective 2>/dev/null | jq -r '.planted // false')" "false"
  [ "$fails" = 0 ] || exit 1
) || fails=$((fails + 1))
# FEA-053: an observer entry with "until" stops counting after that day.
fresh; cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/ov.keep" 2>/dev/null || echo '{}' > "$tmp/ov.keep"
echo '{"observers":[{"login":"gone-obs","until":"2001-01-01"},{"login":"still-obs","until":"2999-01-01"},{"login":"iso-obs","until":"2001-01-01T10:00:00Z"},{"login":"odd-obs","until":"soon"},"plain-obs"]}' > "$DEPLOYS_CONFIG/overrides.json"
expect "FEA-053: expired observers are left out, the rest count" \
  "$("${D[@]}" config --json 2>/dev/null | jq -c '.observers.value | map(select(endswith("-obs"))) | sort')" '["odd-obs","plain-obs","still-obs"]'
cp "$tmp/ov.keep" "$DEPLOYS_CONFIG/overrides.json"
# FEA-052: team add takes a GitHub address as copied, and refuses other hosts.
fresh; cp "$DEPLOYS_CONFIG/team-repos" "$tmp/team-repos.keep"
"${D[@]}" team add https://github.com/acme/web.git >/dev/null 2>&1
"${D[@]}" team add git@github.com:acme/tools.git >/dev/null 2>&1
expect "FEA-052: team add https://github.com/o/r.git and git@github.com:o/r.git are o/r" "$(grep -c '^acme/web$' "$DEPLOYS_CONFIG/team-repos"):$(grep -c '^acme/tools$' "$DEPLOYS_CONFIG/team-repos"):$(grep -c 'github' "$DEPLOYS_CONFIG/team-repos")" "1:1:0"
out="$("${D[@]}" team add https://gitlab.com/acme/web 2>&1)"; rc=$?
expect "FEA-052: team add refuses another host" "$rc:$(echo "$out" | grep -c 'GitHub repos only')" "1:1"
"${D[@]}" team remove https://github.com/acme/web >/dev/null 2>&1
expect "FEA-052: team remove takes the same address" "$(grep -c '^acme/web$' "$DEPLOYS_CONFIG/team-repos")" "0"
expect "team remove: written to the team journal" "$(jq -r 'select(.kind == "rule" and .what == "team remove") | .before' "$DEPLOYS_CONFIG/team-journal.jsonl" | tail -n 1)" "acme/web listed"
cp "$tmp/team-repos.keep" "$DEPLOYS_CONFIG/team-repos"
# ===== end CLI track =====

# --- validate and doctor ---
for f in tests/fixtures/team/files/*/*/deploy-center.json; do
  [ -f "$f" ] || continue
  if jq -e . "$f" >/dev/null 2>&1; then expect "validate: the fixture $f has no problems" "$("${D[@]}" team validate "$f" 2>&1 | grep -c ': ok$')" "1"; fi
done
printf '{"version":2,"aprovals":1,"projects":{"web":{"approvals":"two","window":{"from":"9"}}},"observers":[5]}' > "$tmp/bad.json"
out="$("${D[@]}" team validate "$tmp/bad.json" 2>&1)"; rc=$?
expect "validate: exit 1, one line per problem" "$rc:$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "1:5"
has "validate: names the unknown key" "$out" "aprovals: unknown key"
has "validate: names the wrong type" "$out" "projects.web.approvals: must be a whole number"
printf '{"membersOnly":"yes","projects":{"web":{"membersOnly":1}}}' > "$tmp/bad-mo.json"
expect "validate: membersOnly must be true or false" "$("${D[@]}" team validate "$tmp/bad-mo.json" 2>&1 | grep -c 'membersOnly: true or false')" "2"
printf '{"approvalsByDay":{"fri":11,"friday":1,"tz":""},"iphone":{"approvals":"two"},"projects":{"web":{"approvalsByDay":[2]}}}' > "$tmp/bad-day.json"
out="$("${D[@]}" team validate "$tmp/bad-day.json" 2>&1)"
expect "validate: approvalsByDay and iphone.approvals are checked" "$(grep -c 'approvalsByDay.fri: must be a whole number from 0 to 10' <<< "$out"):$(grep -c 'approvalsByDay.friday' <<< "$out"):$(grep -c 'approvalsByDay.tz: must be a text' <<< "$out"):$(grep -c 'iphone.approvals: must be a whole number' <<< "$out"):$(grep -c 'web.approvalsByDay: must be an object' <<< "$out")" "1:1:1:1:1"
printf '{"approvalComment":"yes","projects":{"web":{"approvalComment":1}}}' > "$tmp/bad-why.json"
expect "validate: approvalComment must be true or false" "$("${D[@]}" team validate "$tmp/bad-why.json" 2>&1 | grep -c 'approvalComment: true or false')" "2"
# Links and severities (IDEEN-74 1069, 1077, 1102): the same fixture the iPhone reads (ios/Tests/fixtures/team-links.json).
expect "validate: the iPhone's links fixture is fine" "$("${D[@]}" team validate ios/Tests/fixtures/team-links.json 2>&1)" "ios/Tests/fixtures/team-links.json: ok"
printf '{"runbookUrl":"http://wiki.example.com","severities":{"p1":"x","sev2":""},"projects":{"web":{"contactUrl":"https://u:p@crm.example.com"}}}' > "$tmp/links.json"
out="$("${D[@]}" team validate "$tmp/links.json" 2>&1)"
has "validate: a link must be https" "$out" "runbookUrl: must be an https:// address"
has "validate: no user or password in a link" "$out" "projects.web.contactUrl: must be an https:// address"
has "validate: severities are sev1 to sev4" "$out" "severities.p1: unknown key"
has "validate: a severity needs words" "$out" "severities.sev2: a text of 1 to 200 characters"
# deploys open <project> runbook (IDEEN-74 1104): the team file's link, this Mac's overrides.json counting as one more layer.
cp "$DEPLOYS_CONFIG/overrides.json" "$tmp/ov.keep" 2>/dev/null || true
echo '{"projects":{"web":{"runbookUrl":"https://wiki.example.com/runbooks/web","contactUrl":"http://crm.example.com/x"}}}' > "$DEPLOYS_CONFIG/overrides.json"
expect "open runbook --print: the project's runbook" "$("${D[@]}" open web runbook --print 2>&1)" "https://wiki.example.com/runbooks/web"
has "open contact: only https is opened" "$("${D[@]}" open web contact --print 2>&1)" "is not https://"
has "open monitoring: none set says so" "$("${D[@]}" open web monitoring --print 2>&1)" "No monitoringUrl for web"
if [ -f "$tmp/ov.keep" ]; then cp "$tmp/ov.keep" "$DEPLOYS_CONFIG/overrides.json"; else rm -f "$DEPLOYS_CONFIG/overrides.json"; fi
printf '{"hotfixApprovals":11,"requireCodeOwner":"yes","projects":{"web":{"production":1}}}' > "$tmp/bad-rules.json"
expect "validate: hotfixApprovals, requireCodeOwner and production are checked" "$("${D[@]}" team validate "$tmp/bad-rules.json" 2>&1 | grep -c 'hotfixApprovals: must be a whole number\|requireCodeOwner: true or false\|projects.web.production: true or false')" "3"
printf '{"a":' > "$tmp/broken.json"
has "validate: broken JSON is said" "$("${D[@]}" team validate "$tmp/broken.json" 2>&1)" "is not valid JSON"
# The keys the check knows are the schema's (lib/teampolicy.sh adds its keys to both lists).
pk="$(sed -n "s/^TEAM_POLICY_KEYS='\\(.*\\)'$/\\1/p" lib/teampolicy.sh)"
expect "validate: the top keys are the schema's" "$(jq -c '.properties | keys' docs/deploy-center.schema.json)" \
  "$(grep -o 'unknown(\["\$schema"[^]]*]' lib/team.sh | sed 's/^unknown(//' | jq -c --argjson p "$pk" '. + $p | sort')"
expect "validate: the project keys are the schema's" "$(jq -c '."$defs".project.properties | keys' docs/deploy-center.schema.json)" \
  "$(grep -o 'unknown(\["platform"[^]]*]' lib/team.sh | sed 's/^unknown(//' | jq -c --argjson p "$pk" '. + $p | sort')"
out="$("${D[@]}" team doctor 2>&1)"
has "doctor: says who you are" "$out" "signed in as dev-one"
# 1167, 1179, 1180: the default branch the file is read from, its protection, CODEOWNERS (tests/fixtures/team/files/acme/shop/.github).
has "doctor: the default branch and its protection" "$out" "acme/shop: read from the default branch main (protected), CODEOWNERS: @acme/admins"
has "doctor: a repo without CODEOWNERS for its file is named" "$out" "no CODEOWNERS entry covers .deploy-center.json"
dj="$("${D[@]}" team doctor --json 2>/dev/null)"
expect "doctor --json: one object per repo" "$(jq -c '[.repos[] | select(.repo == "acme/shop") | .protected, .codeowners[0], .approvals, .observers]' <<< "$dj")" '[true,"@acme/admins",2,1]'
expect "doctor --json: the login" "$(jq -r .login <<< "$dj")" "dev-one"
expect "doctor --json: problems are listed" "$(jq '[.repos[] | select(.repo == "acme/tools") | .problems | length] | .[0] > 0' <<< "$dj")" "true"
# deploys policy explain (lib/x-policy.sh): the reasons the iPhone app would give, with the same codes.
expect "policy explain: no approval needed, inside the window" "$("${D[@]}" policy explain docs --offline --json | jq -c '[.allowed, .reasons]')" '[true,[]]'
expect "policy explain: --phone reads allowDeploy false" "$("${D[@]}" policy explain docs --phone --offline --json | jq -c '[.reasons[].code]')" '["phone.off"]'
expect "policy explain: this Mac in observer mode is refused" "$(DEPLOYS_READONLY=1 "${D[@]}" policy explain docs --offline --json | jq -c '[.allowed, [.reasons[].code]]')" '[false,["role.observer"]]'
expect "policy explain: observer mode names how to turn it off" "$(DEPLOYS_READONLY=1 "${D[@]}" policy explain docs --offline | grep -c 'deploys readonly off')" 1
expect "policy explain: --phone says a linked iPhone refuses in this Mac's observer mode" "$(DEPLOYS_READONLY=1 "${D[@]}" policy explain docs --phone --offline --json | jq -c '[.reasons[].code]')" '["mac.observer","phone.off"]'
expect "policy explain: approvals not checked offline" "$("${D[@]}" policy explain api --offline --json | jq -c '[.reasons[].code]')" '["approval.unreadable"]'
expect "policy explain: outside the window" "$(DEPLOYS_NOW="sat 10:00 2026-11-14" "${D[@]}" policy explain docs --offline --json | jq -c '[.reasons[].code]')" '["window.closed"]'
expect "policy explain: a cancel is never held" "$(DEPLOYS_NOW="sat 10:00 2026-11-14" "${D[@]}" policy explain api --action cancel --offline --json | jq -c .allowed)" "true"
has "policy explain: in words" "$("${D[@]}" policy explain api --offline)" "approval.unreadable"
expect "policy export: values only" "$("${D[@]}" policy export | jq -c '[.projects.api.approvals, (.observers | index("dev-watcher") != null)]')" '[2,true]'

# --- the cache folder, and names that are not read ---
chmod 777 "$DEPLOYS_CONFIG/team-cache"
out="$("${D[@]}" team refresh 2>&1)"
expect "cache: a folder others could write is made private" "$(stat -c %a "$DEPLOYS_CONFIG/team-cache" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/team-cache")" "700"
echo "gitlab.com/gr/sub/app" >> "$DEPLOYS_CONFIG/team-repos"
out="$("${D[@]}" team refresh 2>&1)"
has "a repo that is not owner/name is named, not dropped" "$out" "gitlab.com/gr/sub/app: not a GitHub owner/name"
expect "and it is no error in the config's sources (the app shows every error)" "$("${D[@]}" config --json 2>/dev/null | jq '[.sources[] | select(.repo == "gitlab.com/gr/sub/app")] | length')" "0"
# --- a repo without the file: the root listing answers for the second name ---
(
  # Its own folder: the shared stand-in stays for the tests after this one.
  mkdir -p "$tmp/bin-bare"; export PATH="$tmp/bin-bare:$PATH"
  cat > "$tmp/bin-bare/gh" <<'GH2'
#!/bin/bash
echo "gh $*" >> "$CALLS"
for a in "$@"; do path="$a"; done
case "$path" in
  repos/acme/bare/contents) echo '[{"name":"README.md"}]' ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH2
  chmod +x "$tmp/bin-bare/gh"
  export DEPLOYS_CONFIG="$tmp/bare"; mkdir -p "$DEPLOYS_CONFIG"; echo acme/bare > "$DEPLOYS_CONFIG/team-repos"
  : > "$CALLS"; o="$("${D[@]}" team refresh 2>&1)"
  expect "no file: two requests, and remembered as none" "$o:$(grep -c 'gh api' "$CALLS")" "acme/bare: no file:2"
  exit "$fails"
); fails=$?

# --- deploys team pin: the file is read from one commit ---
(
  mkdir -p "$tmp/bin-pin"; export PATH="$tmp/bin-pin:$PATH" PINNED=1111111111111111111111111111111111111111
  cat > "$tmp/bin-pin/gh" <<'GH3'
#!/bin/bash
echo "gh $*" >> "$CALLS"
path=""; jqx=""; shift
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift ;; -H|--cache) shift ;; -*) ;; *) path="$1" ;; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
file() { jq -n --arg c "$1" '{sha:"f1x", content:($c | @base64)}' | answer; exit 0; }
case "$path" in
  repos/acme/pinned) echo '{}' | answer ;;
  repos/acme/pinned/commits/HEAD|repos/acme/pinned/commits/1111111) echo "{\"sha\":\"$PINNED\"}" | answer ;;
  "repos/acme/pinned/contents/deploy-center.json?ref=$PINNED") [ -z "${GONE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }; file '{"approvals":2}' ;;
  repos/acme/pinned/contents/deploy-center.json) file '{"approvals":0}' ;;
  repos/acme/pinned/commits/*) [ -z "${GONE:-}" ] && [[ "$path" == */$PINNED ]] && echo '{}' && exit 0; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH3
  chmod +x "$tmp/bin-pin/gh"
  export DEPLOYS_CONFIG="$tmp/pin"; mkdir -p "$DEPLOYS_CONFIG"; echo acme/pinned > "$DEPLOYS_CONFIG/team-repos"
  seen() { jq -r '[.config.approvals, .pinned // "-"] | map(tostring) | join(" ")' "$DEPLOYS_CONFIG"/team-cache/acme*.json; }
  "${D[@]}" team refresh >/dev/null 2>&1
  expect "no pin: the file of the default branch" "$(seen)" "0 -"
  out="$("${D[@]}" team pin acme/pinned 2>&1)"; rc=$?
  expect "pin: the head of the default branch, as a full hash" "$rc:$(cat "$DEPLOYS_CONFIG/team-pins")" "0:acme/pinned $PINNED"
  out="$("${D[@]}" team refresh 2>&1)"
  has "pin: refresh names the commit" "$out" "acme/pinned: deploy-center.json (pinned to 111111111111)"
  expect "pin: the file of that commit counts" "$(seen)" "2 $PINNED"
  has "pin: list names it" "$("${D[@]}" team list)" "acme/pinned (pinned to 111111111111)"
  GONE=1 "${D[@]}" team refresh >/dev/null 2>&1
  expect "pin: a commit that cannot be read keeps the good copy, never 'no file'" "$(seen)" "2 $PINNED"
  rm -f "$DEPLOYS_CONFIG"/team-cache/acme*
  out="$(GONE=1 "${D[@]}" team refresh 2>&1)"
  has "pin: without a good copy the error says what to do" "$out" "the pinned commit 111111111111 cannot be read"
  out="$("${D[@]}" team pin acme/pinned main 2>&1)"; rc=$?
  expect "pin: a branch name is refused" "$rc:$(cat "$DEPLOYS_CONFIG/team-pins")" "1:acme/pinned $PINNED"
  "${D[@]}" team pin acme/pinned --remove >/dev/null 2>&1; "${D[@]}" team refresh >/dev/null 2>&1
  expect "pin --remove: the default branch again" "$(seen):$(cat "$DEPLOYS_CONFIG/team-pins")" "0 -:"
  # A copy read at another pin is not fresh, however young (a refresh that was on its way when the pin moved).
  printf 'acme/pinned %s\n' "$PINNED" > "$DEPLOYS_CONFIG/team-pins"
  "${D[@]}" config --json >/dev/null 2>&1
  expect "pin: a young copy of another pin is read again" "$(seen)" "2 $PINNED"
  echo "acme/pinned 1111111" > "$DEPLOYS_CONFIG/team-pins"
  out="$("${D[@]}" team refresh 2>&1)"
  has "pin: a damaged line is an error, not the default branch" "$out" "team-pins is unreadable or damaged"
  expect "pin: the good copy stays" "$(seen)" "2 $PINNED"
  exit "$fails"
); fails=$?

# --- freezeExempt and requireRollbackPlan (docs/CHANGE-MANAGEMENT.md) ---
(
  export DEPLOYS_CONFIG="$tmp/cm" DEPLOYS_JOURNAL="$tmp/cm/journal.jsonl"; mkdir -p "$DEPLOYS_CONFIG"; echo acme/freeze > "$DEPLOYS_CONFIG/team-repos"
  cfg="$("${D[@]}" config --json 2>/dev/null)"
  expect "freezeExempt: the top freeze of the file is lifted for that project" "$(q '.projects.site.freeze.value // [] | length')" "0"
  expect "freezeExempt: others keep it" "$(q '.projects.app.freeze.value | map(.reason) | join(",")')" "Year end"
  expect "freezeExempt: a freeze in the entry of the project still holds" "$(q '.projects.help.freeze.value | map(.reason) | join(",")')" "Own"
  expect "requireRollbackPlan: the default of the file, a project may lower it" "$(q '[.projects.app.requireRollbackPlan.value, .projects.help.requireRollbackPlan.value] | map(tostring) | join(",")')" "30,false"
  echo '{"requireRollbackPlan":false,"projects":{"help":{"requireRollbackPlan":7,"freezeExempt":true}}}' > "$DEPLOYS_CONFIG/overrides.json"
  cfg="$("${D[@]}" config --json 2>/dev/null)"
  expect "requireRollbackPlan: this Mac can tighten it, not turn it off" "$(q '[.projects.app.requireRollbackPlan.value, .projects.help.requireRollbackPlan.value] | map(tostring) | join(",")')" "30,7"
  expect "freezeExempt: this Mac cannot lift a freeze" "$(q '.projects.app.freeze.value | length')" "1"
  rm -f "$DEPLOYS_CONFIG/overrides.json"
  # The gate itself, sourced: no deploy is started.
  gate() { DEPLOYS_LIB=1 bash -c '. ./deploys; team_rollback_gate vercel "$1" "$(team_effective)"' _ "$1" 2>&1; }
  out="$(gate app)"; rc=$?
  expect "requireRollbackPlan: no target in the history refuses" "$rc:$(echo "$out" | grep -c 'No rollback plan for app: no successful production deploy of app in the history or live at the host to roll back to from the last 30 days')" "1:1"
  printf '%s\n' '{"at":"2026-09-01T10:00:00Z","platform":"Vercel","name":"app","result":"live","detail":""}' > "$DEPLOYS_JOURNAL"
  out="$(gate app)"; rc=$?
  expect "requireRollbackPlan: a target older than the days refuses" "$rc" "1"
  printf '%s\n' 'not json' '{"at":"2026-11-02T10:00:00Z","platform":"Vercel","name":"app","result":"live","detail":""}' >> "$DEPLOYS_JOURNAL"
  out="$(gate app)"; rc=$?
  expect "requireRollbackPlan: a young enough target lets it through (a broken line is skipped)" "$rc:$out" "0:"
  out="$(gate site)"; rc=$?
  expect "requireRollbackPlan: other projects still need their own" "$rc" "1"
  out="$(DEPLOYS_FORCE_REASON="first deploy" gate site)"; rc=$?
  expect "requireRollbackPlan: --force goes past it, journaled" "$rc:$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '"\(.result) \(.name)"')" "0:forced site"
  expect "requireRollbackPlan: off for a project" "$(gate help; echo "rc=$?")" "rc=0"
  # Nothing in this Mac's history: the deploy the host serves counts, at its age.
  hosted() { DEPLOYS_LIB=1 bash -c '. ./deploys; vercel_call() { echo "$HOST"; }; team_rollback_gate vercel site "$(team_effective)"' 2>&1; }
  live() { jq -nc --arg s "$1" --arg at "$2" '{targets:{production:{id:"d1", readyState:$s, createdAt:(($at | fromdateiso8601) * 1000)}}}'; }
  : > "$DEPLOYS_JOURNAL"
  out="$(HOST="$(live READY 2026-11-02T10:00:00Z)" hosted)"; rc=$?
  expect "requireRollbackPlan: what is live at the host counts" "$rc:$out" "0:"
  out="$(HOST="$(live READY 2026-09-01T10:00:00Z)" hosted)"; rc=$?
  expect "requireRollbackPlan: live but older than the days refuses" "$rc" "1"
  out="$(HOST="$(live ERROR 2026-11-02T10:00:00Z)" hosted)"; rc=$?
  expect "requireRollbackPlan: a failed production deploy is nothing to go back to" "$rc" "1"
  out="$(HOST='{"error":{"message":"not found"}}' hosted)"; rc=$?
  expect "requireRollbackPlan: a host that cannot be read refuses as before" "$rc" "1"
  printf '%s\n' '{"version":1,"requireRollbackPlan":"yes","changeNoteTemplate":"","projects":{"a":{"freezeExempt":1}}}' > "$tmp/cm-bad.json"
  out="$("${D[@]}" team validate "$tmp/cm-bad.json" 2>&1)"; rc=$?
  expect "validate: requireRollbackPlan, freezeExempt and changeNoteTemplate are checked" "$rc:$(echo "$out" | grep -c 'requireRollbackPlan: must be a whole number\|projects.a.freezeExempt: true or false\|changeNoteTemplate: a text')" "1:3"
  exit "$fails"
); fails=$?

# --- a shared file that asks less than before is said once, and kept for doctor ---
(
  export DEPLOYS_CONFIG="$tmp/cfg-loose" FIX="$tmp/fixl"; export DEPLOYS_JOURNAL="$DEPLOYS_CONFIG/journal.jsonl"
  mkdir -p "$DEPLOYS_CONFIG" "$FIX/files/acme/loose"; f="$FIX/files/acme/loose/deploy-center.json"
  echo '{"approvals":2,"observers":["Dev-Watcher"],"window":{"days":["mon"]},"projects":{"a":{"approvals":3},"b":{}}}' > "$f"
  "${D[@]}" team add acme/loose >/dev/null 2>&1
  out="$("${D[@]}" team refresh 2>&1)"; hasnt "loosened: nothing to say the first time" "$out" "asks less"
  echo '{"approvals":1,"projects":{"a":{"approvals":3},"b":{"ignored":true}}}' > "$f"
  out="$("${D[@]}" team refresh 2>&1)"
  has "loosened: approvals" "$out" "team file of acme/loose now asks less: approvals 2 -> 1"
  hasnt "loosened: a project that follows the default is covered by the first line" "$out" "b: approvals"
  has "loosened: an observer gone" "$out" "observer dev-watcher removed"
  has "loosened: the window" "$out" "the deploy window was removed"
  has "loosened: newly ignored" "$out" "b is now ignored"
  hasnt "loosened: a project that kept its number is not named" "$out" "a: approvals"
  out="$("${D[@]}" team refresh 2>&1)"; hasnt "loosened: said once" "$out" "asks less"
  has "loosened: doctor keeps it" "$("${D[@]}" team doctor 2>&1)" "acme/loose: asks less since"
  rm "$f"; out="$("${D[@]}" team refresh 2>&1)"
  has "loosened: the file taken away" "$out" "the file is gone"
  exit "$fails"
); fails=$?

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
