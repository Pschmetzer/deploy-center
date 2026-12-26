#!/bin/bash
# Tests for `deploys timeline`, `deploys recovery` and `deploys when` (lib/insights.sh). No network, no real
# projects: the journal is made up in a temp folder. Run: tests/insights-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_LIB=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e
cli() { env -u DEPLOYS_LIB DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash ./deploys "$@"; }

# A fixed moment: Wednesday 2027-01-13 12:00:00 UTC.
now=1799841600
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
h() { iso $((now - $1 * 3600)); }
journal="$(cat <<J
{"at":"$(h 50)","platform":"Vercel","name":"web","result":"failed","detail":"Build failed: exit 1"}
{"at":"$(h 49)","platform":"Vercel","name":"web","result":"failed","detail":"Build failed again"}
{"at":"$(h 47)","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$(h 30)","platform":"Render","name":"api","result":"failed","detail":"Deploy failed"}
{"at":"$(h 5)","platform":"Vercel","name":"web","result":"other","detail":"Started from the terminal (dpl_1)"}
{"at":"$(h 4)","platform":"Vercel","name":"web","result":"rollback","detail":"back"}
{"at":"$(h 3)","platform":"Vercel","name":"web","result":"forced","detail":"Deployed in the window \"Friday\": hotfix"}
{"at":"$(iso $((now - 86400 * 40)))","platform":"Vercel","name":"old","result":"failed","detail":"too old"}
{"at":"$(iso $((now + 3600)))","platform":"Vercel","name":"later","result":"live","detail":"in the future"}
not json at all
{"at":"nope","name":"bad","result":"live"}
J
)"

