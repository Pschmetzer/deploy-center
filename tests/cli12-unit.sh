#!/bin/bash
# Tests for round 12 of the CLI: `deploys digest`, `deploys freeze`, `deploys doctor --fix`, --json on the list
# commands that lacked it, completion of the new commands, and direct tests for lib/ helpers that had none
# (http_retry_after, gitlab_enc, githost_cache_name, hooks_ours, hooks_husky, team_repo_list, sv_rate, rules_on).
# No network, no real projects; the journal and window.json are files in a temp folder. Run: tests/cli12-unit.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
# shellcheck source=../deploys
. ./deploys
# shellcheck source=../lib/savings.sh
. ./lib/savings.sh
set +e
cli() { env -u DEPLOYS_LIB bash ./deploys "$@"; }

# --- freeze_time ---
expect "freeze_time: 15" "$(freeze_time 15)" "15:00"
expect "freeze_time: 9:30" "$(freeze_time 9:30)" "09:30"
expect "freeze_time: 24:00 ends the day" "$(freeze_time 24:00)" "24:00"
expect "freeze_time: 08" "$(freeze_time 08)" "08:00"
for bad in 25 24:01 12:60 abc 1530 "" 9:5; do freeze_time "$bad" >/dev/null 2>&1; expect "freeze_time: refuses [$bad]" "$?" "1"; done

# --- freeze_day, freeze_days ---
expect "freeze_day: Friday" "$(freeze_day Friday)" "fri"
expect "freeze_day: THU" "$(freeze_day THU)" "thu"
freeze_day fr >/dev/null 2>&1; expect "freeze_day: refuses fr" "$?" "1"
expect "freeze_days: one day" "$(freeze_days fri)" '["fri"]'
expect "freeze_days: list in week order, once each" "$(freeze_days sun,fri,fri,mon)" '["mon","fri","sun"]'
expect "freeze_days: range" "$(freeze_days mon-wed)" '["mon","tue","wed"]'
expect "freeze_days: a range past Sunday" "$(freeze_days sat-mon)" '["mon","sat","sun"]'
expect "freeze_days: weekend" "$(freeze_days weekend)" '["sat","sun"]'
expect "freeze_days: weekdays" "$(freeze_days weekdays)" '["mon","tue","wed","thu","fri"]'
expect "freeze_days: daily is every day" "$(freeze_days daily)" '[]'
for bad in "" noday fri,xyz mon-xyz; do freeze_days "$bad" >/dev/null 2>&1; expect "freeze_days: refuses [$bad]" "$?" "1"; done

# --- freeze_add_json, freeze_remove_json, freeze_view ---
expect "freeze_add_json: into an empty file" "$(freeze_add_json '{}' '["fri"]' 15:00 24:00 '')" '{"deny":[{"from":"15:00","to":"24:00","days":["fri"]}]}'
expect "freeze_add_json: keeps tz and other rules, adds the reason" \
  "$(freeze_add_json '{"tz":"Europe/Berlin","deny":[{"dates":["2026-12-24"]}]}' '[]' 00:00 06:00 'night' | jq -c '{tz, n:(.deny | length), last:.deny[-1]}')" \
  '{"tz":"Europe/Berlin","n":2,"last":{"from":"00:00","to":"06:00","reason":"night"}}'
freeze_add_json '[1]' '["fri"]' 15:00 24:00 '' >/dev/null 2>&1; expect "freeze_add_json: a file that is no object fails" "$([ $? -ne 0 ] && echo failed)" "failed"
expect "freeze_remove_json: rule 2 of 3" "$(freeze_remove_json '{"deny":[{"from":"1"},{"from":"2"},{"from":"3"}]}' 2)" '{"deny":[{"from":"1"},{"from":"3"}]}'
freeze_remove_json '{"deny":[{"from":"1"}]}' 2 >/dev/null 2>&1; expect "freeze_remove_json: no such rule" "$([ $? -ne 0 ] && echo failed)" "failed"
freeze_remove_json '{"deny":[{"from":"1"}]}' 0 >/dev/null 2>&1; expect "freeze_remove_json: rule 0 does not exist" "$([ $? -ne 0 ] && echo failed)" "failed"
expect "freeze_view: rules numbered, defaults filled in" \
  "$(freeze_view '{"deny":[{"days":["fri"],"from":"15:00"}]}' '{"configured":true,"denied":false}' | jq -c '{c:.configured, now:.closedNow, r:.rules}')" \
  '{"c":true,"now":false,"r":[{"n":1,"days":["fri"],"from":"15:00","to":"24:00","reason":null}]}'

# --- freeze, the command ---
out="$(cli freeze)"; expect "freeze: nothing set" "$(head -n 1 <<<"$out")" "No closed times set. Deploys are allowed at any time."
expect "freeze --json: nothing set" "$(cli freeze --json | jq -c '{configured, rules}')" '{"configured":false,"rules":[]}'
cli freeze add fri 15:00 --reason "no Friday deploys" >/dev/null; rc=$?
expect "freeze add: written" "$rc $(jq -c '.deny' "$DEPLOYS_CONFIG/window.json")" '0 [{"from":"15:00","to":"24:00","days":["fri"],"reason":"no Friday deploys"}]'
expect "freeze add: the file is private" "$(ls -l "$DEPLOYS_CONFIG/window.json" | cut -c1-10)" "-rw-------"
expect "window: closed on Friday 15:30" "$(DEPLOYS_NOW="fri 15:30 2026-11-13" cli window 2>&1 | grep -c 'Closed')" "1"
DEPLOYS_NOW="fri 15:30 2026-11-13" cli window >/dev/null 2>&1; expect "window: exit 1 when closed" "$?" "1"
DEPLOYS_NOW="fri 14:59 2026-11-13" cli window >/dev/null 2>&1; expect "window: open at 14:59" "$?" "0"
expect "freeze: says closed now" "$(DEPLOYS_NOW="fri 16:00 2026-11-13" cli freeze | grep -c '^Closed now')" "1"
expect "freeze --json: closedNow" "$(DEPLOYS_NOW="fri 16:00 2026-11-13" cli freeze --json | jq -c '{closedNow, reason}')" '{"closedNow":true,"reason":"no Friday deploys"}'
# A closed window stops a deploy before anything is asked of a platform (no --force).
# One made-up platform with one project that has a commit waiting (a fake gh answers for the branch head): with nothing to
# deploy the command says so before it looks at the window, so the window test needs something that would start.
mkdir -p "$tmp/fz/providers" "$tmp/fzbin"
cp deploys "$tmp/fz/deploys"; cp -R lib "$tmp/fz/lib"
cat > "$tmp/fz/providers/fake.sh" <<'PROV'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":true,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { echo '[{"name":"shop","id":"p1","auto":false,"deployable":true,"paused":false,"repo":"acme/shop","ref":"main","lastAt":1700000000,"lastSha":"aaaa","lastState":"ready","fetchError":null,"phase":"ready"}]'; }
fake_deploy_json() { echo "STARTED" >> "$tmp/started"; echo '{"id":"d1","url":null,"state":"queued","phase":"queued"}'; }
PROV
printf '#!/bin/bash\ncase "$*" in *rate_limit*) echo "{\\"remaining\\":4000}" ;; *commits/main*) echo "{\\"sha\\":\\"bbbb\\",\\"commit\\":{\\"message\\":\\"head\\",\\"committer\\":{\\"date\\":\\"2026-01-02T00:00:00Z\\"}}}" ;; *compare*) echo "{\\"ahead_by\\":1,\\"status\\":\\"ahead\\",\\"commits\\":[{\\"sha\\":\\"bbbb\\",\\"commit\\":{\\"message\\":\\"x (#1)\\",\\"committer\\":{\\"date\\":\\"2026-01-02T00:00:00Z\\"}}}]}" ;; *) echo "[]" ;; esac\n' > "$tmp/fzbin/gh"; chmod +x "$tmp/fzbin/gh"
echo '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
out="$(PATH="$tmp/fzbin:$PATH" DEPLOYS_DIR="$tmp/fz" DEPLOYS_NOW="fri 16:00 2026-11-13" env -u DEPLOYS_LIB bash "$tmp/fz/deploys" deploy-changed --yes 2>&1)"
expect "freeze: nothing was started in the window" "$([ -e "$tmp/started" ] && echo started || echo none)" "none"
expect "freeze: deploy-changed --yes is refused in the window" "$(grep -c 'No deploys now\|deploy window is closed' <<<"$out")" "1"
echo '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
cli freeze add sat,sun 0 >/dev/null; cli freeze add mon-wed 9:30 12 --reason='standup' >/dev/null
expect "freeze add: three rules" "$(cli freeze --json | jq -c '[.rules[] | "\(.n) \(.from)-\(.to)"]')" '["1 15:00-24:00","2 00:00-24:00","3 09:30-12:00"]'
cli freeze remove 2 >/dev/null; expect "freeze remove: rule 2 gone, the rest renumbered" "$(cli freeze --json | jq -c '[.rules[] | "\(.n) \(.from)"]')" '["1 15:00","2 09:30"]'
out="$(cli freeze remove 9 2>&1)"; rc=$?; expect "freeze remove: no such rule" "$rc $(grep -c 'There is no rule 9' <<<"$out")" "1 1"
out="$(cli freeze remove x 2>&1)"; expect "freeze remove: usage" "$(grep -c 'Usage: deploys freeze remove' <<<"$out")" "1"
for bad in "add bad 15:00" "add fri 25:00" "add fri 15:00 99" "add fri 15:00 15:00" "add fri" "add fri 15:00 --nope"; do
  # shellcheck disable=SC2086  # the words of the command
  cli freeze $bad >/dev/null 2>&1; rc=$?
  case "$bad" in "add fri"|"add fri 15:00 --nope") want=2 ;; *) want=1 ;; esac   # a wrong call is 2, a bad value 1
  expect "freeze: refuses [$bad]" "$rc" "$want"
