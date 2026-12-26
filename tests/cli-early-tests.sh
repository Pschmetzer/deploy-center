#!/bin/bash
# The early idea lists (IDEEN-9, IDEEN-13, IDEEN-14): project-budget, share, quiet-hours, deploy-diff, double-builds and
# scripts/import-strings.py. Made-up projects, a journal written here; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
d() { bash ./deploys "$@"; }
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

# project-budget: the rows from a forecast, without billing
f='{"spentUsd":20,"projects":[{"platform":"vercel","name":"shop","deploys":12,"estimateUsd":15},{"platform":"render","name":"api","deploys":3,"estimateUsd":null}]}'
c='{"projects":{"shop":{"monthlyUsd":10},"api":{"monthlyUsd":5},"docs":{"monthlyUsd":4}}}'
expect "project-budget: over, unknown for Render, 0 for no deploys" "$(lib pbudget_rows "$c" "$f" 80 | jq -c 'map([.project, .warning, .projectedUsd])')" '[["shop","over",15],["api",null,null],["docs",null,0]]'
expect "project-budget: near at the warn percent" "$(lib pbudget_rows '{"projects":{"shop":{"monthlyUsd":16}}}' "$f" 80 | jq -r '.[0].warning')" "near"
expect "project-budget: one line for a whole group" "$(lib pbudget_rows '{"projects":{"group:acme":{"monthlyUsd":15}}}' "$f" 80 '{"acme":["vercel:Shop","docs"]}' | jq -c '.[0] | [.project, .deploys, .projectedUsd, .warning]')" '["group:acme",12,15,"near"]'
expect "project-budget set" "$(d project-budget set shop 12.50 | head -c 22)" "Project budget of shop"
expect "project-budget set: refuses a bad amount" "$(d project-budget set shop -3 >/dev/null 2>&1; echo $?)" "2"
expect "project-budget: stored" "$(jq -c . "$DEPLOYS_CONFIG/project-budgets.json")" '{"projects":{"shop":{"monthlyUsd":12.5}}}'
d project-budget off shop >/dev/null
expect "project-budget off" "$(jq -c '.projects' "$DEPLOYS_CONFIG/project-budgets.json")" '{}'
echo '{oops' > "$DEPLOYS_CONFIG/project-budgets.json"
expect "project-budget: a damaged file is not overwritten" "$(d project-budget set shop 5 >/dev/null 2>&1; echo "$?:$(cat "$DEPLOYS_CONFIG/project-budgets.json")")" "1:{oops"
rm -f "$DEPLOYS_CONFIG/project-budgets.json"
expect "project-budget: none set" "$(d project-budget | head -c 17)" "No project budget"

# share: names masked by --demo, the same alias in both lists
s="$(lib share_from '{"projects":[{"name":"shop","sinceHours":3}]}' '[{"name":"api","pendingCommits":1},{"name":"shop","pendingCommits":4}]' '[]' true 1765000000)"
expect "share --demo: made-up names" "$(jq -c '[.failing[].name, .waiting[].name]' <<<"$s")" '["project-2","project-1","project-2"]'
has "share: Markdown" "$(lib share_print <<<"$s")" '- Red (1): `project-2` (3 h)'
has "share: commits" "$(lib share_print <<<"$s")" '`project-1` (1 commit)'
expect "share --project" "$(lib share_from '{"projects":[{"name":"shop"}]}' '[{"name":"api"}]' '["api"]' false 1765000000 | jq -c '[.failing, .waiting[].name]')" '[[],"api"]'
has "share --offline" "$(d share --offline)" "Waiting: not read (--offline)"

# quiet-hours: deploys only 09-16 on 40 half-days
now=$(date +%s)
: > "$DEPLOYS_JOURNAL"
for i in $(seq 0 39); do
  t=$(( (now - i * 43200) / 86400 * 86400 + (9 + i % 8) * 3600 ))
  [ "$t" -le "$now" ] || continue
  printf '{"at":"%s","platform":"vercel","name":"web","result":"live"}\n' "$(jq -nr --argjson t "$t" '$t | todate')" >> "$DEPLOYS_JOURNAL"
