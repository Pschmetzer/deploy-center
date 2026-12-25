#!/bin/bash
# Tests for `deploys autoship` (lib/autoship.sh): the decision, the config, a run with a stand-in deploys and gh,
# and the launchd job. Fakes only: no network, no launchd, no real HOME. Run: tests/autoship-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/j.jsonl" DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e

now=1800000000
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
old="$(iso $((now - 3600)))"
head=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
one=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
cfg='{"patterns":["^docs:","Approved-by: release-bot"],"quietMinutes":10,"maxPerDay":3}'
facts="$(jq -nc --arg h "$head" --arg o "$one" --arg at "$old" '{changed:true, building:false, problem:null, headSha:$h,
  compare:{status:"ahead", total:2, commits:[{sha:$o, message:"docs: a", at:$at}, {sha:$h, message:"fix: b\n\nApproved-by: release-bot", at:$at}]},
  preview:{verdict:"ok", blockers:[], freeze:{denied:false}, commits:{count:2}}}')"
code() {  # code <jq change of the facts> [config] [today] [tried]
  autoship_decide "$(jq -c "$1" <<<"$facts")" "${2:-$cfg}" "${3:-0}" "${4:-}" "$now" | jq -r .code
}

# --- the decision ---
expect "decide: all approved, quiet, under the limit" "$(code .)" "deploy"
expect "decide: deploy flag" "$(autoship_decide "$facts" "$cfg" 0 "" "$now" | jq -r .deploy)" "true"
# --- authors and signatures: optional, strict when set ---
who="$(jq -c '.authors = ["octo-dev","mira"]' <<<"$cfg")"
signed="$(jq -c '.requireVerified = true' <<<"$cfg")"
both="$(jq -c '.authors = ["octo-dev","mira"] | .requireVerified = true' <<<"$cfg")"
by='.compare.commits |= map(. + {author:"Octo-Dev", committer:"octo-dev", verified:true})'
expect "authors: listed (any case)" "$(code "$by" "$who")" "deploy"
expect "authors: another login" "$(code "$by | .compare.commits[0].author = \"eve\"" "$who")" "unknown-author"
expect "authors: no login at all" "$(code . "$who")" "unknown-author"
expect "authors: empty list deploys nothing" "$(code "$by" "$(jq -c '.authors = []' <<<"$cfg")")" "unknown-author"
expect "verified: all signed" "$(code "$by" "$signed")" "deploy"
expect "verified: one unsigned" "$(code "$by | .compare.commits[1].verified = false" "$signed")" "unverified"
expect "both: a listed author, signed by someone else" "$(code "$by | .compare.commits[0].committer = \"eve\"" "$both")" "unknown-author"
expect "both: merged with GitHub's button" "$(code "$by | .compare.commits[0].committer = \"web-flow\"" "$both")" "deploy"

expect "decide: nothing waits" "$(code '.changed = false')" "nothing-waits"
expect "decide: a build is running" "$(code '.changed = false | .building = true')" "building"
expect "decide: no patterns deploys nothing" "$(code . '{"patterns":[],"quietMinutes":0,"maxPerDay":3}')" "no-patterns"
expect "decide: a broken pattern deploys nothing" "$(code . '{"patterns":["^docs:","("],"quietMinutes":0,"maxPerDay":3}')" "bad-pattern"
expect "decide: one commit not approved" "$(code '.compare.commits[0].message = "feat: x"')" "unmatched"
expect "decide: ^ is the start of the message, not of a line" "$(code '.compare.commits[0].message = "feat: x\ndocs: y"')" "unmatched"
expect "decide: escaped brackets in a pattern are literal" "$(code '.compare.commits[0].message = "[deploy] a" | .compare.commits[1].message = "[deploy] b"' '{"patterns":["^\\[deploy\\]"],"quietMinutes":0,"maxPerDay":3}')" "deploy"
expect "decide: maxPerDay 0 starts nothing" "$(code . '{"patterns":["^docs:","release-bot"],"quietMinutes":0,"maxPerDay":0}')" "limit"
expect "decide: the body counts" "$(code . '{"patterns":["Approved-by: release-bot|^docs"],"quietMinutes":10,"maxPerDay":3}')" "deploy"
expect "decide: verdict careful" "$(code '.preview.verdict = "careful"')" "blocked"
expect "decide: a blocker" "$(code '.preview.blockers = ["rule says hold"]')" "blocked"
expect "decide: freeze" "$(code '.preview.freeze.denied = true')" "blocked"
expect "decide: a shortened list" "$(code '.compare.total = 300')" "incomplete"
expect "decide: preview counts another number" "$(code '.preview.commits.count = 3')" "incomplete"
expect "decide: the list does not end at the head" "$(code '.compare.commits |= reverse')" "incomplete"
expect "decide: branch diverged" "$(code '.compare.status = "diverged"')" "not-checkable"
expect "decide: compare unreadable" "$(code '.compare = null')" "not-checkable"
expect "decide: a stated problem" "$(code '.problem = "only repos on GitHub can be checked"')" "not-checkable"
expect "decide: quiet time" "$(code ".compare.commits[1].at = \"$(iso $((now - 60)))\"")" "quiet"
expect "decide: a commit without a date waits" "$(code 'del(.compare.commits[1].at)')" "quiet"
expect "decide: the daily limit" "$(code . "$cfg" 3)" "limit"
expect "decide: the same commit is not started twice" "$(code . "$cfg" 1 "$head")" "already-tried"