done
expect "freeze: a refused add changes nothing" "$(cli freeze --json | jq '.rules | length')" "2"
cp "$DEPLOYS_CONFIG/window.json" "$tmp/w.bak"; echo 'not json' > "$DEPLOYS_CONFIG/window.json"
out="$(cli freeze add fri 15:00 2>&1)"; rc=$?
expect "freeze add: a window.json that cannot be read is not overwritten" "$rc $(cat "$DEPLOYS_CONFIG/window.json")" "1 not json"
cp "$tmp/w.bak" "$DEPLOYS_CONFIG/window.json"
cli freeze add fri 17 --reason $'bad\001text' >/dev/null; expect "freeze add: control characters leave the reason" "$(jq -r '.deny[-1].reason' "$DEPLOYS_CONFIG/window.json")" "badtext"
cli freeze clear >/dev/null; expect "freeze clear: no rules, file kept" "$(jq -c '.deny' "$DEPLOYS_CONFIG/window.json")" "[]"
expect "freeze clear: written to the team journal [dc-task:3121039225]" "$(jq -r 'select(.kind == "rule" and .what == "freeze clear") | .after' "$DEPLOYS_CONFIG/team-journal.jsonl" 2>/dev/null | tail -n 1)" "0 rule(s)"
expect "freeze: nothing set after clear" "$(cli freeze | head -n 1)" "No closed times set. Deploys are allowed at any time."
rm -f "$DEPLOYS_CONFIG/window.json"; expect "freeze clear: without a file" "$(cli freeze clear)" "No closed times set."
# Observer mode may look and set a closed time: it only restricts.
cli freeze add fri 15:00 >/dev/null; expect "freeze add: allowed in observer mode" "$(DEPLOYS_READONLY=1 cli freeze add sat 8 >/dev/null 2>&1; echo $?)" "0"
rm -f "$DEPLOYS_CONFIG/window.json"

# --- digest_from ---
now=1800000000   # a fixed moment
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
d1="$(iso $((now - 3600)))"; d2="$(iso $((now - 86400 * 2)))"; d3="$(iso $((now - 86400 * 6)))"; old="$(iso $((now - 86400 * 20)))"; future="$(iso $((now + 3600)))"
journal="$(cat <<J
{"at":"$d1","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$d1","platform":"Vercel","name":"web","result":"failed","detail":"Build failed: exit 1"}
{"at":"$d2","platform":"cli","name":"api","result":"other","detail":"Started from the terminal (dpl_1)"}
{"at":"$d2","platform":"cli","name":"api","result":"other","detail":"Rolled back: x answered 500"}
{"at":"$d2","platform":"Render","name":"api","result":"rollback","detail":"back"}
{"at":"$d3","platform":"Vercel","name":"web","result":"live","detail":"ok"}
{"at":"$d3","platform":"Vercel","name":"web","result":"forced","detail":"Deployed in the window"}
{"at":"$d3","platform":"Vercel","name":"web","result":"skipped","detail":"s"}
{"at":"$d3","platform":"Vercel","name":"web","result":"cancelled","detail":"c"}
{"at":"$d3","platform":"Vercel","name":"web","result":"preview","detail":"p"}
{"at":"$old","platform":"Vercel","name":"old","result":"live","detail":"too old"}
{"at":"$future","platform":"Vercel","name":"later","result":"live","detail":"in the future"}
{"at":"not a date","platform":"Vercel","name":"bad","result":"live"}
not json at all
[1,2]
J
)"
dg="$(digest_from "$now" 7 <<<"$journal")"
expect "digest_from: counts" "$(jq -c '{entries, deploys, failures, rollbacks, forced, previews, skipped, cancelled}' <<<"$dg")" \
  '{"entries":10,"deploys":3,"failures":1,"rollbacks":1,"forced":1,"previews":1,"skipped":1,"cancelled":1}'
expect "digest_from: failure rate" "$(jq .failureRate <<<"$dg")" "25"
expect "digest_from: projects, the most deploys first" "$(jq -c '[.projects[] | "\(.name) \(.deploys)/\(.failures)"]' <<<"$dg")" '["web 2/1","api 1/0"]'
expect "digest_from: the latest failure" "$(jq -c '.lastFailures | map(.detail)' <<<"$dg")" '["Build failed: exit 1"]'
expect "digest_from: a shorter window leaves the older lines out" "$(digest_from "$now" 1 <<<"$journal" | jq -c '{entries, deploys}')" '{"entries":2,"deploys":1}'
expect "digest_from: a longer window takes the old line in" "$(digest_from "$now" 30 <<<"$journal" | jq .deploys)" "4"
expect "digest_from: an empty journal" "$(digest_from "$now" 7 </dev/null | jq -c '{entries, deploys, failureRate, busiestDay, projects}')" '{"entries":0,"deploys":0,"failureRate":null,"busiestDay":null,"projects":[]}'
expect "digest_from: control characters in a detail are replaced" \
  "$(printf '{"at":"%s","name":"w","result":"failed","detail":"a\\u001b[31mb"}\n' "$d1" | digest_from "$now" 7 | jq -r '.lastFailures[0].detail' | cat -v)" "a [31mb"
expect "digest_from: a fraction in the time is read" "$(printf '{"at":"%s","name":"w","result":"live"}\n' "${d1%Z}.123Z" | digest_from "$now" 7 | jq .deploys)" "1"

# who started them, and the team journal (approved, forced, asked)
expect "digest: a failed pull request merge is no failed build" "$(printf '{"at":"%s","platform":"github","name":"acme/web#12","result":"failed"}\n{"at":"%s","platform":"vercel","name":"web","result":"failed"}\n' "$d1" "$d1" | digest_from "$now" 7 | jq -c '[.failures, [.projects[].name]]')" '[1,["web"]]'
bj="$(printf '{"at":"%s","name":"w","result":"live","by":"dev-one"}\n{"at":"%s","name":"w","result":"live","by":"dev-one"}\n{"at":"%s","name":"a","result":"failed","by":"dev-two"}\n{"at":"%s","name":"a","result":"live"}\n' "$d1" "$d1" "$d2" "$d2")"
expect "digest_from: people, the most deploys first, lines without by left out" "$(digest_from "$now" 7 <<<"$bj" | jq -c '[.people[] | "\(.by) \(.deploys)/\(.failures)"]')" '["dev-one 2/0","dev-two 0/1"]'
# the branches (the journal's "ref", IDEEN-44-5-12 #7): counted when there are some, shown when more than one
rj="$(printf '{"at":"%s","name":"w","result":"live","ref":"main"}\n{"at":"%s","name":"w","result":"failed","ref":"release/1"}\n{"at":"%s","name":"w","result":"live","ref":"main"}\n{"at":"%s","name":"w","result":"live"}\n' "$d1" "$d1" "$d2" "$d2")"
expect "digest_from: branches, lines without ref left out" "$(digest_from "$now" 7 <<<"$rj" | jq -c '[.branches[] | "\(.ref) \(.deploys)/\(.failures)"]')" '["main 2/0","release/1 0/1"]'
expect "digest: the branches line" "$(digest_from "$now" 7 <<<"$rj" | digest_print | grep -c 'Branches: main (2), release/1 (0, 1 failed)')" "1"
expect "digest: one branch only, no line" "$(digest_from "$now" 7 <<<"$(head -1 <<<"$rj")" | digest_print | grep -c Branches)" "0"
tj="$(printf '{"at":%s,"kind":"approved","project":"w","approvals":[{"user":"dev-two"}]}\n{"at":%s,"kind":"approved","project":"w","approvals":[{"user":"dev-two"},{"user":"dev-three"}]}\n{"at":%s,"kind":"forced","project":"a"}\n{"at":%s,"kind":"asked","project":"a"}\n{"at":%s,"kind":"approved","project":"old","approvals":[{"user":"dev-four"}]}\nnot json\n' $((now - 60)) $((now - 120)) $((now - 180)) $((now - 240)) $((now - 86400 * 20)))"
expect "digest_team: counts in the window, approvers by count" "$(digest_team "$now" 7 <<<"$tj")" '{"approved":2,"forced":1,"asked":1,"approvers":[{"user":"dev-two","count":2},{"user":"dev-three","count":1}]}'
expect "digest_team: nothing in the window is null" "$(digest_team "$now" 7 </dev/null)" "null"
tt="$(digest_from "$now" 7 <<<"$bj" | jq -c --argjson t "$(digest_team "$now" 7 <<<"$tj")" '. + {team:$t, savings:null, savingsAsked:false}' | digest_print)"
case "$tt" in *"  By: dev-one (2), dev-two (0, 1 failed)"*) ok "digest_print: the people line" ;; *) fail "digest_print: the people line" "[  By: dev-one (2), dev-two (0, 1 failed)] not in [$tt]" ;; esac
case "$tt" in *"  Team: 2 approved (by dev-two 2, dev-three 1), 1 forced past their approvals, 1 ask"*) ok "digest_print: the team line" ;; *) fail "digest_print: the team line" "[  Team: 2 approved (by dev-two 2, dev-three 1), 1 forced past their approvals, 1 ask] not in [$tt]" ;; esac
case "$(digest_from "$now" 7 <<<"$bj" | jq -c --argjson t "$(digest_team "$now" 7 <<<"$tj")" '. + {team:$t, savings:null}' | digest_markdown)" in *"- Approved: 2 (by dev-two 2, dev-three 1), forced past their approvals: 1, asks: 1"*) ok "digest_markdown: the team line" ;; *) fail "digest_markdown: the team line" "[- Approved: 2 (by dev-two 2, dev-three 1), forced past their approvals: 1, asks: 1] not in [$(digest_from "$now" 7 <<<"$bj" | jq -c --argjson t "$(digest_team "$now" 7 <<<"$tj")" '. + {team:$t, savings:null}' | digest_markdown)]" ;; esac