done
q="$(d quiet-hours --json)"
expect "quiet-hours: enough history" "$(jq -r '.enough' <<<"$q")" "true"
expect "quiet-hours: nights are quiet every day" "$(jq -r '[.runs[] | select(.from == "00:00") | .days[]] | unique | length' <<<"$q")" "7"
has "quiet-hours: freeze lines" "$(d quiet-hours)" "deploys freeze add "
expect "quiet-hours: too little history" "$(DEPLOYS_JOURNAL=/dev/null d quiet-hours --json | jq -c '[.enough, .runs]')" '[false,[]]'

# deploy-diff and double-builds
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"aaaaaaa1","repo":"example/web"}' \
  '{"at":"2026-12-10T10:05:00Z","platform":"render","name":"web-old","result":"live","sha":"aaaaaaa1","repo":"example/web"}' \
  '{"at":"2026-12-11T12:30:00Z","platform":"vercel","name":"web","result":"live","sha":"bbbbbbb2","repo":"example/web"}' > "$DEPLOYS_JOURNAL"
o="$(d deploy-diff web --offline --json)"
expect "deploy-diff: 2 against 1, hours" "$(jq -c '[.a.sha, .b.sha, .hours]' <<<"$o")" '["aaaaaaa1","bbbbbbb2",26.5]'
expect "deploy-diff: a commit prefix" "$(d deploy-diff web bbbb aaaa --offline --json | jq -c '[.a.n, .b.n]')" '[1,2]'
expect "deploy-diff: no such deploy" "$(d deploy-diff web 9 --offline >/dev/null 2>&1; echo $?)" "1"
v="$(lib deploy_diff_view '{"n":2,"at":"2026-12-10T10:00:00Z","sha":"a"}' '{"n":1,"at":"2026-12-10T11:00:00Z","sha":"b"}' '{"status":"ahead","commits":[{"sha":"cccccccc","commit":{"message":"Add table\nbody"}}],"files":[{"filename":"db/migrations/001_add.sql"},{"filename":"package-lock.json"},{"filename":"src/a.ts"}]}')"
expect "deploy-diff: migrations and lockfiles named" "$(jq -c '[.commits[0].title, .migrations, .lockfiles, (.files | length)]' <<<"$v")" '["Add table",["db/migrations/001_add.sql"],["package-lock.json"],3]'
has "deploy-diff: printed" "$(lib deploy_diff_print <<<"$v")" "Migrations: db/migrations/001_add.sql"
has "deploy-diff: markdown" "$(lib deploy_diff_markdown <<<"$v")" '  - `db/migrations/001_add.sql`'
has "deploy-diff --markdown" "$(d deploy-diff web --offline --markdown)" '### Deploy #2 `aaaaaaa` → #1 `bbbbbbb`'
o="$(DEPLOYS_JOURNAL="$DEPLOYS_JOURNAL" d double-builds --days 36500 --json)"; rc=$?
expect "double-builds: one commit on two platforms, exit 1" "$rc:$(jq -c '[.groups[0].sha, .groups[0].platforms]' <<<"$o")" '1:["aaaaaaa",["render","vercel"]]'

# import-strings.py: only where the English still matches; interpolations kept
mkdir -p "$tmp/repo/scripts" "$tmp/repo/app"
cp scripts/import-strings.py scripts/swiftstrings.py "$tmp/repo/scripts/"
printf '%s\n' 'let a = L("Open", "Öffnen")' 'let b = L("\(n) left", "\(n) übrig")' 'let c = L("Say \"hi\"", "Sag hallo")' > "$tmp/repo/app/X.swift"
printf 'file\tline\tEnglish\tDeutsch\napp/X.swift\t1\tOpen\tAufmachen\napp/X.swift\t2\t\\(n) left\tnoch \\(n)\napp/X.swift\t3\tSay "hi"\tSag "hallo"\napp/X.swift\t9\tGone\tWeg\n' > "$tmp/s.tsv"
out="$(python3 -I "$tmp/repo/scripts/import-strings.py" "$tmp/s.tsv")"; rc=$?
expect "import-strings: dry run writes nothing, exit 1 for the stale row" "$rc:$(grep -c Öffnen "$tmp/repo/app/X.swift")" "1:1"
has "import-strings: names the stale row" "$out" "not there any more"
python3 -I "$tmp/repo/scripts/import-strings.py" "$tmp/s.tsv" --write >/dev/null
expect "import-strings --write" "$(cat "$tmp/repo/app/X.swift")" "$(printf '%s\n' 'let a = L("Open", "Aufmachen")' 'let b = L("\(n) left", "noch \(n)")' 'let c = L("Say \"hi\"", "Sag \"hallo\"")')"
printf 'file\tline\tEnglish\tDeutsch\napp/X.swift\t2\t\\(n) left\tnoch \\(m)\n' > "$tmp/bad.tsv"
expect "import-strings: other interpolations are refused" "$(python3 -I "$tmp/repo/scripts/import-strings.py" "$tmp/bad.tsv" --write | grep -c refused):$(grep -c 'noch \\(n)' "$tmp/repo/app/X.swift")" "1:1"

