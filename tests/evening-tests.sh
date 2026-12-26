#!/bin/bash
# Tests for `deploys evening` (lib/x-evening.sh): the day from the journal, prs-state.json, autofix.json and the two
# optional reads (merges, prs), the saved report, `last`, the notification line and the schedule. Fakes only: no
# network, no launchd, no real HOME. Run: tests/evening-tests.sh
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

now="$(date +%s)"; since=$((now - 6 * 3600))
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
{
  echo "{\"at\":\"$(iso $((now - 3600)))\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"other\",\"detail\":\"Started by deploy-changed from the terminal\"}"
  echo "{\"at\":\"$(iso $((now - 1800)))\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"live\",\"detail\":\"ok\"}"
  echo "{\"at\":\"$(iso $((now - 1700)))\",\"platform\":\"render\",\"name\":\"docs\",\"result\":\"live\",\"detail\":\"ok\"}"
  echo "{\"at\":\"$(iso $((now - 1200)))\",\"platform\":\"render\",\"name\":\"api\",\"result\":\"failed\",\"detail\":\"build failed\"}"
  # A pull request that could not be merged is no failed build (isPRMerge in the app).
  echo "{\"at\":\"$(iso $((now - 900)))\",\"platform\":\"github\",\"name\":\"acme/web#12\",\"result\":\"failed\",\"detail\":\"merge conflict\"}"
  echo "{\"at\":\"$(iso $((now - 50000)))\",\"platform\":\"render\",\"name\":\"old\",\"result\":\"failed\",\"detail\":\"yesterday\"}"
  echo "not json"
} > "$DEPLOYS_JOURNAL"
prs="{\"events\":[{\"at\":$((now - 600)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/web\",\"pr\":7},
  {\"at\":$((now - 500)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/api\",\"pr\":3},
  {\"at\":$((now - 400)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"other-org/site\",\"pr\":9},
  {\"at\":$((now - 300)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/web\",\"pr\":7},
  {\"at\":$((now - 600)),\"kind\":\"merge\",\"result\":\"failed\",\"repo\":\"acme/web\",\"pr\":8},
  {\"at\":$((now - 50000)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/web\",\"pr\":1}]}"
af="{\"fires\":[{\"at\":$((now - 9000)),\"project\":\"api\",\"status\":\"fired\",\"prState\":\"merged\",\"prNumber\":12,\"mergedSeenAt\":$((now - 800))},
  {\"at\":$((now - 900)),\"project\":\"shop\",\"status\":\"fired\",\"prState\":\"open\",\"prNumber\":13},
  {\"at\":$((now - 90000)),\"project\":\"old\",\"status\":\"fired\",\"prState\":\"merged\",\"prNumber\":2,\"mergedSeenAt\":$((now - 80000))}]}"
gh='{"today":{"date":"2030-01-01","total":42,"owners":[{"owner":"acme","merged":30},{"owner":"other-org","merged":12},{"owner":"quiet","merged":0}]}}'

out="$(evening_from "$now" "$since" "$prs" "$af" null null < "$DEPLOYS_JOURNAL")"
expect "evening: merged by Deploy Center, each PR once, in the day" "$(jq -c '.merged | [.total, .source, .byDeployCenter]' <<<"$out")" '[3,"deploy-center",3]'
expect "evening: merged per owner, most first" "$(jq -c '[.merged.owners[] | "\(.owner)=\(.merged)"]' <<<"$out")" '["acme=2","other-org=1"]'
expect "evening: went live once per project" "$(jq -c '[.live[].name]' <<<"$out")" '["docs","shop"]'
expect "evening: failed in the day only" "$(jq -c '[.failed[].name]' <<<"$out")" '["api"]'
expect "evening: fixed by autofix: merged fix PRs of the day" "$(jq -c '[.autofixed[] | "\(.project)#\(.pr)"]' <<<"$out")" '["api#12"]'
expect "evening: still open not read" "$(jq -c .open <<<"$out")" "null"
expect "evening: the notification line" "$(evening_line <<<"$out")" "3 PRs merged, 2 live, 1 failed, 1 fixed by autofix"
expect "evening: the text says open was not read" "$(evening_text <<<"$out" | grep -c 'Still open: not read')" "1"

out="$(evening_from "$now" "$since" "$prs" "$af" "$gh" 57 < "$DEPLOYS_JOURNAL")"
expect "evening: GitHub's count wins, owners without merges left out" "$(jq -c '.merged | [.total, .source, [.owners[].owner], .byDeployCenter]' <<<"$out")" '[42,"github",["acme","other-org"],3]'
expect "evening: still open from deploys prs" "$(evening_line <<<"$out")" "42 PRs merged, 2 live, 1 failed, 1 fixed by autofix, 57 open"
expect "evening: the text names the owners" "$(evening_text <<<"$out" | grep -c 'PRs merged: 42 (acme 30, other-org 12)')" "1"
out="$(evening_from "$now" "$since" '{}' '{"fires":[]}' '{"today":{"total":null,"owners":[]}}' null < /dev/null)"
expect "evening: nothing at all; a GitHub count that is not complete is not used" "$(evening_line <<<"$out")" "0 PRs merged, 0 live, 0 failed, 0 fixed by autofix"

# A busy day's state is over 1 MB: too long for an argument, so jq reads it as a file.
big="$(jq -nc --argjson at "$((now - 60))" '{events: [range(5000) | {at: $at, kind: "merge", result: "merged", repo: "acme/web", pr: ., title: ("x" * 200)}]}')"
expect "evening: a large state is read" "$(evening_from "$now" "$since" "$big" '{"fires":[]}' null null < /dev/null | jq '.merged.total')" "5000"

# --- the command: the files, last, offline, a bad option ---
mkdir -p "$DEPLOYS_CONFIG/evening"
for i in $(seq 1 35); do echo '{}' > "$DEPLOYS_CONFIG/evening/2020-01-$(printf '%02d' "$i").json"; : > "$DEPLOYS_CONFIG/evening/2020-01-$(printf '%02d' "$i").txt"; done
echo "$prs" > "$DEPLOYS_CONFIG/prs-state.json"
# away_from_midnight [seconds]: a test that takes "today" apart from the run waits until the day cannot change under it.
away_from_midnight() { local s; s=$((86400 - 10#$(date +%H) * 3600 - 10#$(date +%M) * 60 - 10#$(date +%S))); [ "$s" -gt "${1:-60}" ] || sleep "$((s + 1))"; }
away_from_midnight 60
out="$(env -u DEPLOYS_LIB bash ./deploys evening --offline --hours 6 2>&1)"; rc=$?
expect "evening --offline: exit 0" "$rc" "0"
case "$out" in *"Went live: 2 (docs, shop)"*) ok "evening: the text" ;; *) fail "evening: the text" "$out" ;; esac
day="$(date +%Y-%m-%d)"
expect "evening: today's JSON is written" "$(jq -r '.live | length' "$DEPLOYS_CONFIG/evening/$day.json" 2>/dev/null)" "2"
expect "evening: today's text is written" "$(grep -c 'PRs merged: 3' "$DEPLOYS_CONFIG/evening/$day.txt" 2>/dev/null)" "1"
expect "evening: the newest 30 days stay, both files" "$(find "$DEPLOYS_CONFIG/evening" -name '*.json' | wc -l | tr -d ' '):$(find "$DEPLOYS_CONFIG/evening" -name '*.txt' | wc -l | tr -d ' ')" "30:30"
expect "evening last --json: today's report" "$(env -u DEPLOYS_LIB bash ./deploys evening last --json 2>/dev/null | jq -r '.merged.total')" "3"
expect "evening last: as text" "$(env -u DEPLOYS_LIB bash ./deploys evening last 2>/dev/null | grep -c 'Failed: 1')" "1"
expect "evening --json: an object" "$(env -u DEPLOYS_LIB bash ./deploys evening --offline --no-file --json 2>/dev/null | jq -r 'has("autofixed")')" "true"
rm -rf "$DEPLOYS_CONFIG/evening"
rc=0; env -u DEPLOYS_LIB bash ./deploys evening last >/dev/null 2>&1 || rc=$?
expect "evening last: none yet is exit 1" "$rc" "1"
rc=0; env -u DEPLOYS_LIB bash ./deploys evening --nope >/dev/null 2>&1 || rc=$?
expect "evening: an unknown option is a wrong call" "$rc" "2"
rc=0; env -u DEPLOYS_LIB bash ./deploys evening --hours 0 >/dev/null 2>&1 || rc=$?
expect "evening: --hours 0 is refused" "$rc" "2"
# The day starts at local midnight (a fixed clock: 2027-01-15 08:00 UTC).
expect "evening: the day starts at local midnight (UTC)" "$(TZ=UTC DEPLOYS_NOW=1800000000 env -u DEPLOYS_LIB bash ./deploys evening --offline --no-file --json 2>/dev/null | jq -r .since)" "2027-01-15T00:00:00Z"
expect "evening: the day starts at local midnight (Berlin)" "$(TZ=Europe/Berlin DEPLOYS_NOW=1800000000 env -u DEPLOYS_LIB bash ./deploys evening --offline --no-file --json 2>/dev/null | jq -r .since)" "2027-01-14T23:00:00Z"

# --- --hours: GitHub counts the same hours, not the calendar day ---
mkdir -p "$tmp/gbin"; cat > "$tmp/gbin/gh" <<'G'
#!/bin/bash
case "$*" in *"api graphql"*) ;; *) exit 1 ;; esac
echo "$*" >> "$GH_LOG"
[ -z "${GH_FAIL:-}" ] || exit 1
for a in "$@"; do case "$a" in q[0-9]*=*) i="${a%%=*}"; echo "${i#q} 5" ;; esac; done
G
chmod +x "$tmp/gbin/gh"
echo '{"owners":["acme"]}' > "$DEPLOYS_CONFIG/merges.json"
hev() { PATH="$tmp/gbin:$PATH" GH_LOG="$tmp/gh.log" DEPLOYS_MERGES_NO_CHECKOUTS=1 DEPLOYS_NOW=1800000000 env -u DEPLOYS_LIB bash ./deploys evening --hours 3 --no-file --no-notify "$@" 2>/dev/null; }
expect "evening --hours: GitHub's count of those hours" "$(hev --json | jq -c '.merged | [.total, .source, .day, [.owners[] | "\(.owner)=\(.merged)"]]')" '[5,"github",null,["acme=5"]]'
expect "evening --hours: the query is the window" "$(grep -c 'is:pr is:merged user:acme merged:2027-01-15T05:00:00+00:00\.\.2027-01-15T08:00:00+00:00' "$tmp/gh.log")" "1"
expect "evening --hours: the text says these hours" "$(hev | grep -c 'GitHub, these hours')" "1"
expect "evening --hours: GitHub not answering leaves Deploy Center's count" "$(GH_FAIL=1 hev --json | jq -r .merged.source)" "deploy-center"

# --- schedule: a launchd job at 20:00 that runs `evening`; off until turned on ---
mkdir -p "$tmp/lc" "$tmp/agents"
printf '#!/bin/bash\n# after bootout, print finds nothing (job_off checks that the job is really unloaded)\ncase "$1" in bootstrap) rm -f "$(dirname "$0")/gone" ;; bootout) : > "$(dirname "$0")/gone" ;; print) [ ! -e "$(dirname "$0")/gone" ] || exit 1 ;; esac\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
ev() { PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys evening schedule "$@"; }
expect "schedule: off by default" "$(ev status 2>&1)" "off"
ev on >/dev/null 2>&1
plist="$tmp/agents/app.deploycenter.evening.plist"
expect "schedule: the job runs evening" "$(grep -c '<string>evening</string>' "$plist" 2>/dev/null)" "1"
expect "schedule status: on at 20:00" "$(ev status 2>&1)" "on, every day at 20:00"
ev on 19:30 >/dev/null 2>&1
expect "schedule: the time can be set" "$(ev status --json 2>/dev/null | jq -c .)" '{"scheduled":true,"at":"19:30"}'
expect "jobs: evening is listed and on" "$(PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys jobs --json | jq -r '.[] | select(.name == "evening") | .enabled')" "true"
jlog="$(sed -n 's|.*<key>StandardOutPath</key><string>\([^<]*\)</string>.*|\1|p' "$plist" | head -n 1)"
case "$jlog" in "$tmp"/*)
  mkdir -p "$(dirname "$jlog")"; printf 'starting\nreport written\n\n' > "$jlog"
  expect "jobs: the last line of the log says what it did" "$(PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys jobs --json | jq -r '.[] | select(.name == "evening") | .lastLine')" "report written" ;;
*) echo "FAIL jobs: the evening log is outside the test folder: $jlog"; fails=$((fails+1)) ;;
esac
rc=0; ev on 25:00 >/dev/null 2>&1 || rc=$?
expect "schedule: a bad time is refused" "$rc" "1"
ev off >/dev/null 2>&1
expect "schedule: off again" "$(ev status 2>&1)" "off"
rc=0; DEPLOYS_READONLY=1 PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents2" env -u DEPLOYS_LIB bash ./deploys evening schedule on >/dev/null 2>&1 || rc=$?
expect "schedule: observers cannot turn it on" "$rc:$([ -e "$tmp/agents2/app.deploycenter.evening.plist" ] && echo file || echo none)" "1:none"

echo
if [ "$fails" = 0 ]; then echo "all evening tests passed"; else echo "$fails evening test(s) failed"; exit 1; fi