# --- digest_savings, digest_print ---
expect "digest_savings: from a ledger" "$(digest_savings "$(cat tests/fixtures/savings/ledger-report.json)" | jq -c '{estimate, since, usdComplete, k:(.skippedBuilds | type)}')" '{"estimate":true,"since":"2026-01-20","usdComplete":false,"k":"number"}'
expect "digest_savings: no ledger is null" "$(digest_savings '{"error":"x"}')" "null"
expect "digest_savings: garbage is null" "$(digest_savings 'not json')" "null"
expect "digest_savings: nothing is null" "$(digest_savings '')" "null"
txt="$(jq -c '. + {savings:null, savingsAsked:false}' <<<"$dg" | digest_print)"
expect "digest_print: headline" "$(sed -n 2p <<<"$txt")" "  3 deploys, 1 failed (25%), 1 rolled back, 1 forced"
expect "digest_print: no savings line when not asked" "$(grep -c Savings <<<"$txt")" "0"
expect "digest_print: savings unavailable when asked" "$(jq -c '. + {savings:null, savingsAsked:true}' <<<"$dg" | digest_print | grep -c 'Savings: not available')" "1"
expect "digest_print: savings from the ledger" "$(jq -c --argjson s "$(digest_savings "$(cat tests/fixtures/savings/ledger-report.json)")" '. + {savings:$s, savingsAsked:true}' <<<"$dg" | digest_print | grep -c 'Savings (estimate')" "1"
expect "digest_print: an empty week" "$(digest_from "$now" 7 </dev/null | jq -c '. + {savings:null, savingsAsked:false}' | digest_print | sed -n 2p)" "  Nothing in the journal for this time."
expect "digest_print: one deploy is singular" "$(printf '{"at":"%s","name":"w","result":"live"}\n' "$d1" | digest_from "$now" 1 | jq -c '. + {savings:null, savingsAsked:false}' | digest_print | head -n 1 | cut -c1-24)" "Digest of the last 1 day"

# --- digest, the command (no network: --no-savings) ---
rm -f "$DEPLOYS_JOURNAL"
expect "digest: no journal yet" "$(cli digest --no-savings | sed -n 2p)" "  Nothing in the journal for this time."
nowiso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Vercel","name":"web","result":"live","detail":"ok"}\n{"at":"%s","platform":"Vercel","name":"web","result":"failed","detail":"x"}\n' "$nowiso" "$nowiso" > "$DEPLOYS_JOURNAL"
expect "digest --json: counts" "$(cli digest --no-savings --json | jq -c '{deploys, failures, days, savings, savingsAsked}')" '{"deploys":1,"failures":1,"days":7,"savings":null,"savingsAsked":false}'
printf '{"at":%s,"kind":"approved","project":"web","approvals":[{"user":"dev-two"}]}\n' "$(date +%s)" > "$DEPLOYS_CONFIG/team-journal.jsonl"
expect "digest --json: the team journal is counted" "$(cli digest --no-savings --json | jq -c '.team')" '{"approved":1,"forced":0,"asked":0,"approvers":[{"user":"dev-two","count":1}]}'
rm -f "$DEPLOYS_CONFIG/team-journal.jsonl"
expect "digest --days 30 --json" "$(cli digest --no-savings --days 30 --json | jq .days)" "30"
for bad in "--days 0" "--days x" "--days" "--days 99999" "--nope"; do
  # shellcheck disable=SC2086  # the words of the command
  cli digest --no-savings $bad >/dev/null 2>&1; rc=$?
  # A wrong value, a number past the limit or an unknown option is a wrong call (2).
  want=2
  expect "digest: refuses [$bad]" "$rc" "$want"
done
expect "digest: reads the journal and starts nothing" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "2"

# --- doctor --fix: shown, never run ---
dj='{"jq":true,"githubCli":true,"githubLoggedIn":false,"perl":true,"curl":false,"configWritable":true,"jobsMissing":["autofix:gh"],"readonly":true,"providers":{"netlify":{"provider":"netlify","tokenOk":false},"vercel":{"tokenOk":true},"render":{"error":"no key"}}}'
fx="$(fixes_from "$dj")"
expect "fixes_from: problems and commands" "$(jq -c '[.[] | .command]' <<<"$fx")" \
  '["gh auth login","install curl","deploys autofix schedule on","deploys netlify set-key","deploys render set-key","deploys readonly off"]'