# completion install: only shows without --yes, adds once
expect "completion install: shows only" "$(SHELL=/bin/bash d completion install | head -n 1)" "Would add to $HOME/.bashrc:"
expect "completion install: no file without --yes" "$([ -e "$HOME/.bashrc" ] && echo there || echo none)" "none"
d completion install bash --yes >/dev/null; d completion install bash --yes >/dev/null
expect "completion install --yes: one line, once" "$(grep -c 'deploys completion bash' "$HOME/.bashrc")" "1"

# issue-report: no home path, no key
mkdir -p "$tmp/fake"; printf '#!/bin/sh\necho "token vcp_abcdefghijklmnopqrstuvwx1234 in %s/x"\n' "$HOME" > "$tmp/fake/uname"; chmod +x "$tmp/fake/uname"
r="$(PATH="$tmp/fake:$PATH" d issue-report)"
has "issue-report: Markdown" "$r" "### Deploy Center"
expect "issue-report: the home folder is ~" "$(grep -c "$HOME" <<<"$r")" "0"
expect "issue-report: no key" "$(grep -c 'vcp_abcdefghijklmnop' <<<"$r")" "0"

# asof
printf '%s\n' '{"at":"2026-12-01T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"aaaaaaa1"}' \
  '{"at":"2026-12-12T12:30:00Z","platform":"vercel","name":"web","result":"live","sha":"bbbbbbb2"}' \
  '{"at":"2026-12-02T12:30:00Z","platform":"render","name":"api","result":"live","sha":"ccccccc2"}' > "$tmp/asof.jsonl"
a="$(lib asof_from "$(jq -nr '"2026-12-14T00:00:00Z" | fromdateiso8601')" "$(jq -nr '"2026-12-07T00:00:00Z" | fromdateiso8601')" "" < "$tmp/asof.jsonl")"
expect "asof: what was live, what changed" "$(jq -c '[.projects[] | [.project, .then.sha, .changed, (.since | length)]]' <<<"$a")" '[["vercel/web","aaaaaaa",true,1],["render/api","ccccccc",false,0]]'
expect "asof: a bad moment" "$(d asof 3x >/dev/null 2>&1; echo $?)" "2"

# error-kind
expect "error-kind: memory before the exit line" "$(printf 'npm ERR! code ELIFECYCLE\nJavaScript heap out of memory\n' | d error-kind --stdin --json | jq -c '[.kind, .n]')" '["memory",2]'
expect "error-kind: lockfile" "$(printf 'ERR_PNPM_OUTDATED_LOCKFILE  Cannot install with "frozen-lockfile"\n' | d error-kind --stdin --json | jq -r .kind)" "lockfile"
expect "error-kind: nothing known, exit 1" "$(echo fine | d error-kind --stdin >/dev/null; echo $?)" "1"

# forecast names the reason with a warning
has "forecast: mostly from" "$(printf '{"at":"%s","platform":"vercel","name":"web","result":"live"}\n' "$(date -u +%Y-%m-%dT00:00:00Z)" | lib forecast_from "$(date +%s)" 30 10 80 | lib forecast_print)" "Mostly from vercel/web"

# spikes
: > "$tmp/sp.jsonl"
for day in 01 02 03 04; do printf '{"at":"2026-12-%sT10:00:00Z","platform":"vercel","name":"web","result":"live"}\n' "$day" >> "$tmp/sp.jsonl"; done
for i in 1 2 3 4 5 6; do printf '{"at":"2026-12-05T1%s:00:00Z","platform":"vercel","name":"web","result":"live"}\n' "$i" >> "$tmp/sp.jsonl"; done
expect "spikes: six starts against one a day" "$(lib spikes_from "$(jq -nr '"2026-12-06T00:00:00Z" | fromdateiso8601')" 30 3 4 < "$tmp/sp.jsonl" | jq -c '.spikes | map([.day, .starts, .median])')" '[["2026-12-05",6,1]]'