# --- timeline_from ---
t="$(timeline_from "$now" 3 "" 50 <<<"$journal")"
expect "timeline: counts the lines of the window, junk and the future left out" "$(jq -c '{total, shown}' <<<"$t")" '{"total":7,"shown":7}'
expect "timeline: newest first" "$(jq -c '[.entries[0:3][] | .kind]' <<<"$t")" '["forced","rollback","deploy"]'
expect "timeline: a journaled start is a deploy, a failure keeps its kind" "$(jq -c '[.entries[] | .kind] | unique' <<<"$t")" '["deploy","failed","forced","rollback"]'
expect "timeline: --limit shows fewer and says how many there are" "$(timeline_from "$now" 3 "" 2 <<<"$journal" | jq -c '{total, shown}')" '{"total":7,"shown":2}'
expect "timeline: one project" "$(timeline_from "$now" 3 api 50 <<<"$journal" | jq -c '{total, n:[.entries[].name] | unique}')" '{"total":1,"n":["api"]}'
expect "timeline: a longer window takes the old line in" "$(timeline_from "$now" 60 "" 50 <<<"$journal" | jq .total)" "8"
expect "timeline: --result keeps one kind" "$(timeline_from "$now" 3 "" 50 failed <<<"$journal" | jq -c '{total, k:[.entries[].kind] | unique}')" '{"total":3,"k":["failed"]}'
expect "timeline: text matches the detail, not case-sensitive" "$(timeline_from "$now" 3 "" 50 "" HOTFIX <<<"$journal" | jq -c '[.entries[].kind]')" '["forced"]'
expect "timeline: the filters count before --limit" "$(timeline_from "$now" 60 "" 1 failed <<<"$journal" | jq -c '{total, shown}')" '{"total":4,"shown":1}'
expect "timeline: a bad --result is refused" "$(cli timeline --result No1 2>&1 | head -1)" "Error: --result takes a kind such as deploy, failed, rollback, forced or note"
expect "timeline: text is literal, so regex characters do not match" "$(timeline_from "$now" 3 "" 50 "" 'Build.*x' <<<"$journal" | jq .total)" "0"
expect "timeline: text matches without regard to case beyond ASCII" "$(timeline_from "$now" 3 "" 50 "" 'änderung' <<<'{"at":"'"$(h 1)"'","name":"w","result":"failed","detail":"Änderung"}' | jq .total)" "1"
expect "timeline: text is searched past the 160 characters shown" "$(timeline_from "$now" 3 "" 50 "" tailword <<<'{"at":"'"$(h 1)"'","name":"w","result":"failed","detail":"'"$(printf 'x%.0s' $(seq 200))"' tailword"}' | jq .total)" "1"
expect "timeline: an empty journal" "$(timeline_from "$now" 3 "" 50 </dev/null | jq -c '{total, entries}')" '{"total":0,"entries":[]}'
expect "timeline: --platform keeps one platform, whatever its case" "$(TIMELINE_PLATFORM=render timeline_from "$now" 3 "" 50 <<<"$journal" | jq -c '[.entries[].name]')" '["api"]'
expect "timeline: an umlaut and a dot in the text stay literal" "$(timeline_from "$now" 3 "" 50 "" 'ä.' <<<'{"at":"'"$(h 1)"'","name":"w","result":"failed","detail":"Ä. und äx"}' | jq .total)" "1"
expect "timeline: --tz moves the text's clock and names the zone" "$(timeline_from "$now" 3 "" 1 <<<'{"at":"2027-01-13T11:30:00Z","name":"w","result":"live"}' | timeline_print Europe/Berlin | grep -c -e '(Europe/Berlin)' -e '12:30')" "2"
expect "timeline: a bad --tz is refused" "$(cli timeline --tz ../etc 2>&1 | grep -c 'time zone like')" "1"
out="$(timeline_print <<<"$t")"
expect "timeline: the text starts with its title" "$(head -n 1 <<<"$out")" "Timeline of the last 3 days (UTC)"
expect "timeline: a failure is shouted, a day is a heading" "$(grep -c 'FAILED\|^  20' <<<"$out")" "6"
expect "timeline: control characters in a detail are blanked" "$(timeline_from "$now" 3 "" 5 <<<'{"at":"'"$(h 1)"'","name":"x","result":"failed","detail":"a\u001b[31mb"}' | jq -r '.entries[0].detail')" "a [31mb"

# --- insights_window ---
w="$(insights_window "$now" 3 <<<"$journal")"
expect "window: only clearly older lines go, junk and unreadable dates pass" "$(grep -c '"name":"old"' <<<"$w") $(grep -c . <<<"$w")" "0 10"
expect "window: the cost share reads this month's deploys whatever --days says" "$(timeline_cost_from "$now" 1 "" 50 "" "" 10 "" "" <<<'{"at":"'"$(h 200)"'","platform":"Vercel","name":"a","result":"live"}
{"at":"'"$(h 1)"'","platform":"Vercel","name":"b","result":"live"}' | jq -c '{total, costShareUsd}')" '{"total":1,"costShareUsd":5}'

# --- recovery_from ---
r="$(recovery_from "$now" 30 "" <<<"$journal")"
expect "recovery: two failures in a row are one outage, ended by the next deploy" "$(jq -c '.projects[] | select(.name == "web") | {recovered, open, medianSeconds}' <<<"$r")" '{"recovered":1,"open":0,"medianSeconds":10800}'
expect "recovery: a failure without a later deploy is open" "$(jq -c '.projects[] | select(.name == "api") | {recovered, open, m:.medianSeconds}' <<<"$r")" '{"recovered":0,"open":1,"m":null}'
expect "recovery: totals, the open outage first" "$(jq -c '{outages, recovered, open, first:.projects[0].name}' <<<"$r")" '{"outages":2,"recovered":1,"open":1,"first":"api"}'
expect "recovery: the old failure is out of a 30-day window" "$(jq '[.projects[].name] | index("old")' <<<"$r")" "null"
expect "recovery: no failures, no outages" "$(recovery_from "$now" 30 "" </dev/null | jq -c '{outages, projects}')" '{"outages":0,"projects":[]}'
expect "recovery: one project" "$(recovery_from "$now" 30 web <<<"$journal" | jq -c '[.projects[].name]')" '["web"]'
expect "recovery_human" "$(recovery_human 45) $(recovery_human 720) $(recovery_human 12000) $(recovery_human 187200)" "45s 12m 3h 20m 2d 4h"
out="$(recovery_print <<<"$r")"
expect "recovery: the text names the open outage" "$(grep -c 'api (Render): 0 recovered, OPEN since' <<<"$out")" "1"

expect "recovery: a rollback does not end an outage, the next deploy does" "$(recovery_from "$now" 30 "" <<<'{"at":"'"$(h 3)"'","name":"w","result":"failed"}
{"at":"'"$(h 2)"'","name":"w","result":"rollback"}' | jq -c '{recovered, open}')" '{"recovered":0,"open":1}'

# --- outages_from ---
o="$(outages_from "$now" 30 "" 20 <<<"$journal")"
expect "outages: two failures in a row are one outage, longest first, open one lasts until now" "$(jq -c '[.outages[] | {name, open}]' <<<"$o")" '[{"name":"api","open":true},{"name":"web","open":false}]'
expect "outages: length of the closed one" "$(jq -c '.outages[] | select(.name == "web") | .seconds' <<<"$o")" "10800"
expect "outages: total and shown" "$(outages_from "$now" 30 "" 1 <<<"$journal" | jq -c '{total, shown}')" '{"total":2,"shown":1}'
expect "outages: one project" "$(outages_from "$now" 30 web 20 <<<"$journal" | jq -c '[.outages[].name]')" '["web"]'
expect "outages: empty journal" "$(outages_from "$now" 30 "" 20 </dev/null | jq -c '{total, outages}')" '{"total":0,"outages":[]}'
expect "outages: csv header and quoting" "$(outages_csv <<<"$o" | head -n 1)" "project,platform,from,to,seconds,open"
expect "outages: csv keeps a formula literal" "$(outages_csv <<<'{"outages":[{"name":"=1+1","platform":"x","from":"a","to":null,"seconds":1,"open":true}]}' | tail -n 1)" "'=1+1,x,a,,1,true"
for c in = + - @; do
  expect "outages: csv defuses a name starting with $c" "$(outages_csv <<<'{"outages":[{"name":"'"$c"'x","platform":"p","from":"a","to":null,"seconds":1,"open":true}]}' | tail -n 1)" "'${c}x,p,a,,1,true"
  expect "export: csv defuses a name and a detail starting with $c" "$(export_csv h '["name","detail"]' <<<'[{"name":"'"$c"'n","detail":"'"$c"'d"}]' | tail -n 1)" "\"'${c}n\",\"'${c}d\""
done
expect "outages: bad option is refused" "$(cli outages --bogus 2>&1 | head -1 | cut -c1-30)" "Error: Unknown option --bogus."

# --- quietdays_from ---
q="$(quietdays_from "$now" 7 "" <<<"$journal")"
expect "quiet-days: quiet and active days add up to the window" "$(jq -c '.quietDays + .activeDays' <<<"$q")" "7"
expect "quiet-days: the day of the last deploy is not quiet" "$(jq -c --arg d "$(iso $((now - 3 * 3600)) | cut -c1-10)" '.quiet | index($d)' <<<"$q")" "null"
expect "quiet-days: empty journal, every day is quiet" "$(quietdays_from "$now" 5 "" </dev/null | jq -c '{quietDays, activeDays}')" '{"quietDays":5,"activeDays":0}'
expect "quiet-days: one project that has none" "$(quietdays_from "$now" 5 nothing <<<"$journal" | jq -c .quietDays)" "5"
expect "quiet-days: bad option is refused" "$(cli quiet-days --bogus 2>&1 | head -1 | cut -c1-30)" "Error: Unknown option --bogus."

# --- when_from ---
w="$(when_from "$now" 90 weekday <<<"$journal")"
expect "when: slots are weekdays, Monday first" "$(jq -c '[.slots[].slot]' <<<"$w")" '["Mon","Tue","Wed","Fri"]'
expect "when: tries are deploys and failures" "$(jq .tries <<<"$w")" "6"
expect "when: too few tries name no best or worst" "$(jq -c '[.best, .worst]' <<<"$w")" '[null,null]'
many=""; for i in 1 2 3 4 5 6; do many="$many{\"at\":\"$(iso $((now - 86400 * 7 * i)))\",\"platform\":\"Vercel\",\"name\":\"w\",\"result\":\"$([ $i -le 3 ] && echo failed || echo live)\",\"detail\":\"x\"}
"; done
for i in 1 2 3 4 5 6; do many="$many{\"at\":\"$(iso $((now - 86400 * 7 * i - 86400)))\",\"platform\":\"Vercel\",\"name\":\"w\",\"result\":\"live\",\"detail\":\"x\"}
"; done
w2="$(when_from "$now" 90 weekday <<<"$many")"
expect "when: Wednesdays fail half the time, Tuesdays never" "$(jq -c '{worst, best}' <<<"$w2")" '{"worst":{"slot":"Wed","deploys":3,"failures":3,"tries":6,"rate":50},"best":{"slot":"Tue","deploys":6,"failures":0,"tries":6,"rate":0}}'
expect "when: by hour, one slot at 12:00" "$(TZ=UTC when_from "$now" 90 hour <<<"$many" | jq -c '[.slots[] | select(.tries > 0) | .slot] | unique')" '["12:00"]'
expect "when: by hour in local time, as the deploy window" "$(TZ=XST-2 when_from "$now" 90 hour <<<"$many" | jq -c '[.slots[] | select(.tries > 0) | .slot] | unique')" '["14:00"]'
expect "when: the text says it is a hint" "$(when_print <<<"$w2" | grep -c 'not a rule')" "1"

# --- the commands ---
# The commands read the real clock: a journal of the last hours, written now.
rnow="$(date +%s)"
{ echo "{\"at\":\"$(iso $((rnow - 7200)))\",\"platform\":\"Vercel\",\"name\":\"web\",\"result\":\"failed\",\"detail\":\"x\"}"
  echo "{\"at\":\"$(iso $((rnow - 3600)))\",\"platform\":\"Vercel\",\"name\":\"web\",\"result\":\"live\",\"detail\":\"ok\"}"; } > "$tmp/journal.jsonl"
cli timeline --days 1 --limit 1 --json | jq -e '.shown == 1 and .total == 2' >/dev/null; expect "cli timeline --json" "$?" "0"
expect "cli recovery: typical recovery of one hour" "$(cli recovery 2>&1 | sed -n 2p)" "  1 outage, 1 recovered, 0 still open, typical recovery 1h 0m"
expect "cli: a bad --days is refused" "$(cli recovery --days x 2>&1 | head -n 1)" "Error: --days takes a number of days, 1 or more"
expect "cli: a bad --by is refused" "$(cli when --by month 2>&1 | head -n 1)" "Error: --by takes weekday or hour"
expect "cli: an unknown option is refused" "$(cli timeline --nope 2>&1 | head -n 1 | cut -c1-28)" "Error: Unknown option --nope"
: > "$tmp/journal.jsonl"
expect "cli: an empty journal is said, not an error" "$(cli when 2>&1 | sed -n 2p)" "  Nothing in the journal for this time."
expect "cli: observer mode may look" "$(DEPLOYS_READONLY=1 cli recovery 2>&1 | sed -n 2p)" "  No failures in the journal for this time."
expect "completion knows the commands" "$(cli completion bash | grep -c 'recovery')" "2"

# --- streak_from ---
sj="$(cat <<J
{"at":"$(h 90)","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$(h 80)","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$(h 70)","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$(h 60)","platform":"Vercel","name":"web","result":"failed","detail":"x"}
{"at":"$(h 50)","platform":"Vercel","name":"web","result":"other","detail":"Started from the terminal (dpl_1)"}
{"at":"$(h 40)","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$(h 30)","platform":"Vercel","name":"web","result":"rollback","detail":"not a deploy"}
{"at":"$(h 20)","platform":"Render","name":"api","result":"failed","detail":"x"}
J
)"
st="$(streak_from "$now" 30 "" <<<"$sj")"
expect "streak: now counts since the last failure, a rollback is not a deploy" "$(jq -c '.projects[] | select(.name == "web") | {current, longest, deploys, failures}' <<<"$st")" '{"current":2,"longest":3,"deploys":5,"failures":1}'
expect "streak: a project that only failed has no streak" "$(jq -c '.projects[] | select(.name == "api") | {current, longest}' <<<"$st")" '{"current":0,"longest":0}'
expect "streak: the longest running streak first" "$(jq -r '.projects[0].name' <<<"$st")" "web"
expect "streak: one project" "$(streak_from "$now" 30 api <<<"$sj" | jq -c '[.projects[].name]')" '["api"]'
expect "streak: an empty journal" "$(streak_from "$now" 30 "" </dev/null | jq -c '.projects')" "[]"
expect "streak: the text line" "$(streak_print <<<"$(streak_from "$now" 30 api <<<"$sj")" | tail -n 1)" "  api (Render): 0 now, longest 0 (0 deploys, 1 failed, last failure $(iso $((now - 20 * 3600)) | cut -c1-10))"