# A rejected Render key arrives as keyOk, a logged-out Vercel as keyOk too; no network must not ask for a new key.
hosts() { fixes_from "{\"jq\":true,\"githubCli\":true,\"githubLoggedIn\":true,\"perl\":true,\"curl\":true,\"configWritable\":true,\"providers\":$1}" | jq -r 'map(.command | split("   ")[0]) | join(",")'; }
expect "fixes_from: a key that is not accepted" "$(hosts '{"render":{"keyOk":false,"error":"HTTP 401 (the Render key is wrong or expired)"},"vercel":{"keyOk":false,"error":"Error: No existing credentials found"},"netlify":{"keyOk":true},"hook":{"keyOk":null}}')" "deploys render set-key,deploys vercel set-key"
expect "fixes_from: no network is no key problem" "$(hosts '{"render":{"keyOk":false,"error":"Render GET /owners?limit=1 -> HTTP 000 (no answer: network or timeout)"}}')" "deploys doctor"
expect "fixes_from: milliseconds are no status code" "$(hosts '{"render":{"keyOk":false,"error":"HTTP 000 (no answer: network or timeout): curl: (28) Connection timed out after 10403 milliseconds"}}')" "deploys doctor"
expect "fixes_from: offline, though the path names a token" "$(hosts '{"cloudflare":{"keyOk":false,"error":"Cloudflare GET /user/tokens/verify -> HTTP 000 (no answer: network or timeout): curl: (6)"}}')" "deploys doctor"
expect "fixes_from: not accepted without a word why (no key, or offline) asks for nothing" "$(hosts '{"cloudflare":{"keyOk":false},"amplify":{"keyOk":false}}')" ""
# --fix --yes: only chmod go-w and hooks install; a printed command is never evaluated.
fxd="$(mktemp -d)"; mkdir -p "$fxd/hooks.d"; : > "$fxd/hooks.d/pre-deploy-x"; : > "$fxd/elsewhere"; ln -s "$fxd/elsewhere" "$fxd/hooks.d/link"
chmod 700 "$fxd" "$fxd/hooks.d"; chmod 722 "$fxd/hooks.d/pre-deploy-x"; chmod 666 "$fxd/elsewhere"
pf="$(CONFIG_DIR="$fxd" fixes_perms)"
expect "fixes_perms: the writable script, no link" "$(jq -c '[.[].run.path | split("/") | last]' <<<"$pf")" '["pre-deploy-x"]'
after="$(CONFIG_DIR="$fxd" fixes_run "$(jq -c '. + [{problem:"other", command:"touch \($d)/ran", run:null}]' --arg d "$fxd" <<<"$pf")" 2>/dev/null)"
expect "fixes_run: chmod go-w done, nothing else run" "$(ls -l "$fxd/hooks.d/pre-deploy-x" | cut -c1-10):$(jq -c '[.[].done]' <<<"$after"):$([ -e "$fxd/ran" ] && echo ran)" "-rwx------:[true,null]:"
rm -rf "$fxd"
# The same through doctor itself, with a Vercel CLI and a curl that answer for the hosts.
printf '{"enabled":["vercel","render"]}' > "$DEPLOYS_CONFIG/providers.json"
printf '#!/bin/bash\necho "Error: The specified token is not valid." >&2\nexit 1\n' > "$tmp/bin/vercel"
printf '#!/bin/bash\ncat >/dev/null\nprintf %s\n' "'{\"message\":\"Unauthorized\"}\\n401'" > "$tmp/bin/curl"; chmod +x "$tmp/bin/vercel" "$tmp/bin/curl"
out="$(RENDER_API_KEY=made-up cli doctor --text 2>&1)"
expect "doctor --text: one FIX line per host with a rejected key" "$(grep -c '^FIX  render: .*-> deploys render set-key$' <<<"$out") $(grep -c '^FIX  vercel: .*-> deploys vercel set-key$' <<<"$out")" "1 1"
expect "doctor --fix: names the rejected Render key" "$(RENDER_API_KEY=made-up cli doctor --fix 2>&1 | grep -c 'deploys render set-key')" 1
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/vercel"
printf '#!/bin/bash\ncat >/dev/null\nprintf %s\n' "'[]\\n200'" > "$tmp/bin/curl"
out="$(RENDER_API_KEY=made-up cli doctor --text 2>&1)"
expect "doctor --text: ok lines for keys that work" "$(grep -c '^ok   render: the key works$' <<<"$out") $(grep -c '^ok   vercel: the key works$' <<<"$out")" "1 1"
rm -f "$tmp/bin/vercel" "$tmp/bin/curl" "$DEPLOYS_CONFIG/providers.json"
expect "fixes_from: a healthy machine has none" "$(fixes_from '{"jq":true,"githubCli":true,"githubLoggedIn":true,"perl":true,"curl":true,"configWritable":true,"jobsMissing":[],"readonly":false,"providers":{}}')" "[]"
expect "fixes_from: no gh means no login hint, only the install" "$(fixes_from '{"jq":true,"githubCli":false,"perl":true,"curl":true,"configWritable":true}' | jq -c 'map(.command)')" '["brew install gh"]'
expect "fixes_from: not JSON gives []" "$(fixes_from 'nope')" "[]"
fxl="$(mktemp -d)"; mkdir -p "$fxl/cfg" "$fxl/out"; : > "$fxl/out/f"; chmod 722 "$fxl/out/f"; ln -s "$fxl/out" "$fxl/cfg/hooks.d"
expect "fixes_perms: a linked hooks.d is not walked" "$(CONFIG_DIR="$fxl/cfg" fixes_perms)" "[]"
rm -rf "$fxl"
printf '%s\n' '{"platform":"Vercel","name":"web","deployId":"dpl_v"}' '{"platform":"Render","name":"web","deployId":"dep_r"}' > "$tmp/ids.jsonl"
expect "completion ids: a qualified name takes its platform only" "$(DEPLOYS_JOURNAL="$tmp/ids.jsonl" cli completion values ids vercel:web)" "dpl_v"
expect "fixes_window: no file" "$(fixes_window)" "[]"
echo '{"deny":[{"day":["fri"],"from":"25:00"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "fixes_window: lines that would not work" "$(fixes_window | jq 'length')" "2"
rm -f "$DEPLOYS_CONFIG/window.json"
expect "fixes_print: none" "$(echo '[]' | fixes_print)" "Nothing to fix."
expect "fixes_print: says nothing was run" "$(jq -c '.[0:1]' <<<"$fx" | fixes_print | head -n 1)" "Suggestions (shown only: nothing was run or changed):"
out="$(cli doctor --fix --json)"
expect "doctor --fix --json: changed is false and fixes is a list" "$(jq -c '[.changed, (.fixes | type)]' <<<"$out")" '[false,"array"]'
expect "doctor --fix: text" "$(cli doctor --fix | grep -c 'Nothing to fix\|Suggestions (shown only')" "1"
# Contents of every file, and a marker for the time: ls -lR shows minutes, so a write in the same minute went unseen.
cfg_sum() { find "$DEPLOYS_CONFIG" -type f | LC_ALL=C sort | while IFS= read -r f; do cksum < "$f" | sed "s|\$| $f|"; done; }
before="$(cfg_sum)"; touch "$tmp/doctor-fix-marker"
cli doctor --fix >/dev/null 2>&1; after="$(cfg_sum)"
expect "doctor --fix: writes nothing" "$after" "$before"
expect "doctor --fix: touches no file" "$(find "$DEPLOYS_CONFIG" -newer "$tmp/doctor-fix-marker" | head -3)" ""

# --- --json on the list commands that lacked it ---
expect "ignore --list --json: empty" "$(cli ignore --list --json)" "[]"
echo '["a","b"]' > "$DEPLOYS_CONFIG/ignored.json"
expect "ignore --list --json: the names" "$(cli ignore --list --json)" '["a","b"]'
expect "ignore --list: still one per line" "$(cli ignore --list | tr '\n' ' ')" "a b "
expect "team list --json: empty" "$(cli team list --json)" "[]"
printf 'me/one\nme/two\n' > "$DEPLOYS_CONFIG/team-repos"
expect "team list --json: the repos" "$(cli team list --json)" '["me/one","me/two"]'
expect "team list: still one per line" "$(cli team list | tr '\n' ' ')" "me/one me/two "
echo '{"fires":[{"at":1800000000,"project":"web","status":"fired","sha":"abcdef1234","pr":7,"mergedSha":"1234567890"}]}' > "$DEPLOYS_CONFIG/autofix.json"
grep -q 'AUTOFIX_STATE=' deploys && out="$(cli autofix list --json 2>&1)" || out='[]'
expect "autofix list --json: an array" "$(jq -c 'type' <<<"$out" 2>/dev/null)" '"array"'
out="$(cli scan list --json 2>&1)"; expect "scan list --json: an array" "$(jq -c 'type' <<<"$out" 2>/dev/null)" '"array"'

# --- completion knows the new commands in all three shells ---
for sh in bash zsh fish; do
  c="$(cli completion "$sh")"
  expect "completion $sh: names freeze" "$([ "$(grep -c freeze <<<"$c")" -ge 1 ] && echo yes)" "yes"
  expect "completion $sh: names digest" "$([ "$(grep -c digest <<<"$c")" -ge 1 ] && echo yes)" "yes"
  expect "completion $sh: freeze subcommands" "$(grep -c 'add import remove clear' <<<"$c")" "1"
  expect "completion $sh: doctor --fix" "$(grep -c -- '--fix' <<<"$c")" "1"
done