# render restart, suspend, resume, run-cron: only with --yes, refused for observers; a fake curl
mkdir -p "$tmp/rbin" "$tmp/rconf"; cp tests/lib/fake-curl.sh "$tmp/rbin/curl"; printf '#!/bin/bash\nexit 44\n' > "$tmp/rbin/security"; chmod +x "$tmp/rbin"/*
rd() { FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/rcalls" RENDER_API_KEY=rnd_fixture PATH="$tmp/rbin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/rconf" bash ./deploys render "$@" 2>&1; }
: > "$tmp/rcalls"
has "render restart: only says what it would do" "$(rd restart web)" "Would restart web (srv-a)"
expect "render restart: no POST without --yes" "$(grep -c POST "$tmp/rcalls")" "0"
has "render restart --yes" "$(rd restart web --yes)" "web restarts"
has "render suspend: only says what it would do" "$(rd suspend web)" "Would suspend web (srv-a)"
expect "render suspend: no POST without --yes" "$(grep -c suspend "$tmp/rcalls")" "0"
has "render suspend --yes" "$(rd suspend web --yes)" "web is being suspended"
has "render resume --yes" "$(rd resume web --yes)" "web resumes"
has "render run-cron --yes" "$(rd run-cron nightly --yes)" "runs once now"
has "render run-cron: only cron jobs" "$(rd run-cron web --yes)" "not a cron job"
expect "render: the four POSTs" "$(grep POST "$tmp/rcalls" | sed 's|.*/v1/||' | paste -sd' ' -)" "services/srv-a/restart services/srv-a/suspend services/srv-a/resume cron-jobs/crn-c/runs"
has "render logs: an unknown service is said as that" "$(rd logs nosuch 5)" "No Render service named"
: > "$tmp/rconf/readonly"
has "render restart --yes: observers are refused" "$(rd restart web --yes)" "Observer mode"

# host-compare: minutes from the journal, priced per platform
day="$(date -u +%Y-%m-%dT00:00:00Z)"
printf '{"at":"%s","platform":"vercel","name":"web","result":"live","seconds":120}\n{"at":"%s","platform":"vercel","name":"web","result":"live","seconds":180}\n' "$day" "$day" > "$tmp/hc.jsonl"
hc="$(lib host_compare_from "$(date +%s)" 30 '{"render":0.01,"netlify":0.007}' < "$tmp/hc.jsonl")"
expect "host-compare: minutes, costs, cheapest" "$(jq -c '.projects[0] | [.minutesPerMonth, .costs.render, .cheapest]' <<<"$hc")" '[5,0.05,"netlify"]'
expect "host-compare: a bad --price" "$(d host-compare --price x >/dev/null 2>&1; echo $?)" "2"
mkdir -p "$tmp/hcp"; printf '{"netlifyUsdPerMinute":0.007,"renderUsdPerMinute":0.01}' > "$tmp/hcp/prices.json"
expect "host-compare: every <p>UsdPerMinute of prices.json is read" "$(DEPLOYS_CONFIG="$tmp/hcp" lib host_compare_prices)" '{"netlify":0.007,"render":0.01}'
expect "host-compare: DEPLOYS_<P>_USD_PER_MIN for any platform" "$(DEPLOYS_FLY_USD_PER_MIN=0.2 DEPLOYS_CONFIG="$tmp/hcp" lib host_compare_prices | jq -c .fly)" "0.2"
has "host-compare: no price known" "$(DEPLOYS_JOURNAL="$tmp/hc.jsonl" d host-compare)" "No price of a build minute"