# --- note ---
expect "note_text: control characters and runs of blanks" "$(note_text $'fix\t the   login\001 bug ')" "fix the login bug"
note_text "" >/dev/null 2>&1; expect "note_text: empty is refused" "$?" "1"
note_text "$(printf 'x%.0s' $(seq 1 201))" >/dev/null 2>&1; expect "note_text: over 200 characters is refused" "$?" "1"
if command -v perl >/dev/null 2>&1; then
  note_text "token ghp_abcdefghijklmnop12" >/dev/null 2>&1; expect "note_text: a token is refused, not masked" "$?" "1"
  note_text "DB_PASSWORD=hunter2hunter2" >/dev/null 2>&1; expect "note_text: a password setting is refused" "$?" "1"
fi
: > "$tmp/journal.jsonl"
expect "cli note: says what it wrote" "$(cli note web "hotfix for login")" "Noted for web: hotfix for login"
expect "cli note: one journal line with the result note" "$(jq -c '{platform, name, result, detail}' "$tmp/journal.jsonl")" '{"platform":"cli","name":"web","result":"note","detail":"hotfix for login"}'
expect "cli note: it is in the timeline" "$(cli timeline --days 1 | grep -c 'note .*web (cli): hotfix for login')" "1"
expect "cli note: observer mode may use it (only the local journal)" "$(DEPLOYS_READONLY=1 cli note web "seen" | head -n 1)" "Noted for web: seen"
expect "cli note: a bad project name is refused" "$(cli note 'a?b' x 2>&1 | head -n 1 | cut -c1-30)" "Error: Invalid name or id \"a?b"
expect "cli note: a name with a space (a Render service)" "$(cli note 'My API' x | head -n 1)" "Noted for My API: x"
expect "cli note: owner/repo stays allowed" "$(cli note acme/web x | head -n 1)" "Noted for acme/web: x"
expect "cli note: text is needed" "$(cli note web 2>&1 | head -n 1)" 'Error: Usage: deploys note <project> "text"'
# Who did it: DEPLOYS_BY, else the cached GitHub login, else the account; shown in the timeline.
: > "$tmp/journal.jsonl"
DEPLOYS_BY=dev-two cli note web "by test" >/dev/null
expect "journal by: DEPLOYS_BY is written" "$(jq -r .by "$tmp/journal.jsonl")" "dev-two"
expect "journal by: the timeline names who" "$(cli timeline --days 1 | grep -c 'web (cli): by test – by dev-two')" "1"
: > "$tmp/journal.jsonl"; mkdir -p "$DEPLOYS_CONFIG/team-cache"; printf 'gh-login-one' > "$DEPLOYS_CONFIG/team-cache/me"
cli note web x >/dev/null
expect "journal by: the cached GitHub login" "$(jq -r .by "$tmp/journal.jsonl")" "gh-login-one"
rm -f "$DEPLOYS_CONFIG/team-cache/me"; : > "$tmp/journal.jsonl"
USER=local-acct cli note web x >/dev/null
expect "journal by: else the account" "$(jq -r .by "$tmp/journal.jsonl" | tail -n 1)" "local-acct"
: > "$tmp/journal.jsonl"
DEPLOYS_BY=$'two\nlines' cli note web x >/dev/null
expect "journal by: no plain name: unknown, never missing" "$(jq -r .by "$tmp/journal.jsonl")" "unknown"
expect "cli streak --json" "$(cli streak --json | jq -c '[.projects[].name]')" "[]"
expect "cli streak: an empty window says so" "$(cli streak | tail -n 1)" "  No deploys in the journal for this time."