# --- helpers in lib/ that had no test of their own ---
printf 'HTTP/2 429\r\nRetry-After: 7\r\n\r\n' > "$tmp/h1"
expect "http_retry_after: seconds" "$(http_retry_after "$tmp/h1")" "7"
printf 'retry-after: 500\r\n' > "$tmp/h2"; expect "http_retry_after: more than a minute is given as it is (http_call gives up on it)" "$(http_retry_after "$tmp/h2")" "500"
printf 'Retry-After: Wed, 21 Oct 2026 07:28:00 GMT\r\n' > "$tmp/h3"; expect "http_retry_after: a date in the past is 0 seconds" "$(http_retry_after "$tmp/h3")" "0"
printf 'Retry-After: 3\r\nRetry-After: 9\r\n' > "$tmp/h4"; expect "http_retry_after: the last one counts" "$(http_retry_after "$tmp/h4")" "9"
expect "http_retry_after: no file" "$(http_retry_after "$tmp/none")" ""
expect "gitlab_enc: a group path" "$(gitlab_enc 'group/sub group/app')" "group%2Fsub%20group%2Fapp"
expect "gitlab_enc: a plain name" "$(gitlab_enc app)" "app"
expect "githost_cache_name: slashes and at-signs" "$(githost_cache_name 'me/app@main')" "me_app_main"
a="$(githost_cache_name 'me/a_b')"; b="$(githost_cache_name 'me/a/b')"
[ "$a" != "$b" ] && ok "githost_cache_name: two names that look alike stay apart" || fail "githost_cache_name: two names that look alike stay apart" "both [$a]"
mkdir -p "$tmp/repo/.git/hooks" "$tmp/repo2/.husky"
printf '#!/bin/sh\n# %s\n' "$HOOKS_MARK" > "$tmp/ours"; printf '#!/bin/sh\nexit 0\n' > "$tmp/theirs"
hooks_ours "$tmp/ours"; expect "hooks_ours: our wrapper" "$?" "0"
hooks_ours "$tmp/theirs"; expect "hooks_ours: someone else's hook" "$?" "1"
hooks_ours "$tmp/none"; expect "hooks_ours: no file" "$?" "1"
hooks_husky "$tmp/repo2" "$tmp/repo2/.git/hooks"; expect "hooks_husky: a .husky folder" "$?" "0"
hooks_husky "$tmp/repo" "$tmp/repo/.husky/_"; expect "hooks_husky: a hooks dir inside .husky" "$?" "0"
hooks_husky "$tmp/repo" "$tmp/repo/.git/hooks"; expect "hooks_husky: plain git" "$?" "1"
rm -f "$REPOS" "$TEAM_REPOS" "$TEAM_OVERRIDES"
echo '[{"org":"me","repo":"web"},{"org":"me"}]' > "$REPOS"; printf 'me/web\nother/api\nnot a repo\n' > "$TEAM_REPOS"
echo '{"projects":{"x":{"repo":"me/x"}}}' > "$TEAM_OVERRIDES"
expect "team_repo_list: merged, valid, once each" "$(team_repo_list extra/one me/web | tr '\n' ' ')" "extra/one me/web me/x other/api "
echo '{}' > "$REPOS"; rm -f "$TEAM_REPOS" "$TEAM_OVERRIDES"
expect "team_repo_list: none" "$(team_repo_list)" ""
rm -f "$PRICES"; expect "sv_rate: no price" "$(sv_rate vercel)" ""
echo '{"vercelUsdPerMinute":0.008}' > "$PRICES"
expect "sv_rate: from prices.json" "$(sv_rate vercel)" "0.008"
expect "sv_rate: the environment wins" "$(DEPLOYS_VERCEL_USD_PER_MIN=0.5 sv_rate vercel)" "0.5"
expect "sv_rate: another platform has none" "$(sv_rate render)" ""
expect "sv_rate: an unknown platform" "$(sv_rate netlify)" ""
rm -f "$RULES"; rules_on; expect "rules_on: no file" "$?" "1"
echo '{"rules":[{"name":"x","enabled":false}]}' > "$RULES"; rules_on; expect "rules_on: only disabled rules" "$?" "1"
echo '{"rules":[{"name":"x"}]}' > "$RULES"; rules_on; expect "rules_on: an enabled rule" "$?" "0"
echo '{"rules":"no"}' > "$RULES"; (rules_on) >/dev/null 2>&1; expect "rules_on: a file that cannot be read stops" "$?" "1"
rm -f "$RULES"

# --- freeze import: an ICS calendar becomes dates rules ---
ics="$tmp/cal.ics"
printf 'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261227\r\nSUMMARY:Holiday\r\n  freeze\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART:20261201T150000\r\nDTEND:20261201T170000\r\nSUMMARY:Launch\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART:20261202T230000Z\r\nDTEND:20261203T010000Z\r\nSUMMARY:Night\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20200101\r\nSUMMARY:Past\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART;VALUE=DATE:20261230\r\nRRULE:FREQ=YEARLY\r\nSUMMARY:Yearly\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n' > "$ics"
rm -f "$WINDOW"; echo '{"tz":"Europe/Berlin","deny":[]}' > "$WINDOW"
out="$(DEPLOYS_NOW="mon 10:00 2026-11-23" freeze_main import "$ics" 2>&1)"
expect "import: rules written, past and repeating events left out, a UTC event in the window's zone" "$(jq -c '[.deny[] | [(.dates|join(",")), (.from // ""), (.to // ""), (.reason // "")]]' "$WINDOW")" '[["2026-12-24,2026-12-25,2026-12-26","","","Holiday freeze"],["2026-12-01","15:00","17:00","Launch"],["2026-12-03","00:00","02:00","Night"]]'
expect "import: tz stays" "$(jq -r .tz "$WINDOW")" "Europe/Berlin"
expect "import: says what it skipped" "$(echo "$out" | grep -c 'repeating')" "1"
DEPLOYS_NOW="mon 10:00 2026-11-23" freeze_main import "$ics" >/dev/null 2>&1
expect "import: a second import adds nothing" "$(jq '.deny | length' "$WINDOW")" "3"
expect "import: a day of an imported rule is closed" "$(DEPLOYS_NOW="fri 10:00 2026-12-25" window_json | jq -r .denied)" "true"
expect "import: a timed rule closes only its hours" "$(DEPLOYS_NOW="tue 18:00 2026-12-01" window_json | jq -r .denied):$(DEPLOYS_NOW="tue 16:00 2026-12-01" window_json | jq -r .denied)" "false:true"
echo "no calendar" > "$tmp/bad.ics"
expect "import: not a calendar is refused, file unchanged" "$( (freeze_main import "$tmp/bad.ics") 2>&1 | grep -c 'no calendar'):$(jq '.deny | length' "$WINDOW")" "1:3"
expect "import: a missing file is refused" "$( (freeze_main import "$tmp/none.ics") 2>&1 | grep -c 'Usage\|not found')" "1"
freeze_main status 2>&1 | grep -q "2026-12-24" ; expect "status: shows dates" "$?" "0"
rm -f "$WINDOW"

# --- freeze import: an event that ends at midnight closes its own evening only ---
printf 'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:20261210T220000\r\nDTEND:20261211T000000\r\nSUMMARY:Late\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART:20261212T220000\r\nDTEND:20261213T020000\r\nSUMMARY:Overnight\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n' > "$tmp/mid.ics"
expect "ics: an end at midnight next day is the end of the day" "$(freeze_ics_rules "$(freeze_ics_events "$tmp/mid.ics")" 2026-11-23 | jq -c '[.[] | [(.dates|join(",")), .from, .to]]')" '[["2026-12-10","22:00","24:00"],["2026-12-12,2026-12-13",null,null]]'

# --- freeze import: an event in another zone (TZID) closes its own hours in the window's zone ---
printf 'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART;TZID=America/New_York:20271224T200000\r\nDTEND;TZID=America/New_York:20271224T230000\r\nSUMMARY:Launch NY\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nDTSTART;TZID=Europe/Berlin:20271223T100000\r\nDTEND;TZID=Europe/Berlin:20271223T120000\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n' > "$tmp/tz.ics"
expect "ics: TZID New York into Berlin, the window's own zone as is" "$(freeze_ics_rules "$(freeze_ics_localize "$(freeze_ics_events "$tmp/tz.ics")" Europe/Berlin)" 2026-11-23 | jq -c '[.[] | [(.dates|join(",")), .from, .to]]')" '[["2027-12-25","02:00","05:00"],["2027-12-23","10:00","12:00"]]'

# --- rules: per-project overrides tune a rule's numbers and can switch a rule off for one project ---
nowt="$(date +%s)"
rules_facts() { jq -nc --argjson t "$((nowt - 7200))" '[{platform:"vercel",name:"web",oldestPendingAt:$t,headAt:$t,pendingCommits:3,pendingPRs:1,files:null,ci:null,labels:null},
  {platform:"vercel",name:"docs",oldestPendingAt:$t,headAt:$t,pendingCommits:3,pendingPRs:1,files:null,ci:null,labels:null}]'; }
rm -f "$RULES"
chk() { rules_check_json '[]' | jq -c 'map([.project, .matched] | join(":")) | join(",")'; }
echo '{"rules":[{"name":"young","when":{"minAgeHours":4},"then":"deploy"}]}' > "$RULES"
expect "rules overrides: without them 2 h is too young" "$(chk)" '"vercel/web:false,vercel/docs:false"'
echo '{"rules":[{"name":"young","when":{"minAgeHours":4},"then":"deploy"}],"overrides":{"vercel/docs":{"minAgeHours":1}}}' > "$RULES"
expect "rules overrides: one project waits less" "$(chk)" '"vercel/web:false,vercel/docs:true"'
echo '{"rules":[{"name":"young","when":{"minAgeHours":1},"then":"deploy"}],"overrides":{"vercel/*":{"skip":["young"]},"vercel/docs":{"minAgeHours":9}}}' > "$RULES"
expect "rules overrides: skip switches a rule off, a number beats nothing it was not given" "$(chk)" '"vercel/web:false,vercel/docs:false"'
expect "rules overrides: and says so" "$(rules_check_json '[]' | jq -r '.[0].unmet[0]')" "the rule is switched off for vercel/web"
echo '{"rules":[{"name":"young","when":{"minAgeHours":1},"then":"deploy"}],"overrides":{"vercel/web":{"ciGreen":true,"minAgeHours":"x"}}}' > "$RULES"
expect "rules overrides: no new conditions; a number that is none is ignored" "$(chk)" '"vercel/web:true,vercel/docs:true"'
echo '{"rules":[{"name":"young","when":{"minAgeHours":1},"then":"deploy"}],"overrides":"nope"}' > "$RULES"
expect "rules overrides: a wrong shape is ignored" "$(chk)" '"vercel/web:true,vercel/docs:true"'
rm -f "$RULES"; unset -f rules_facts
. ./lib/rules.sh