# tag-live and comment-live: nothing without --yes, a fake gh with it, a comment once
mkdir -p "$tmp/ghbin"
printf '#!/bin/bash\necho "gh $*" >> "%s/gh.log"\ncase "$*" in *commits/*) echo 0123456789abcdef0123456789abcdef01234567 ;; esac\n' "$tmp" > "$tmp/ghbin/gh"; chmod +x "$tmp/ghbin/gh"
echo '{"at":"2026-12-12T12:30:00Z","platform":"Vercel","name":"web","result":"live","sha":"0123456","repo":"example/web","prs":[{"n":12,"title":"Add login"},{"n":14,"title":"Fix"}]}' > "$tmp/tl.jsonl"
# The journal writes the provider's label ("Vercel"). The host's answer is faked: only `deploys vercel json` answers,
# with the commit $1 of g_at.
printf '#!/bin/bash\n[ "$1 $2" = "vercel json" ] || exit 1\nprintf \047[{"id":"p1","name":"web","lastSha":"%%s","url":"https://web.example.com"}]\\n\047 "$HOSTSHA"\n' > "$tmp/fakeself"; chmod +x "$tmp/fakeself"
# shellcheck source=/dev/null
g_at() { local hostsha="$1"; shift; ( export DEPLOYS_JOURNAL="$tmp/tl.jsonl" PATH="$tmp/ghbin:$PATH" DEPLOYS_LIB=1; . ./deploys
  export SELF="$tmp/fakeself" HOSTSHA="$hostsha"
  c="$1"; shift; . "lib/x-$c.sh"; [ "$c" = tag-live ] || . lib/x-tag-live.sh; "x_${c//-/_}_main" "$@" ) 2>&1; }
g() { g_at 0123456789abcdef0123456789abcdef01234567 "$@"; }
: > "$tmp/gh.log"
has "tag-live: the host serves another commit" "$(g_at fedcba9876543210 tag-live web --yes)" "serves fedcba9, not 0123456"
has "comment-live: the host serves another commit" "$(g_at fedcba9876543210 comment-live web --yes)" "Nothing was tagged or commented"
has "tag-live: the host names no commit" "$(g_at '' tag-live web --yes)" "does not say which commit"
has "tag-live: only says what it would do" "$(g tag-live web)" "Would tag example/web at 0123456"
has "comment-live: lists the pull requests" "$(g comment-live web)" "#12 Add login"
has "comment-live: the dry run shows the whole text with the site link" "$(g comment-live web)" "Site: https://web.example.com"
expect "tag-live, comment-live: no GitHub call without --yes" "$(wc -l < "$tmp/gh.log" | tr -d ' ')" "0"
has "tag-live --yes" "$(g tag-live web --yes)" "as deploy-web-20261212-1230"
has "tag-live: the full commit" "$(cat "$tmp/gh.log")" "git/refs -f ref=refs/tags/deploy-web-20261212-1230 -f sha=0123456789abcdef0123456789abcdef01234567"
g comment-live web --yes >/dev/null
has "comment-live --yes: a second run adds none" "$(g comment-live web --yes)" "every pull request of this deploy has its comment"
has "comment-live: the comment links the site" "$(cat "$tmp/gh.log")" "Site: https://web.example.com"
expect "comment-live: two comments in all" "$(grep -c 'issues/1[24]/comments' "$tmp/gh.log")" "2"
expect "tag-live: a bad name" "$(g tag-live web --name '../x' --yes >/dev/null; echo $?)" "2"
# commit-status: nothing without --yes, the full commit with it
: > "$tmp/gh.log"
has "commit-status: only says what it would do" "$(g commit-status web)" "Would set the status deploy-center/live"
expect "commit-status: no GitHub call without --yes" "$(wc -l < "$tmp/gh.log" | tr -d ' ')" "0"
has "commit-status --yes" "$(g commit-status web --yes)" "Set deploy-center/live (success)"
has "commit-status: the status call" "$(cat "$tmp/gh.log")" "statuses/0123456789abcdef0123456789abcdef01234567 -f state=success -f context=deploy-center/live"
expect "commit-status: a bad name" "$(g commit-status web --context '' --yes >/dev/null; echo $?)" "2"
mkdir -p "$tmp/roconf"; : > "$tmp/roconf/readonly"
has "tag-live --yes: observers are refused" "$(DEPLOYS_CONFIG="$tmp/roconf" g tag-live web --yes)" "Observer mode"
has "commit-status --yes: observers are refused" "$(DEPLOYS_CONFIG="$tmp/roconf" g commit-status web --yes)" "Observer mode"