# --- shipped: the PRs a deploy takes live (lib/x-shipped.sh) ---
cmp='{"ahead_by":5,"commits":[{"commit":{"message":"Add search (#31)\n\nbody"}},{"commit":{"message":"wip"}},
  {"commit":{"message":"Merge pull request #33 from acme/fix-x\n\nFix the header"}},{"commit":{"message":"Search again (#31)"}}]}'
expect "shippr: squash and merge commits, newest first, each once" "$(printf '%s' "$cmp" | jq -c "$SHIP_PR_DEF"' shippr')" \
  '[{"n":33,"title":"Fix the header"},{"n":31,"title":"Search again"}]'
expect "shippr: no PR named, no list" "$(jq -nc '{commits:[{commit:{message:"chore: x"}}]}' | jq -c "$SHIP_PR_DEF"' shippr')" "[]"
expect "ship_note: count and numbers" "$(ship_note '{"prs":[{"n":3,"title":"a"},{"n":2,"title":"b"}],"prsPartial":true}')" " · 2+ PRs (#3, #2)"
expect "ship_note: nothing without a list" "$(ship_note '')$(ship_note '{"prs":[]}')" ""
jl="$tmp/shipj.jsonl"; : > "$jl"
DEPLOYS_JOURNAL="$jl" journal_add vercel web other "Started" '{"repo":"acme/web","sha":"bbbb","prs":[{"n":3,"title":"Fix"}],"name":"evil"}'
expect "journal_add: the extra lands in the line, the name is not overwritten" "$(jq -c '[.name, .repo, .sha, .prs[0].n, has("prevHash")]' "$jl")" '["web","acme/web","bbbb",3,true]'
DEPLOYS_JOURNAL="$jl" journal_add vercel web other "Started" 'not json'
expect "journal_add: a broken extra is left out" "$(tail -n 1 "$jl" | jq -c 'has("prs")')" "false"
sj="$(cat <<J
{"at":"$(h 2)","platform":"Vercel","name":"web","result":"other","repo":"acme/web","sha":"bbbb","prs":[{"n":3,"title":"Fix"},{"n":4,"title":"Add"}]}
{"at":"$(h 1)","platform":"Vercel","name":"web","result":"failed","repo":"acme/web","prs":[{"n":9,"title":"No"}]}
{"at":"$(h 30)","platform":"Render","name":"api","result":"live","repo":"acme/api","prs":[{"n":7,"title":"Old"}]}
{"at":"$(iso $((now - 86400 * 9)))","platform":"Render","name":"api","result":"live","repo":"acme/api","prs":[{"n":1,"title":"Too old"}]}
J
)"
expect "shipped_from: the last 7 days, newest first, failed starts left out" "$(shipped_from "$now" 7 "" <<<"$sj" | jq -c '[.prs, [.deploys[].name]]')" '[3,["web","api"]]'
expect "shipped_from: one project" "$(shipped_from "$now" 7 api <<<"$sj" | jq -c '[.deploys[].prs[].n]')" "[7]"