# --- allow_covers, ad_lock, and the real ad_list_* (the guard tests below replace them) ---
rm -f "$ALLOW_FILE"
expect "allow: no file covers nothing" "$(allow_covers vercel web 1000 && echo yes || echo no)" "no"
echo '{"vercel:web":2000,"render:*":1500,"vercel:old":900}' > "$ALLOW_FILE"
expect "allow: the project's own allowance, still running" "$(allow_covers vercel web 1000 && echo yes || echo no)" "yes"
expect "allow: a running allowance ends at its time" "$(allow_covers vercel web 2000 && echo yes || echo no)" "no"
expect "allow: the platform wildcard covers every project of it" "$(allow_covers render api 1000 && echo yes || echo no)" "yes"
expect "allow: one platform's wildcard is not another's" "$(allow_covers vercel api 1000 && echo yes || echo no)" "no"
expect "allow: an expired allowance covers nothing" "$(allow_covers vercel old 1000 && echo yes || echo no)" "no"
echo '{"*":1500}' > "$ALLOW_FILE"
expect "allow: * covers everything" "$(allow_covers netlify site 1000 && echo yes || echo no)" "yes"
echo '["vercel:web"]' > "$ALLOW_FILE"
expect "allow: a file of the wrong shape covers nothing" "$(allow_covers vercel web 1000 && echo yes || echo no)" "no"
echo 'not json' > "$ALLOW_FILE"
expect "allow: a broken file covers nothing" "$(allow_covers vercel web 1000 && echo yes || echo no)" "no"
expect "allow: a broken file lists nothing" "$(allow_list | jq -c .)" "[]"
rm -f "$ALLOW_FILE"
adl="$CONFIG_DIR/locks/autodeploy"; rm -rf "$adl"
expect "ad_lock: taken" "$(ad_lock && [ -d "$adl" ] && echo held)" "held"
expect "ad_lock: a fresh lock is waited for, never stolen (sleep is a stand-in)" \
  "$(sleep() { :; }; ad_lock 2>&1; echo "rc=$?")" "$(printf 'Another auto-deploy change is running (lock %s)\nrc=1' "$adl")"
touch -t 202001010000 "$adl"
expect "ad_lock: a holder that died long ago is taken over" "$(ad_lock && [ -d "$adl" ] && echo held)" "held"
ad_unlock
expect "ad_unlock: gone" "$([ -e "$adl" ] && echo left || echo gone)" "gone"
expect "ad_unlock: twice is no error" "$(ad_unlock; echo "rc=$?")" "rc=0"
expect "ad_list_vercel: auto is on where a git link is" \
  "$(vercel_projects() { echo '[{"name":"web","link":{"type":"github"}},{"name":"docs","link":null}]'; }; ad_list_vercel | jq -c '[.[] | [.name, .id, .auto]]')" \
  '[["web","web",true],["docs","docs",false]]'
expect "ad_list_render: auto is on unless the trigger is off" \
  "$(render_services() { echo '[{"name":"api","id":"srv-1","autoDeployTrigger":"commit"},{"name":"jobs","id":"srv-2","autoDeployTrigger":"off"},{"name":"old","id":"srv-3","autoDeploy":"yes"}]'; }; ad_list_render | jq -c '[.[] | [.name, .id, .auto]]')" \
  '[["api","srv-1",true],["jobs","srv-2",false],["old","srv-3",true]]'
expect "ad_list_any: the contract list, id falls back to the name, auto only when true" \
  "$(extra_json() { echo '[{"name":"a","id":"x-1","auto":true},{"name":"b","auto":"yes"}]'; }; ad_list_any extra | jq -c '[.[] | [.name, .id, .auto]]')" \
  '[["a","x-1",true],["b","b",false]]'
expect "ad_list: a provider without its own lister uses the contract list" \
  "$(extra_json() { echo '[{"name":"a","auto":true}]'; }; ad_list extra | jq -c '[.[].auto]')" "[true]"

# --- ad_off and ad_on: which switch each platform gets, and the read-back after "off" ---
ado() {  # ado <ad_off|ad_on> <platform> <name> <id>: the switches are stand-ins that log; then "rc=<status>"
  (
    vercel_off_one() { echo "vercel_off_one $*"; }
    render_off_one() { echo "render_off_one $*"; }
    vercel_on_one() { echo "vercel_on_one $*"; }
    render_on_one() { echo "render_on_one $*"; }
    extra_off() { echo "extra_off $*"; }
    extra_on() { echo "extra_on $*"; }
    extra_json() { echo "${EXTRA_LIST:-[]}"; }
    meta_str() { echo "Extra"; }
    ad_list_vercel() { echo '[{"name":"web","id":"web","auto":false}]'; }
    ad_list_render() { echo '[{"name":"api","id":"srv-1","auto":false}]'; }
    "$@"
  ) 2>&1; echo "rc=$?"
}
expect "ad_off: Vercel by name" "$(ado ad_off vercel web prj_1 | tr '\n' ' ')" "vercel_off_one web rc=0 "
expect "ad_off: Render by id, then name" "$(ado ad_off render api srv-1 | tr '\n' ' ')" "render_off_one srv-1 api rc=0 "
EXTRA_LIST='[{"name":"site","id":"x-1","auto":false}]'
expect "ad_off: another provider by id, read back as off" "$(ado ad_off extra site x-1 | tr '\n' ' ')" "extra_off x-1 rc=0 "
EXTRA_LIST='[{"name":"site","id":"x-1","auto":true}]'
expect "ad_off: still on after the switch (a step by hand left) is an error" \
  "$(ado ad_off extra site x-1 | grep -c 'auto-deploy of site is still on'):$(ado ad_off extra site x-1 | tail -n 1)" "1:rc=1"
EXTRA_LIST='[{"name":"site","auto":true}]'
expect "ad_off: the read-back finds it by name too" "$(ado ad_off extra site x-1 | tail -n 1)" "rc=1"
unset EXTRA_LIST
expect "ad_on: Vercel by name" "$(ado ad_on vercel web prj_1 | tr '\n' ' ')" "vercel_on_one web rc=0 "
expect "ad_on: Render by id, then name" "$(ado ad_on render api srv-1 | tr '\n' ' ')" "render_on_one srv-1 api rc=0 "
expect "ad_on: another provider with its own switch" "$(ado ad_on extra site x-1 | tr '\n' ' ')" "extra_on x-1 rc=0 "
expect "ad_on: a provider without a switch says so" "$(ado ad_on nowhere site x-1 | grep -c 'cannot turn auto-deploy on again from here')" "1"

# --- cost_day, open_prs_of, default_branch_of: the readers behind costs, prs and the branch (stand-ins, no network) ---
cd_out="$tmp/costday"; mkdir -p "$cd_out"
expect "cost_day: build and total of one day, per project" \
  "$(vercel_cli() { printf '%s\n' '{"BilledCost":1.5,"ServiceCategory":"Build & Deploy","ServiceName":"Build Minutes","Tags":{"ProjectName":"web"}}' \
       '{"BilledCost":0.5,"ServiceCategory":"Compute","ServiceName":"Build Cache","Tags":{"ProjectName":"web"}}' \
       '{"BilledCost":2,"ServiceCategory":"Networking","ServiceName":"Bandwidth","Tags":{}}'; }
     cost_day 2026-03-01 2026-03-02 "" "$cd_out"; jq -c '[.day, .total, .build, .projects, (.services | map([.name, .cost]))]' "$cd_out/2026-03-01.json")" \
  '["2026-03-01",4,2,[{"name":"web","build":2}],[["Bandwidth",2],["Build Cache",0.5],["Build Minutes",1.5]]]'
expect "cost_day: the team goes into the request" \
  "$(vercel_cli() { echo "$*" > "$tmp/costday.args"; echo '{}'; }; cost_day 2026-03-01 2026-03-02 team_1 "$cd_out"; grep -c 'billing/charges?from=2026-03-01T00:00:00.000Z&to=2026-03-02T00:00:00.000Z&teamId=team_1' "$tmp/costday.args")" "1"