# savings-card: totals only
sc="$(lib savings_card_from "$(cat tests/fixtures/savings/ledger-report.json)" md)"
has "savings-card: Markdown" "$sc" '**6 builds skipped** since 2026-01-20, about **$0.80** saved'
expect "savings-card --svg: an svg" "$(lib savings_card_from "$(cat tests/fixtures/savings/ledger-report.json)" svg | head -c 4)" "<svg"
expect "savings-card --svg is the card of ledger --card (one card)" "$(lib savings_card_from "$(cat tests/fixtures/savings/ledger-report.json)" svg | md5sum)" "$(lib eval 'load_savings; sv_card < tests/fixtures/savings/ledger-report.json' | md5sum)"

# savings-card --last-month: only projects that build on every push, no names
sim="$(cat tests/fixtures/savings/simulate-report.json)"
first="$(lib savings_first_from "$sim" md)"
has "savings-card --last-month: the builds" "$first" "**Last month, $(jq '[.projects[] | select(.auto) | .savingMonth.builds] | add | round' <<<"$sim") build"
expect "savings-card --last-month: no project name" "$(for n in $(jq -r '.projects[].name' <<<"$sim"); do grep -cw "$n" <<<"$first"; done | sort -u)" "0"
first='{"projects":[{"name":"a","auto":true,"pushes":9,"savingMonth":{"builds":212,"usd":4.5}},{"name":"b","auto":false,"pushes":5,"savingMonth":{"builds":3,"usd":1}}]}'
has "savings-card --last-month: auto-deploy off does not count" "$(lib savings_first_from "$first" md)" "212 builds would not have had to run**, about \$4.50."
has "savings-card --last-month: no dollars with a price missing" "$(lib savings_first_from '{"projects":[{"auto":true,"pushes":2,"savingMonth":{"builds":1,"usd":null}}]}' md)" "**Last month, 1 build would not have had to run**."
expect "savings-card --last-month --svg: an svg" "$(lib savings_first_from "$first" svg | head -c 4)" "<svg"

# error-watch: the first read only fills what was there; new error lines are counted
cat > "$tmp/fakeself" <<'SH'
#!/bin/bash
n=$(cat "$CNT" 2>/dev/null || echo 0); echo $((n+1)) > "$CNT"
echo "boot ok"; echo "0 errors so far"; echo "ERROR old one"
[ "$n" -ge 1 ] && { echo "GET /a 200"; echo "ERROR db timeout"; }
[ "$n" -ge 2 ] && echo 'Unhandled rejection: x'
exit 0
SH
chmod +x "$tmp/fakeself"
ew="$( ( DEPLOYS_LIB=1 . ./deploys; export SELF="$tmp/fakeself" CNT="$tmp/cnt"; sleep() { :; }; json=1 x_error_watch_main web --minutes 3 --every 60 --max 1 && echo rc=0 || echo "rc=$?" ) )"
expect "error-watch: two new error lines, over --max" "$(head -n 1 <<<"$ew" | jq -c '[.errors, .over]'):$(tail -n 1 <<<"$ew")" '[2,true]:rc=1'
# the log stops being readable after the first read: nothing was checked, which is no all clear
printf '#!/bin/bash\nn=$(cat "$CNT" 2>/dev/null || echo 0); echo $((n+1)) > "$CNT"\n[ "$n" != 1 ] || [ -z "$GAP" ] || exit 1\n[ "$n" = 0 ] || [ -n "$GAP" ] || exit 1\necho ok\n' > "$tmp/goneself"; chmod +x "$tmp/goneself"
gone() { ( DEPLOYS_LIB=1 . ./deploys; export SELF="$tmp/goneself" CNT="$tmp/cnt2" GAP="$1"; rm -f "$CNT"; sleep() { :; }; json=1 x_error_watch_main web --minutes 3 --every 60 2>&1 && echo rc=0 || echo "rc=$?" ); }
ew="$(gone "")"
expect "error-watch: no read after the first: exit 3" "$(tail -n 1 <<<"$ew"):$(grep -c 'nothing was checked' <<<"$ew")" 'rc=3:1'
ew="$(gone 1)"
expect "error-watch: a gap is named in the JSON" "$(head -n 1 <<<"$ew" | jq -r .failedReads):$(tail -n 1 <<<"$ew")" '1:rc=0'