# --- merges: GitHub's search, one count per owner and repo a day, cached (lib/x-merges.sh) ---
mkdir -p "$tmp/mbin"; cat > "$tmp/mbin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$MERGES_LOG"
case "$*" in *"api graphql"*) ;; *) exit 1 ;; esac
[ -f "$MERGES_LIMIT" ] && { echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1; }
for a in "$@"; do
  case "$a" in q[0-9]*=*) i="${a%%=*}"; i="${i#q}" ;; *) continue ;; esac
  case "$a" in *"user:acme merged:"*) n=40 ;; *"user:octo-org merged:"*) n=7 ;; *"repo:acme/web merged:"*) n=25 ;; *) n=0 ;; esac
  echo "$i $n"
done
G
chmod +x "$tmp/mbin/gh"
echo '{"web":{"org":"acme","repo":"web","ref":"main"},"lab":{"org":"acme","repo":"lab","ref":"main","type":"gitlab"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
mcli() { env -u DEPLOYS_LIB PATH="$tmp/mbin:$PATH" MERGES_LOG="$tmp/m.log" MERGES_LIMIT="$tmp/m.limit" DEPLOYS_MERGES_PAUSE=0 DEPLOYS_MERGES_NO_CHECKOUTS=1 \
  DEPLOYS_NOW="$now" DEPLOYS_JOURNAL="$tmp/mj.jsonl" bash ./deploys "$@"; }