# --- the config: defaults, empty patterns dropped, a broken file is not the defaults ---
expect "config: defaults" "$(autoship_config | jq -c '[.projects, .patterns, .intervalMinutes, .quietMinutes, .maxPerDay, .notify]')" '[[],[],15,10,3,true]'
echo '{"projects":["vercel/site","nope"],"patterns":["","  ",5,"^docs:"],"intervalMinutes":1,"maxPerDay":999,"notify":false}' > "$(autoship_file)"
expect "config: cleaned and clamped" "$(autoship_config | jq -c '[.projects, .patterns, .intervalMinutes, .maxPerDay, .notify]')" '[["vercel/site"],["^docs:"],5,50,false]'
echo '{"patterns":' > "$(autoship_file)"
autoship_config >/dev/null; expect "config: invalid JSON fails" "$([ $? = 0 ] && echo read || echo failed)" "failed"

echo '{"authors":"octo-dev","requireVerified":"true"}' > "$(autoship_file)"
expect "config: authors and requireVerified fail closed" "$(autoship_config | jq -c '[.authors, .requireVerified]')" '[[],true]'
echo '{"authors":["Octo-Dev","dependabot[bot]","not a login"],"requireVerified":false}' > "$(autoship_file)"
expect "config: logins cleaned" "$(autoship_config | jq -c '[.authors, .requireVerified]')" '[["dependabot[bot]","octo-dev"],false]'
echo '{}' > "$(autoship_file)"
expect "config: without them nothing new is checked" "$(autoship_config | jq -c '[.authors, .requireVerified]')" '[null,false]'

# --- a run, with a stand-in deploys and gh ---
cat > "$tmp/fake" <<'F'
#!/bin/bash
case "$1 $2" in
  "vercel json") cat "$FAKE/row.json" ;;
  "preview "*) cat "$FAKE/preview.json" ;;
  "deploy "*) echo "$*" >> "$FAKE/deploys.log"; [ ! -f "$FAKE/fail" ] ;;
esac
F
chmod +x "$tmp/fake"; export FAKE="$tmp"
export SELF="$tmp/fake"
gh() { cat "$tmp/compare.json"; }
jq -nc --arg h "$head" --arg l "$one" '[{name:"site", changed:true, repo:"acme/site", lastSha:("c" * 40), headSha:$h, ref:"main"}]' > "$tmp/row.json"
jq -nc --arg h "$head" '{status:"ahead", total_commits:1, commits:[{sha:$h, commit:{message:"docs: a", committer:{date:"2020-01-01T00:00:00Z"}}}]}' > "$tmp/compare.json"
echo '{"verdict":"ok","blockers":[],"freeze":{"denied":false},"commits":{"count":1}}' > "$tmp/preview.json"
echo '{"projects":["vercel/site"],"patterns":["^docs:"]}' > "$(autoship_file)"
started() { if [ -f "$tmp/deploys.log" ]; then wc -l < "$tmp/deploys.log" | tr -d ' '; else echo 0; fi; }