# checklist --after: the after: points as their own list
d checklist add 'after:*' "Look at the error rate" >/dev/null; d checklist add after:web "Tell support" >/dev/null; d checklist add web "Migration checked" >/dev/null
expect "checklist --after: only the after points" "$(d checklist web --after --json | jq -c '[.points[].text]')" '["Look at the error rate","Tell support"]'
expect "checklist: the before points stay apart" "$(d checklist web --json | jq -c '[.points[].text]')" '["Migration checked"]'

# new-projects: the first look remembers, the next names what is new
np="$(lib new_projects_from null '[{"platform":"vercel","name":"shop","id":"p1","auto":false}]')"
expect "new-projects: first look" "$(jq -c '[.first, (.new | length), .seen]' <<<"$np")" '[true,0,["vercel:p1"]]'
expect "new-projects: a new one with auto-deploy" "$(lib new_projects_from '["vercel:p1"]' '[{"platform":"vercel","name":"shop","id":"p1","auto":false},{"platform":"vercel","name":"blog","id":"p2","auto":true}]' | jq -c '[.new[] | [.name, .auto]]')" '[["blog",true]]'
expect "new-projects: auto-deploy off stays false, not unknown" "$(lib new_projects_from '["vercel:p1"]' '[{"platform":"vercel","name":"blog","id":"p2","auto":false},{"platform":"vercel","name":"x","id":"p3"}]' | jq -c '[.new[] | .auto]')" '[false,null]'

# rollback-prs: the pull requests of the deploys after the target
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"aaaaaaa1","prs":[{"n":10,"title":"Old"}]}' \
  '{"at":"2026-12-11T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"bbbbbbb2","prs":[{"n":12,"title":"Add login"}]}' \
  '{"at":"2026-12-12T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"ccccccc3"}' > "$tmp/rb.jsonl"
rb="$(lib rollback_prs_from web "$(jq -nr '"2026-12-14T00:00:00Z" | fromdateiso8601')" aaaa < "$tmp/rb.jsonl")"
expect "rollback-prs --to aaaa: two deploys, one PR, one unknown" "$(jq -c '[.deploys, [.prs[].n], .unknown]' <<<"$rb")" '[2,[12],1]'
expect "rollback-prs: deploy 1 takes nothing out" "$(DEPLOYS_JOURNAL="$tmp/rb.jsonl" d rollback-prs web --to 1 >/dev/null 2>&1; echo $?)" "1"
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"aaaaaaa1","repo":"example/web"}' \
  '{"at":"2026-12-11T10:00:00Z","platform":"vercel","name":"web","result":"live","sha":"bbbbbbb2","repo":"example/web","prs":[{"n":12,"title":"Add login"}]}' > "$tmp/rb2.jsonl"
: > "$tmp/gh.log"
has "rollback-prs --revert: says the revert PR is yours and autoMerge merges it" "$(DEPLOYS_JOURNAL="$tmp/rb2.jsonl" PATH="$tmp/ghbin:$PATH" d rollback-prs web --revert 12 2>&1)" "next pass merges it by itself"
has "rollback-prs --revert: a PR the rollback does not take out" "$(DEPLOYS_JOURNAL="$tmp/rb2.jsonl" d rollback-prs web --revert 99 2>&1)" "not one of the pull requests"
expect "rollback-prs --revert: no GitHub call without --yes" "$(wc -l < "$tmp/gh.log" | tr -d ' ')" "0"

# start_lock: ten starts at the same moment, one gets the lock (IDEEN-4 #148)
for i in 1 2 3 4 5 6 7 8 9 10; do ( lib start_lock race-web >/dev/null 2>&1 && echo got ) & done > "$tmp/race" ; wait
expect "start_lock: one of ten parallel starts wins" "$(grep -c got "$tmp/race")" "1"