printf '%s\n' "$sj" > "$tmp/mj.jsonl"; : > "$tmp/m.log"
m="$(mcli merges --days 2 --owner octo-org --json)"
expect "merges: owners from vercel-repos.json and --owner, GitLab left out" "$(jq -c '[.owners, .repos]' <<<"$m")" '[["acme","octo-org"],["acme/web"]]'
expect "merges: today's total is the sum of the owners" "$(jq -c '.today | [.date, .total, .complete]' <<<"$m")" '["2027-01-13",47,true]'
expect "merges: per repo, merged and live from the journal" "$(jq -c '.today.repos' <<<"$m")" '[{"repo":"acme/web","merged":25,"live":2}]'
expect "merges: the query" "$(grep -c 'q[0-9]*=is:pr is:merged user:acme merged:2027-01-12' "$tmp/m.log")" "1"
expect "merges: one call a day" "$(grep -c "api graphql" "$tmp/m.log")" "2"
mcli merges --days 2 --owner octo-org >/dev/null
expect "merges: a second run within 15 minutes asks nothing" "$(grep -c "api graphql" "$tmp/m.log")" "2"
expect "merges: the text" "$(mcli merges --days 1 --owner octo-org | sed -n 2p)" "  2027-01-13     47 merged     2 live   acme 40 · octo-org 7"
: > "$tmp/m.log"; touch "$tmp/m.limit"
m="$(mcli merges --days 3 --owner octo-org --json 2>"$tmp/m.err")"
expect "merges: on the rate limit, it stops asking and says so" "$(jq -c '[.rateLimited, .rows[2].total, .rows[0].total]' <<<"$m"):$(grep -c "api graphql" "$tmp/m.log"):$(grep -c "rate limit" "$tmp/m.err")" '[true,null,47]:1:1'
rm -f "$tmp/m.limit"
: > "$tmp/m.log"; m="$(TZ=Pacific/Auckland mcli merges --days 1 --owner octo-org --refresh --json)"
expect "merges: today is the local day, asked with its zone (IDEEN-54)" "$(jq -r '.today.date' <<<"$m"):$(grep -c 'user:acme merged:2027-01-14T00:00:00+13:00..2027-01-14T23:59:59+13:00' "$tmp/m.log")" "2027-01-14:1"
expect "merges: --days is checked" "$(mcli merges --days 0 2>&1 | head -c 40)" "Error: --days takes a number of days, 1 "
rm -f "$DEPLOYS_CONFIG/vercel-repos.json"
expect "merges: no owner known says how to name one" "$(mcli merges 2>&1 | grep -c -- '--owner <o>')" "1"