autoship_run --dry-run >/dev/null 2>&1
expect "run --dry-run: nothing starts, nothing is written" "$(started):$([ -e "$(autoship_state_file)" ] && echo state || echo none)" "0:none"
autoship_run >/dev/null 2>&1
expect "run without --yes: nothing starts" "$(started)" "0"
autoship_run --yes >/dev/null 2>&1
expect "run --yes: starts exactly the checked commit" "$(cat "$tmp/deploys.log" 2>/dev/null)" "deploy vercel:site --sha $head --yes"
expect "run --yes: counted" "$(jq -r '.counts["vercel/site"]' "$(autoship_state_file)")" "1"
autoship_run --yes >/dev/null 2>&1; autoship_run --yes >/dev/null 2>&1
expect "run again: not the same commit twice" "$(started)" "1"
expect "run again: the same answer is listed once" "$(jq -c '[.runs[].code]' "$(autoship_state_file)")" '["already-tried","deploy"]'
rm -f "$(autoship_state_file)"; : > "$tmp/fail"
autoship_run --yes >/dev/null 2>&1; rc=$?
expect "failed start: exit 1, counted, listed" "$rc:$(jq -r '[.counts["vercel/site"], .runs[0].code] | join(" ")' "$(autoship_state_file)")" "1:1 failed"
rm -f "$tmp/fail" "$tmp/deploys.log" "$(autoship_state_file)"
SHAFAIL_FILE="$(rolledback_file)" shafail_note vercel site "$head"
autoship_run --yes >/dev/null 2>&1
expect "rolled back: not started, and said so" "$(started):$(jq -r '.runs[0].code' "$(autoship_state_file)")" "0:rolled-back"
rm -f "$(rolledback_file)"
echo 'garbage' > "$(autoship_state_file)"
autoship_run --yes >/dev/null 2>&1; rc=$?
expect "unreadable state: nothing starts" "$rc:$(started)" "1:0"
rm -f "$(autoship_state_file)"
jq -c '.total_commits = 400' "$tmp/compare.json" > "$tmp/c" && mv "$tmp/c" "$tmp/compare.json"
autoship_run --yes >/dev/null 2>&1
expect "shortened list: nothing starts" "$(started):$(jq -r '.runs[0].code' "$(autoship_state_file)")" "0:incomplete"
echo '{"site":{"reason":"hold on"}}' > "$DEPLOYS_CONFIG/project-locks.json"
rm -f "$(autoship_state_file)"
autoship_run --yes >/dev/null 2>&1
expect "a locked project: nothing starts, nothing counted" "$(started):$(jq -r '[.runs[0].code, (.counts | length | tostring)] | join(" ")' "$(autoship_state_file)")" "0:blocked 0"
rm -f "$DEPLOYS_CONFIG/project-locks.json"
jq -c '.total_commits = 1' "$tmp/compare.json" > "$tmp/c" && mv "$tmp/c" "$tmp/compare.json"
echo '{"projects":["vercel/site"],"patterns":["^docs:"],"authors":["mira"],"requireVerified":true}' > "$(autoship_file)"
rm -f "$(autoship_state_file)"
autoship_run --yes >/dev/null 2>&1
expect "authors: a commit without a GitHub login starts nothing" "$(started):$(jq -r '.runs[0].code' "$(autoship_state_file)")" "0:unknown-author"
jq -c '.commits[0] |= (.author = {login:"mira"} | .committer = {login:"web-flow"} | .commit.verification = {verified:true})' "$tmp/compare.json" > "$tmp/c" && mv "$tmp/c" "$tmp/compare.json"
autoship_run --dry-run > "$tmp/dry" 2>&1
expect "authors: GitHub's fields are read from the compare" "$(grep -c 'would DEPLOY' "$tmp/dry")" "1"
expect "status: says what is checked" "$(autoship_status | grep -cE '^  (authors: mira|signed commits: required)$')" "2"
echo '{"projects":["vercel/site"],"patterns":["^docs:"]}' > "$(autoship_file)"
echo '{"projects":["vercel/site"],"patterns":["^docs:"],"maxPerDay":0}' > "$(autoship_file)"
expect "status: a limit of 0 is said out loud" "$(autoship_status | grep -c 'maxPerDay is 0: nothing is deployed')" "1"
echo '{"projects":["vercel/site"],"patterns":["^docs:"]}' > "$(autoship_file)"
expect "status: says the message alone is not proof" "$(autoship_status | grep -c 'commit message only')" "1"
echo '[]' > "$tmp/row.json"
autoship_run --yes >/dev/null 2>&1; rc=$?
expect "unknown project: error, nothing starts" "$rc:$(jq -r '.runs[0].code' "$(autoship_state_file)")" "1:error"

# --- the command and the launchd job ---
mkdir -p "$tmp/lc" "$tmp/agents"
printf '#!/bin/bash\n# after bootout, print finds nothing (job_off checks that the job is really unloaded)\ncase "$1" in bootstrap) rm -f "$(dirname "$0")/gone" ;; bootout) : > "$(dirname "$0")/gone" ;; print) [ ! -e "$(dirname "$0")/gone" ] || exit 1 ;; esac\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
d() { PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys autoship "$@"; }
plist="$tmp/agents/app.deploycenter.autoship.plist"
expect "status: off by default" "$(d status --json 2>/dev/null | jq -c .scheduled)" "false"
echo '{"projects":["vercel/site"],"patterns":["^docs:"],"intervalMinutes":20}' > "$(autoship_file)"
d on >/dev/null 2>&1
expect "on: the job runs autoship run --yes" "$(grep -c '<string>autoship</string><string>run</string><string>--yes</string>' "$plist" 2>/dev/null)" "1"
expect "on: the job starts this repo's script, as the other jobs do" "$(grep -cF "<string>/bin/bash</string><string>$PWD/deploys</string>" "$plist" 2>/dev/null)" "1"
expect "on: every 20 minutes" "$(grep -c '<key>StartInterval</key><integer>1200</integer>' "$plist" 2>/dev/null)" "1"
expect "status: on" "$(d status --json 2>/dev/null | jq -c .scheduled)" "true"
d off >/dev/null 2>&1
expect "off: the job is gone" "$([ -e "$plist" ] && echo file || echo none)" "none"
rc=0; DEPLOYS_READONLY=1 d on >/dev/null 2>&1 || rc=$?
expect "on: observers cannot turn it on" "$rc:$([ -e "$plist" ] && echo file || echo none)" "1:none"
rc=0; DEPLOYS_READONLY=1 d run --yes >/dev/null 2>&1 || rc=$?
expect "run --yes: refused for observers" "$rc" "1"
rc=0; d nope >/dev/null 2>&1 || rc=$?
expect "an unknown word is a wrong call" "$rc" "2"

echo
if [ "$fails" = 0 ]; then echo "all autoship tests passed"; else echo "$fails autoship test(s) failed"; exit 1; fi