# IDEEN-44-early: lint knows the new files, completion, error-kind --failing, --copy, quiet-hours --apply, handover
mkdir -p "$tmp/lint"
echo '{"projects":{"a":{"monthlyUsd":0}}}' > "$tmp/lint/project-budgets.json"; echo '[1]' > "$tmp/lint/seen-projects.json"
has "lint: project-budgets.json" "$(DEPLOYS_CONFIG="$tmp/lint" d lint)" '"a": "monthlyUsd" must be a number above 0'
has "lint: seen-projects.json" "$(DEPLOYS_CONFIG="$tmp/lint" d lint)" "every entry must be a text"
has "completion: project-budget words" "$(d completion bash)" "set off status"
cat > "$tmp/fk" <<'SH'
#!/bin/bash
case "$1" in failing) echo '{"failing":2,"projects":[{"name":"web"},{"name":"api"}]}' ;; logs) [ "$2" = web ] && echo "JavaScript heap out of memory"; [ "$2" = api ] && echo "all good";; esac
exit 0
SH
chmod +x "$tmp/fk"
expect "error-kind --failing: one row per failing project" "$( ( DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/fk"; json=1 x_error_kind_main --failing ) | jq -c '[.projects[] | [.project, .kind]]')" '[["api",null],["web","memory"]]'
cat > "$tmp/fk2" <<'SH'
#!/bin/bash
case "$1" in failing) echo '{"failing":3,"projects":[{"platform":"github","name":"o/r#12"},{"platform":"vercel","name":"web"},{"platform":"render","name":"web"}]}' ;; logs) echo "log of $2" >&2; echo "JavaScript heap out of memory" ;; esac
exit 0
SH
chmod +x "$tmp/fk2"
expect "error-kind --failing: skips github, asks logs with platform:name" "$( ( DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/fk2"; json=1 x_error_kind_main --failing ) | jq -c '[.projects[] | .project]')" '["render:web","vercel:web"]'
mkdir -p "$tmp/clip"; printf '#!/bin/sh\ncat > "%s/clip/out"\n' "$tmp" > "$tmp/clip/pbcopy"; chmod +x "$tmp/clip/pbcopy"
PATH="$tmp/clip:$PATH" d share --offline --copy >/dev/null 2>&1
has "share --copy: the text in the clipboard" "$(cat "$tmp/clip/out")" "Deploy status"
# (every tool but the clipboard ones: macOS has pbcopy in /usr/bin)
mkdir -p "$tmp/noclip"
for f in /usr/bin/* /bin/*; do case "${f##*/}" in pbcopy|wl-copy|xclip) ;; *) ln -sf "$f" "$tmp/noclip/" ;; esac; done
command -v jq >/dev/null 2>&1 && ln -sf "$(command -v jq)" "$tmp/noclip/jq"
expect "share --copy: no tool, exit 1" "$(PATH="$tmp/noclip" d share --offline --copy >/dev/null 2>&1; echo $?)" "1"
mkdir -p "$tmp/qh"; : > "$tmp/qh.jsonl"
for i in $(seq 0 39); do
  t=$(( (now - i * 43200) / 86400 * 86400 + (9 + i % 8) * 3600 )); [ "$t" -le "$now" ] || continue
  printf '{"at":"%s","platform":"vercel","name":"web","result":"live"}\n' "$(jq -nr --argjson t "$t" '$t | todate')" >> "$tmp/qh.jsonl"
done
q() { DEPLOYS_CONFIG="$tmp/qh" DEPLOYS_JOURNAL="$tmp/qh.jsonl" d quiet-hours "$@" 2>&1; }
q --apply >/dev/null
expect "quiet-hours --apply: nothing written without --yes" "$([ -e "$tmp/qh/window.json" ] && echo written || echo none)" "none"
q --apply --yes >/dev/null
n1="$(jq '.deny | length' "$tmp/qh/window.json")"
q --apply --yes >/dev/null
expect "quiet-hours --apply --yes: written once" "$n1:$(jq '.deny | length' "$tmp/qh/window.json"):$(jq -r '.deny[0].reason' "$tmp/qh/window.json")" "$n1:$n1:quiet hours"
hb="$( ( DEPLOYS_LIB=1 . ./deploys; pbudget_status() { echo '{"projects":[{"project":"shop","warning":"over","projectedUsd":15,"monthlyUsd":10}]}'; return 1; }
  echo '{"projects":{"shop":{"monthlyUsd":10}}}' > "$CONFIG_DIR/project-budgets.json"; x_handover_main; rm -f "$CONFIG_DIR/project-budgets.json" ) 2>&1)"
has "handover: a project over its line" "$hb" "Project budget: shop OVER its line, about \$15 of \$10"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