rm -f "${cd_out:?}"/*
expect "cost_day: a day that cannot be read writes nothing (missing, not \$0)" \
  "$(vercel_cli() { return 1; }; cost_day 2026-03-03 2026-03-04 "" "$cd_out"; ls "$cd_out" | wc -l | tr -d ' ')" "0"
rm -f "${cd_out:?}"/* "$tmp/costrange.args"
expect "cost_days: one request for the whole range, each day its own file, a day without charges is 0" \
  "$(vercel_cli() { echo "$*" >> "$tmp/costrange.args"; printf '%s\n' '{"BilledCost":1,"ServiceName":"Functions","ChargePeriodStart":"2026-03-01T08:00:00.000Z"}' \
       '{"BilledCost":2,"ServiceName":"Functions","ChargePeriodStart":"2026-03-03T08:00:00.000Z"}'; }
     printf '%s\n' '2026-03-01 2026-03-02' '2026-03-02 2026-03-03' '2026-03-03 2026-03-04' | cost_days "" "$cd_out"
     printf '%s|' "$(wc -l < "$tmp/costrange.args" | tr -d ' ')" "$(grep -c 'from=2026-03-01T00:00:00.000Z&to=2026-03-04T' "$tmp/costrange.args")"; cat "$cd_out"/*.json | jq -sc 'map([.day, .total])')" \
  '1|1|[["2026-03-01",1],["2026-03-02",0],["2026-03-03",2]]'
rm -f "${cd_out:?}"/*
expect "cost_days: a range that cannot be read is asked day by day; the unreadable day is missing" \
  "$(vercel_cli() { case "$*" in *to=2026-03-03*) return 1 ;; *) echo '{"BilledCost":5,"ServiceName":"Functions"}' ;; esac; }
     export -f vercel_cli
     printf '%s\n' '2026-03-01 2026-03-02' '2026-03-02 2026-03-03' | cost_days "" "$cd_out"; cat "$cd_out"/*.json | jq -sc 'map([.day, .total])')" \
  '[["2026-03-01",5]]'
expect "cost_day_pairs: the last complete days, oldest first" \
  "$(DEPLOYS_TESTING=1 DEPLOYS_TEST_TODAY=2026-03-02 cost_day_pairs 3 | tr '\n' ';')" '2026-02-27 2026-02-28;2026-02-28 2026-03-01;2026-03-01 2026-03-02;'
op_out="$tmp/openprs"; mkdir -p "$op_out"
expect "open_prs_of: counts, drafts, bots" \
  "$(gh() { echo '[{"draft":true,"user":{"type":"User"}},{"draft":false,"user":{"type":"Bot"}},{"draft":false,"user":{"type":"User"}}]'; }
     open_prs_of acme/web "$op_out"; git_merge "$op_out" "$OPENS_JQ" | jq -c '{key: "acme/web", value: .["acme/web"]}')" \
  '{"key":"acme/web","value":{"all":3,"partial":false,"drafts":1,"bots":1}}'
expect "open_prs_of: 100 or more is marked partial" \
  "$(gh() { jq -nc '[range(100) | {draft:false, user:{type:"User"}}]'; }; open_prs_of acme/big "$op_out"; git_merge "$op_out" "$OPENS_JQ" | jq -c '.["acme/big"] | [.all, .partial]')" '[100,true]'
expect "open_prs_of: gh failing records no count (not 0 open)" \
  "$(gh() { return 1; }; open_prs_of acme/none "$op_out"; git_merge "$op_out" "$OPENS_JQ" | jq -c '.["acme/none"] | [.all, (.error != null)]')" '[null,true]'
expect "default_branch_of: GitHub's default branch" \
  "$(githost_of() { echo github; }; gh() { echo "$*" > "$tmp/db.args"; echo trunk; }; default_branch_of acme/web; grep -c '^api --cache 1h repos/acme/web --jq' "$tmp/db.args")" "$(printf 'trunk\n1')"
expect "default_branch_of: gh failing is nothing, no error" "$(githost_of() { echo github; }; gh() { return 1; }; default_branch_of acme/web; echo "rc=$?")" "rc=0"
expect "default_branch_of: GitLab asks its own reader" "$(githost_of() { echo gitlab; }; gitlab_default_branch() { echo "gl:$1"; }; default_branch_of group/app)" "gl:group/app"
expect "default_branch_of: another host is nothing" "$(githost_of() { echo other; }; default_branch_of x/y)" ""

# --- ai_excerpt, ai_row, ai_project: what `deploys ai` reads before it asks ---
# The first real error with 10 lines before it and 70 after; "0 errors", warnings and a missed
# cache are not the error. Without an error, the last 80 lines.
xl="$tmp/ai-log"
{ for i in $(seq 1 30); do echo "line $i"; done; echo "Found 0 errors"; echo "warn: build failed before, retrying"
  echo "cache not found, building"; for i in $(seq 34 40); do echo "line $i"; done
  echo "npm ERR! build failed"; for i in $(seq 42 200); do echo "line $i"; done; } > "$xl"
ax="$(ai_excerpt < "$xl")"
expect "ai_excerpt: starts 10 lines before the first real error" "$(printf '%s\n' "$ax" | head -n 1)" "Found 0 errors"
expect "ai_excerpt: 81 lines around the error" "$(printf '%s\n' "$ax" | wc -l | tr -d ' ')" "81"
expect "ai_excerpt: the error is line 11" "$(printf '%s\n' "$ax" | sed -n 11p)" "npm ERR! build failed"
expect "ai_excerpt: no error, the last 80 lines" "$(seq 1 200 | ai_excerpt | head -n 1),$(seq 1 200 | ai_excerpt | wc -l | tr -d ' ')" "121,80"
expect "ai_excerpt: a short log whole" "$(printf 'a\nError: x\nb\n' | ai_excerpt | tr '\n' ,)" "a,Error: x,b,"

# ai_row asks the platform's list for the one project and keeps only its row; ai_project adds the
# commit details. The CLI they call is a stand-in that records how it was asked.
mkdir -p "$tmp/ai"
cat > "$tmp/ai/deploys" <<'SH'
#!/bin/bash
case "$1" in
  details) echo "{\"args\":\"$2 $3 $4\"}";;
  *) echo "$* only=$DEPLOYS_ONLY id=$DEPLOYS_ONLY_ID" >> "$AI_CALLS"
     echo '[{"name":"other","id":"p0"},{"name":"web","id":"p1","repo":"me/web","lastSha":"abc","ref":"main"},{"name":"web","id":"p9"},{"name":"bare","id":"p5","platform":"vercel"}]';;
esac
SH
chmod +x "$tmp/ai/deploys"
export AI_CALLS="$tmp/ai/calls"
ar() { ( export SELF="$tmp/ai/deploys"
  lookup() { case "$1" in web|vercel:web) printf 'vercel\tp1\n';; bare) printf 'vercel\tp5\n';; nore) printf 'render\tsrv-2\n';; *) die "$1 not found";; esac; }
  "$@" ); }
: > "$AI_CALLS"
expect "ai_row: the first matching row, with its platform" "$(ar ai_row web | jq -c '[.id,.platform]')" '["p1","vercel"]'
expect "ai_row: asks only for that project" "$(cat "$AI_CALLS")" "vercel json only=web id=p1"
: > "$AI_CALLS"
expect "ai_row: p:name finds the bare name" "$(ar ai_row vercel:web | jq -r .id)" "p1"
expect "ai_row: p:name asks for the bare name" "$(cat "$AI_CALLS")" "vercel json only=web id=p1"
expect "ai_row: a name the list lacks gives nothing" "$(ar ai_row nore)" ""
ar ai_row '../x' >/dev/null 2>&1; expect "ai_row: a bad name stops" "$?" "1"
expect "ai_project: the row and the commit details" "$(ar ai_project web | jq -c '[.row.id,.d.args]')" '["p1","me/web abc main"]'
expect "ai_project: not found" "$(ar ai_project nore 2>&1 >/dev/null | grep -c 'nore not found')" "1"
expect "ai_project: no repo" "$(ar ai_project bare 2>&1 >/dev/null | grep -c 'bare has no known repo')" "1"

# --- ck_osv, ck_gitleaks, ck_semgrep: what a checker's exit code and output become ---
# The checkers are stand-ins that print CK_OUT and exit CK_RC, and record how they were called.
mkdir -p "$tmp/ckbin" "$tmp/ckrepo"
for b in osv-scanner gitleaks semgrep; do
  printf '#!/bin/bash\necho "$(basename "$0") $*" >> "$CK_ARGS"\nprintf %%s "$CK_OUT"\nexit "${CK_RC:-0}"\n' > "$tmp/ckbin/$b"
  chmod +x "$tmp/ckbin/$b"
done
export CK_ARGS="$tmp/ckbin/args"
ckr() { ( export PATH="$tmp/ckbin:$PATH" CK_OUT="$1" CK_RC="$2"; shift 2; "$@" "$tmp/ckrepo" ) | jq -c "${CKQ:-.}"; }
osv1='{"results":[{"source":{"path":"'"$tmp"'/ckrepo/package-lock.json"},"packages":[{"package":{"name":"left-pad","version":"1.0.0","ecosystem":"npm"},"vulnerabilities":[{"id":"GHSA-0000-0000-0000"}]}]}]}'
expect "ck_osv: exit 1 with findings is found, the path relative" "$(CKQ='[.status,.count,.items[0].file,.items[0].ids[0]]' ckr "$osv1" 1 ck_osv)" '["found",1,"package-lock.json","GHSA-0000-0000-0000"]'
expect "ck_osv: exit 0 and no results is clean" "$(CKQ='[.status,.count]' ckr '{"results":[]}' 0 ck_osv)" '["clean",0]'
expect "ck_osv: another exit code is an error" "$(CKQ='[.status,.error]' ckr '' 127 ck_osv)" '["error","osv-scanner exited 127"]'
expect "ck_osv: output that is not JSON is an error" "$(CKQ='[.status,.error]' ckr 'Scanning…' 0 ck_osv)" '["error","osv-scanner: unreadable output"]'
gl='[{"RuleID":"generic-api-key","File":"a.env","StartLine":3,"Commit":"abcdef0123","Secret":"REDACTED"},{"RuleID":"generic-api-key","File":"a.env","StartLine":3,"Commit":"abcdef0123","Secret":"REDACTED"}]'
: > "$CK_ARGS"
expect "ck_gitleaks: exit 2 is found, the same finding once, a keyed hash and no secret field" "$(CKQ='[.status,.count,(.items[0]|del(.key)),(.items[0].key|test("^[0-9a-f]{16}$"))]' ckr "$gl" 2 ck_gitleaks)" '["found",1,{"rule":"generic-api-key","file":"a.env","line":3,"commit":"abcdef0","inHead":true},true]'
expect "ck_gitleaks: asked to redact" "$(grep -c -- '--redact' "$CK_ARGS")" "1"
expect "ck_gitleaks: exit 0 with no output is clean" "$(CKQ='[.status,.count]' ckr '' 0 ck_gitleaks)" '["clean",0]'
expect "ck_gitleaks: exit 1 is an error" "$(CKQ='[.status,.error]' ckr '' 1 ck_gitleaks)" '["error","gitleaks exited 1"]'
expect "ck_gitleaks: output that is not JSON is an error" "$(CKQ='.error' ckr 'oops' 2 ck_gitleaks)" '"gitleaks: unreadable output"'
sg='{"results":[{"check_id":"js.lang.eval","path":"app.js","start":{"line":9},"extra":{"severity":"ERROR","message":"eval"}},{"check_id":"generic.secrets.api-key","path":"cfg.js","start":{"line":2},"extra":{"severity":"WARNING","message":"key"}}]}'
expect "ck_semgrep: code findings counted, secret rules apart" "$(CKQ='[.status,.count,.items[0].rule,.secrets]' ckr "$sg" 0 ck_semgrep)" '["found",1,"js.lang.eval",[{"rule":"generic.secrets.api-key","file":"cfg.js","line":2}]]'
expect "ck_semgrep: no results is clean" "$(CKQ='[.status,.count,.secrets]' ckr '{"results":[]}' 0 ck_semgrep)" '["clean",0,[]]'
expect "ck_semgrep: no JSON is an error with the exit code" "$(CKQ='[.status,.error]' ckr '' 2 ck_semgrep)" '["error","semgrep exited 2"]'
# Not installed: "missing", and ck_tools says which are there.
expect "ck_*: a checker that is not installed is missing" "$( (ck_has() { return 1; }; ck_osv x; ck_gitleaks x; ck_semgrep x) | jq -r .status | sort -u)" "missing"
expect "ck_tools: which checkers are there" "$( (ck_has() { [ "$1" != gitleaks ]; }; ck_tools) )" '{"osv":true,"gitleaks":false,"semgrep":true}'

# --- platform_of: only the provider, lookup's message when none has the name ---
expect "platform_of: the provider of a name" "$( (lookup() { printf 'render\tsrv-1\n'; }; platform_of api) )" "render"
expect "platform_of: an unknown name stops with lookup's code" "$( (lookup() { echo 'No project named "x"' >&2; return 1; }; platform_of x; echo "went on") 2>/dev/null; echo "rc=$?")" "rc=1"

# --- guard: the notification and the record say why ---
ad_platforms() { printf 'vercel\nrender\n'; }
ad_list_vercel() { echo "$VLIST"; }
ad_list_render() { echo "$RLIST"; }
ad_off() { [ "$2" = "$GFAIL" ] && { echo "Error: Vercel: could not disconnect $2 with token sk_live_abcdef0123456789" >&2; exit 1; }; echo "$1: $2 no longer deploys on push"; }
GN="$tmp/guard-notes"; af_notify() { echo "$1" >> "$GN"; }
GFAIL=""; gnow="$(date +%s)"
VLIST='[{"name":"web","id":"web","auto":true},{"name":"blog","id":"blog","auto":true}]'; RLIST='[{"name":"api","id":"srv-1","auto":true}]'
rm -f "$GUARD_STATE" "$ALLOW_FILE" "$GN"; : > "$GN"
jq -n --argjson t "$gnow" '{"vercel:web":($t-60)}' > "$ALLOW_FILE"
guard_main "" >/dev/null 2>&1; : > "$GN"   # the first run is a dry run
jq -n --argjson t "$gnow" '{"vercel:web":($t-60)}' > "$ALLOW_FILE"
guard_main "" >/dev/null 2>&1
expect "guard reason: an ended allowance and a plain switch-on are told apart" \
  "$(jq -c '[.lastActions[] | [.project, .reason]]' "$GUARD_STATE")" \
  '[["web","its allowance ended"],["blog","auto-deploy was on and no allowance covers it"],["api","auto-deploy was on and no allowance covers it"]]'
expect "guard reason: the notification carries them" "$(grep -c 'vercel web (its allowance ended), vercel blog (auto-deploy was on and no allowance covers it)' "$GN")" "1"
VLIST='[{"name":"web","id":"web","auto":true}]'; RLIST='[]'; GFAIL=web; : > "$GN"; rm -f "$ALLOW_FILE"
guard_main "" >/dev/null 2>&1
expect "guard reason: a failure names the error, without a secret" "$(grep -c 'could not check or switch vercel web (Vercel: could not disconnect web' "$GN"):$(grep -c 'sk_live' "$GN")" "1:0"
# guard report: the history counts real "off" actions only, per project and reason.
GUARD_HISTORY="$tmp/guard-history.json"; rm -f "$GUARD_HISTORY"
GUARD_ACTIONS="$(jq -nc --argjson t "$gnow" '[{at:$t,platform:"vercel",project:"web",action:"off",reason:"its allowance ended"},{at:$t,platform:"vercel",project:"blog",action:"wouldOff",reason:"x"},{at:$t,platform:"vercel",project:"web",action:"failed",error:"x"}]')"
guard_history_add
GUARD_ACTIONS="$(jq -nc --argjson t "$gnow" '[{at:$t,platform:"vercel",project:"web",action:"off",reason:"auto-deploy was on and no allowance covers it"}]')"
: "$GUARD_ACTIONS"  # read by lib/guardreport.sh
guard_history_add
jq -nc --argjson t "$((gnow - 40 * 86400))" '{at:$t,platform:"render",project:"old",action:"off",reason:null}' | jq -sc --slurpfile h "$GUARD_HISTORY" '$h[0] + .' > "$tmp/gh2" && mv "$tmp/gh2" "$GUARD_HISTORY"
expect "guard report: only real switch-offs, per project" "$(guard_report_json 7 "$gnow" | jq -c '[.interventions, (.projects | map([.project, .count]))]')" '[2,[["web",2]]]'
expect "guard report: a longer window sees the older one too" "$(guard_report_json 60 "$gnow" | jq -c .interventions)" "3"
expect "guard report: the text names the project and says no cost is counted" "$(guard_report_json 7 "$gnow" | guard_report_print | grep -c "stepped in 2 times\|  web  2x\|cost is not counted")" "3"
expect "guard report: nothing to report says so" "$(rm -f "$GUARD_HISTORY"; guard_report_json 7 "$gnow" | guard_report_print)" "The guard did not have to step in during the last 7 days."
rm -f "$GUARD_STATE" "$ALLOW_FILE"; unset -f ad_platforms ad_list_vercel ad_list_render ad_off af_notify; unset GFAIL
. ./deploys 2>/dev/null || true

echo
[ "$fails" = 0 ] && echo "All round 12 CLI tests passed." || { echo "$fails failed."; exit 1; }