# --- events beside the deploys (event_add): one stream in `deploys timeline` only ---
ev="$tmp/ev"; mkdir -p "$ev"
printf '{"at":"%s","platform":"Vercel","name":"web","result":"live","detail":"ok"}' "$(iso $(($(date +%s) - 60)))" > "$ev/journal.jsonl"   # no newline at the end
( export DEPLOYS_JOURNAL="$ev/journal.jsonl"; event_add vercel web guard "Auto-deploy switched off"; event_add cli config settings "Imported 2 settings files"
  DEPLOYS_NO_JOURNAL=1 event_add vercel web allow "not written" )
ecli() { env -u DEPLOYS_LIB DEPLOYS_JOURNAL="$ev/journal.jsonl" bash ./deploys "$@"; }
expect "events: the timeline shows them with the deploys" "$(ecli timeline --json | jq -c '[.entries[] | .kind] | sort')" '["deploy","guard","settings"]'
expect "events: --result keeps one kind" "$(ecli timeline --result guard --json | jq -c '[.total, .entries[0].platform, .entries[0].name]')" '[1,"Vercel","web"]'
expect "events: the journal stays as it was" "$(wc -l < "$ev/journal.jsonl" | tr -d ' ')" "0"
expect "events: they are no deploys for recovery" "$(ecli recovery --json | jq -c .outages)" "0"
printf 'not json\n' >> "$ev/events.jsonl"
expect "events: a damaged line is left out" "$(ecli timeline --json | jq .total)" "3"

echo; [ "$fails" = 0 ] && echo "All insights tests passed." || { echo "$fails failed."; exit 1; }
