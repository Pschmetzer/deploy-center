#!/bin/bash
# Tests for `deploys simulate` and `deploys ledger` (lib/savings.sh). No network: the facts are
# fixtures in tests/fixtures/savings, and gh, Vercel and Render are stand-ins. Run: tests/savings-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
export TZ=UTC   # the fixtures hold UTC days; the script prints local ones
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

fx=tests/fixtures/savings
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 FX="$PWD/$fx"
# gh: GitHub's activity list (or, with GH_NO_ACTIVITY, a 404 for it) and the commits of a branch.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "${CALLS:-/dev/null}"
case "$*" in
  *"/activity?"*) [ -n "${GH_NO_ACTIVITY:-}" ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }; cat "$FX/gh-activity.json" ;;
  *"/commits?sha="*) [ -n "${GH_DOWN:-}" ] && exit 1; cat "$FX/gh-commits.json" ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls.log"
# shellcheck source=../deploys
. ./deploys
# shellcheck source=../lib/savings.sh
. ./lib/savings.sh
set +e

# --- simulate: pushes times the average build, per month, next to once a day ---
sim="$(sv_simulate_from < "$fx/simulate-facts.json")"
row() { echo "$sim" | jq -c --arg n "$1" ".projects[] | select(.name == \$n) | $2"; }
expect "simulate: marked as an estimate and says how" "$(echo "$sim" | jq -c '{estimate, kind, days, m:(.method | test("^Estimate"))}')" \
  '{"estimate":true,"kind":"simulate","days":30,"m":true}'
expect "simulate: pushes before the window are left out" "$(row web '{pushes, activeDays, avgBuildMinutes}')" '{"pushes":6,"activeDays":2,"avgBuildMinutes":3}'
expect "simulate: Vercel billing prices a build" "$(row web '{usdPerBuild, priceSource}')" '{"usdPerBuild":0.2,"priceSource":"vercel-billing"}'
expect "simulate: auto-deploy a month" "$(row web '.autoMonth')" '{"builds":6,"minutes":18,"usd":1.2}'
expect "simulate: once a day a month" "$(row web '.dailyMonth')" '{"builds":2,"minutes":6,"usd":0.4}'
expect "simulate: the difference" "$(row web '.savingMonth')" '{"builds":4,"minutes":12,"usd":0.8}'
expect "simulate: without its own billing, the team's price per minute" "$(row api '{usdPerBuild, priceSource, basis}')" \
  '{"usdPerBuild":0.67,"priceSource":"vercel-team-rate","basis":"commits"}'
expect "simulate: Render in pipeline minutes, no price without a rate" "$(row svc '{unit, autoMonth, dailyMonth}')" \
  '{"unit":"pipeline minutes","autoMonth":{"builds":4,"minutes":20,"usd":null},"dailyMonth":{"builds":1,"minutes":5,"usd":null}}'
expect "simulate: a project GitHub could not answer for is named, not counted" "$(row lost '{pushes, problem:(.problem | test("GitHub"))}')" \
  '{"pushes":0,"problem":true}'
expect "simulate: totals" "$(echo "$sim" | jq -c '.total | {a:.autoMonth, d:.dailyMonth.usd, c:.usdComplete}')" \
  '{"a":{"usd":3.2,"vercelMinutes":48,"renderMinutes":20,"builds":13},"d":2.4,"c":false}'
expect "simulate: a Render rate prices Render" \
  "$(jq '.rates.renderUsdPerMinute = 0.01' "$fx/simulate-facts.json" | sv_simulate_from | jq -c '.projects[] | select(.name == "svc") | {usdPerBuild, priceSource, u:.autoMonth.usd}')" \
  '{"usdPerBuild":0.05,"priceSource":"rate-setting","u":0.2}'
expect "simulate: incomplete billing counts falls back to the team rate" \
  "$(jq '.costs.buildsComplete = false' "$fx/simulate-facts.json" | sv_simulate_from | jq -c '.projects[] | select(.name == "web") | .priceSource')" '"vercel-team-rate"'

# --- ledger: pushes since auto-deploy was off whose commit never built ---
led="$(sv_ledger_from < "$fx/ledger-facts.json")"
lrow() { echo "$led" | jq -c --arg n "$1" ".projects[] | select(.name == \$n) | $2"; }
expect "ledger: an estimate, from the first day off" "$(echo "$led" | jq -c '{estimate, kind, since, days}')" \
  '{"estimate":true,"kind":"ledger","since":"2026-01-20","days":11}'
expect "ledger: only projects that were turned off" "$(echo "$led" | jq -c '[.projects[].name]')" '["web","svc"]'
expect "ledger: a pushed commit that was deployed by hand is not skipped" "$(lrow web '{pushes, builds, skipped, savedMinutes, savedUsd, builtUsd}')" \
  '{"pushes":5,"builds":1,"skipped":4,"savedMinutes":12,"savedUsd":0.8,"builtUsd":0.2}'
expect "ledger: skipped pushes are listed, newest first" "$(lrow web '[.skippedPushes[].sha]')" '["a4","a3","a2","a1"]'
expect "ledger: Render in pipeline minutes" "$(lrow svc '{skipped, savedMinutes, savedUsd, unit, offDay}')" \
  '{"skipped":2,"savedMinutes":10,"savedUsd":null,"unit":"pipeline minutes","offDay":"2026-01-25"}'
expect "ledger: totals" "$(echo "$led" | jq -c '.total')" \
  '{"skipped":6,"pushes":8,"builds":2,"usd":0.8,"builtUsd":0.2,"vercelMinutes":12,"renderMinutes":10,"usdComplete":false}'
card="$(echo "$led" | sv_card)"
expect "ledger card: an SVG with the totals" "$(grep -c 'about \$0.8 saved\|6 builds skipped since 2026-01-20\|22 build minutes not used' <<<"$card")" 4
expect "ledger card: no project name on it" "$(grep -c 'web\|svc' <<<"$card")" 0
expect "ledger card: it parses as XML" "$(python3 -c 'import sys,xml.dom.minidom as m; m.parseString(sys.stdin.read()); print("ok")' <<<"$card")" ok
expect "ledger: nothing turned off is an empty ledger, not an error" \
  "$(jq '.projects |= map(.offAt = null)' "$fx/ledger-facts.json" | sv_ledger_from | jq -c '{since, days, n:(.projects | length), s:.total.skipped}')" \
  '{"since":null,"days":0,"n":0,"s":0}'

# The app's tests decode these two files: they must be what the script prints today.
expect "fixture simulate-report.json is current" "$(echo "$sim" | jq -S -c .)" "$(jq -S -c . "$fx/simulate-report.json")"
expect "fixture ledger-report.json is current" "$(echo "$led" | jq -S -c .)" "$(jq -S -c . "$fx/ledger-report.json")"

# --- GitHub: pushes from the activity list, commits when that cannot be read ---
since=1769644800   # 2026-01-29
expect "pushes: from GitHub's activity list (pushes and PR merges), since the given time" "$(sv_pushes me/web main "$since" | jq -c '{basis, s:[.list[].sha]}')" \
  '{"basis":"pushes","s":["p1","p2","m1"]}'
expect "pushes: commits stand in when the activity list is refused" "$(GH_NO_ACTIVITY=1 sv_pushes me/web main "$since" | jq -c '{basis, s:[.list[].sha]}')" \
  '{"basis":"commits","s":["c1","c2"]}'
expect "pushes: GitHub down is an error, not zero pushes" "$(GH_NO_ACTIVITY=1 GH_DOWN=1 sv_pushes me/web main "$since" | jq -c 'has("error")')" 'true'
: > "$CALLS"; sv_pushes me/web prod "$since" >/dev/null
expect "pushes: asked for the deploy branch" "$(grep -c 'activity?ref=refs/heads/prod&' "$CALLS")" "1"

# --- builds: minutes of finished builds and which commits were built ---
vercel_call() { cat "$FX/vercel-deployments.json"; }
render_call() { cat "$FX/render-deploys.json"; }
expect "Vercel builds: minutes of READY builds only, built commits with their time" "$(sv_builds vercel web web | jq -c '{minutes, b:[.built[].sha]}')" \
  '{"minutes":[3,1],"b":["a5","a4",null]}'
expect "Render builds: minutes of live builds, fractions of seconds read" "$(sv_builds render svc srv-x | jq -c '{minutes:(.minutes | map(. * 10 | round)), b:[.built[].sha]}')" \
  '{"minutes":[40],"b":["r3","r2"]}'

# --- the projects: a file that is not there is normal, a damaged one and a failed read are no "nothing saved" ---
pj() { ( all_json() { echo "${ALL_OUT}"; return "${ALL_RC:-0}"; }; export REPOS="$1"; sv_projects 2>&1 ); }
one='[{"platform":"render","name":"svc","id":"srv-x"}]'
expect "projects: without vercel-repos.json the other platforms are still read" "$(ALL_OUT="$one" pj "$tmp/none.json" | jq -c 'map(.name)')" '["svc"]'
echo 'broken' > "$tmp/bad.json"
expect "projects: a damaged vercel-repos.json is said" "$(ALL_OUT="$one" pj "$tmp/bad.json" | grep -c 'is damaged')" "1"
expect "projects: nothing read is an error, not nothing saved" "$(ALL_OUT='[]' ALL_RC=1 pj "$tmp/none.json" | grep -c 'could be read')" "1"

# --- the whole way, with the projects and billing stood in ---
sv_projects() { echo '[{"platform":"vercel","name":"web","id":"web","repo":"me/web","ref":"main","auto":true,"offAt":1769644800},
                       {"platform":"vercel","name":"bare","id":"bare","repo":null,"ref":null,"auto":true,"offAt":null}]'; }
sv_costs() { echo '{"buildsComplete":true,"projects":[{"name":"web","build":0.6,"builds":3}]}'; }
facts="$(sv_facts ledger 30)"
expect "facts: one document with every project, rates from the environment" \
  "$(echo "$facts" | jq -cS '{n:(.projects | length), bare:.projects[0].pushes, r:.rates}')" '{"bare":null,"n":2,"r":{"renderUsdPerMinute":null,"vercelUsdPerMinute":null}}'
expect "facts to ledger: pushes since off, the built one not skipped" "$(echo "$facts" | sv_ledger_from | jq -c '.projects[0] | {pushes, skipped, usdPerBuild}')" \
  '{"pushes":3,"skipped":3,"usdPerBuild":0.2}'
expect "facts for simulate: a project without a repo is named" \
  "$(DEPLOYS_RENDER_USD_PER_MIN=0.02 sv_facts simulate 30 | jq -c '{bare:(.projects[] | select(.name == "bare") | .pushes.error), r:.rates.renderUsdPerMinute}')" \
  '{"bare":"no GitHub repo and branch known","r":0.02}'
expect "print: a line a person can read" "$(echo "$led" | sv_print | head -n 1)" \
  'Since 2026-01-20: ≈ at least $0.8 (some projects have no price: deploys price set) saved, 6 builds skipped (12 Vercel build minutes, 10 Render pipeline minutes).'
# [dc-task:1682190267] an incomplete total is a lower bound, no price at all is "?", a missing duration is "?", never null
none="$(echo "$sim" | jq -c '.projects |= map(.autoMonth.usd = null | .dailyMonth.usd = null) | .total.autoMonth.usd = 0 | .total.dailyMonth.usd = 0')"
expect "print: simulate with no price at all says ?, not \$0" "$(echo "$none" | sv_print | grep -c 'would cost ≈ ? a month; deploying once a day ≈ ?\.')" "1"
expect "print: simulate with some prices says at least" "$(echo "$sim" | sv_print | grep -c 'would cost ≈ at least \$3.2 (some projects have no price')" "1"
expect "markdown: simulate with some prices says at least" "$(echo "$sim" | sv_markdown | grep -c 'about at least \$3.2')" "1"
expect "print: ledger with no known minutes prints ?, not null" "$(echo "$led" | jq -c '.total.vercelMinutes = null' | sv_print | grep -c 'null')" "0"

# --- the commands ---
cli() { env -u DEPLOYS_LIB PATH="$tmp/bin:/usr/bin:/bin" HOME="$tmp" NO_COLOR=1 /bin/bash ./deploys "$@" 2>&1; }
expect "simulate refuses a word for --days" "$(cli simulate --days abc --json | grep -m1 -c 'number from 1 to 90')" "1"
expect "simulate refuses an unknown option" "$(cli simulate --weeks 2 | grep -c 'Unknown option --weeks')" "1"
expect "--help lists simulate and ledger" "$(cli --help | grep -cE 'deploys (simulate|ledger)')" "2"
expect "a missing lib is a clear error" "$(DEPLOYS_SAVINGS_LIB=/nonexistent cli ledger --json | grep -m1 -c 'lib/savings.sh is missing')" "1"
expect "the fixtures hold no personal data" "$(grep -rcE '(srv|prj|team)_?-?[a-z0-9]{16,}|/Users/' "$fx" | grep -vc ':0$')" "0"

# ===== CLI track (improve/cli): additions, kept together =====
# LOG-051, LOG-064: skipped builds of unknown length make the minutes unknown, not 0.
nob="$(jq '(.projects[] | select(.name == "svc") | .builds.minutes) = []' "$fx/ledger-facts.json" | sv_ledger_from)"
expect "LOG-051: a project without measured builds: its minutes unknown" \
  "$(echo "$nob" | jq -c '{m:(.projects[] | select(.name == "svc") | .savedMinutes), r:.total.renderMinutes, v:.total.vercelMinutes, c:.minutesComplete}')" \
  '{"m":null,"r":null,"v":12,"c":false}'
expect "LOG-051: all minutes known: complete" "$(echo "$led" | jq -c '.minutesComplete')" "true"
# LOG-053: a build list cut off after the day auto-deploy went off says so.
cut="$(jq '(.projects[] | select(.name == "web") | .builds) += {full:false, oldestAt:9999999999}' "$fx/ledger-facts.json" | sv_ledger_from)"
expect "LOG-053: only the newest 100 builds: a problem is named" "$(echo "$cut" | jq -r '.projects[] | select(.name == "web") | .problem')" \
  "only the newest 100 builds were read; skipped may be too high"
# LOG-056: the method in German too.
expect "LOG-056: methodDe in both reports" "$(echo "$sim" | jq -r '.methodDe | startswith("Schätzung")'):$(echo "$led" | jq -r '.methodDe | startswith("Schätzung")')" "true:true"
# CLI-096: --days is for simulate.
expect "CLI-096: ledger --days is refused" "$(cli ledger --days 5 --json | grep -m1 -c 'is for simulate')" "1"
# GitLab: the push events of the branch (other branches, tags and deletions left out).
glpush() {
  ( . ./lib/githost.sh 2>/dev/null
    gitlab_api() { echo "$2" >> "$tmp/gl.log"; [ -z "${GL_DOWN:-}" ] || return 1
      echo '[{"created_at":"2026-01-23T10:00:00.000+01:00","push_data":{"ref_type":"branch","ref":"main","commit_to":"g2"}},
             {"created_at":"2026-01-22T10:00:00.000Z","push_data":{"ref_type":"branch","ref":"main","commit_to":"g1"}},
             {"created_at":"2026-01-22T11:00:00.000Z","push_data":{"ref_type":"branch","ref":"other","commit_to":"o1"}},
             {"created_at":"2026-01-22T12:00:00.000Z","push_data":{"ref_type":"tag","ref":"main","commit_to":"t1"}},
             {"created_at":"2026-01-22T13:00:00.000Z","push_data":{"ref_type":"branch","ref":"main","commit_to":null}},
             {"created_at":"2020-01-01T00:00:00.000Z","push_data":{"ref_type":"branch","ref":"main","commit_to":"old"}}]'; }
    sv_pushes gitlab.com/g/sub/x main 1768867200 )
}
: > "$tmp/gl.log"
expect "GitLab: pushes of the branch since then" "$(glpush | jq -c '{basis, s:[.list[].sha]}')" '{"basis":"pushes","s":["g1","g2"]}'
expect "GitLab: the project's push events are asked" "$(head -n 1 "$tmp/gl.log")" "projects/g%2Fsub%2Fx/events?action=pushed&after=2026-01-19&per_page=100&page=1"
expect "GitLab: unreadable is an error, not zero pushes" "$(GL_DOWN=1 glpush | jq 'has("error")')" "true"
expect "CLI-041: without gh, each GitHub project says so (no stop for all)" \
  "$( (githost_of() { echo github; }; unset -f gh
       # A PATH with the system tools but no gh (on Linux runners gh is in /usr/bin).
       nogh="$(mktemp -d)"; for f in /usr/bin/* /bin/*; do n="${f##*/}"; [ "$n" = gh ] || [ -e "$nogh/$n" ] || ln -s "$f" "$nogh/$n"; done
       PATH="$nogh"; sv_pushes me/app main 0 | jq -r '.error | startswith("counting pushes on GitHub needs gh")'; /bin/rm -rf "$nogh") )" "true"
# ===== end CLI track =====

# --- reading only, the cache, and narrowing to one project ---
(
  unset -f sv_projects; . ./lib/savings.sh
  all_json() { echo '[{"platform":"render","name":"svc","id":"srv-x","repo":"me/svc","ref":"main"}]'; }
  rm -f "$CONFIG_DIR/render-off.json"
  expect "projects: without render-off.json nothing is off" "$(sv_projects | jq -c '.[0].offAt')" "null"
  [ ! -e "$CONFIG_DIR/render-off.json" ] && ok "projects: render-off.json is not created by a read" || fail "projects" "render-off.json was written"
  exit "$fails"
); fails=$?

(
  export SV_CACHE="$tmp/cache" SV_TTL=600
  sv_projects() { echo '[{"platform":"vercel","name":"web","id":"web","repo":"me/web","ref":"main","auto":true,"offAt":null},
                         {"platform":"render","name":"svc","id":"srv-x","repo":"me/svc","ref":"main","auto":true,"offAt":null}]'; }
  sv_pushes() { echo "$1" >> "$tmp/pushes.log"; echo '{"basis":"pushes","list":[]}'; }
  sv_builds() { echo '{"minutes":[2],"built":[],"full":true}'; }
  sv_costs() { echo null; }
  : > "$tmp/pushes.log"
  sv_facts simulate 30 >/dev/null; second="$(sv_facts simulate 30)"
  expect "cache: the second run reads nothing again" "$(grep -c . "$tmp/pushes.log")" "2"
  expect "cache: the age of what was reused is in the document" "$(echo "$second" | jq '.cachedAt != null')" "true"
  sv_facts simulate 7 >/dev/null
  expect "cache: another window is read anew" "$(grep -c . "$tmp/pushes.log")" "4"
  rm -rf "$SV_CACHE"; : > "$tmp/pushes.log"
  one="$(export SV_ONLY_PROJECT=svc; sv_facts simulate 30 | sv_simulate_from)"
  expect "--project: only its pushes are read, only its row" "$(cat "$tmp/pushes.log"):$(echo "$one" | jq -c '[.projects[].name, .filter.project]')" 'me/svc:["svc","svc"]'
  expect "--project: an unknown name is said, not an empty report" "$( (savings_main simulate --project nope) 2>&1 | grep -c 'No project matches --project nope')" "1"
  expect "--platform: narrows the text report" "$(savings_main simulate --platform render | grep -c '(vercel)')" "0"
  exit "$fails"
); fails=$?

# --- nothing read is never "nothing saved" ---
(
  unset -f sv_projects; . ./lib/savings.sh
  all_json() { echo '[]'; return 1; }
  out="$(set +e; savings_main ledger --format json 2>/dev/null)"; rc=$?
  expect "ledger: unreadable projects fail the command" "$([ "$rc" != 0 ] && echo failed):$out" "failed:"
  exit "$fails"
); fails=$?

# A host whose build history cannot be read: no push counts as skipped, and the reason is named.
for b in '{"error":"Vercel deployments could not be read"}' null; do
  nb="$(jq --argjson b "$b" '(.projects[] | select(.name == "web") | .builds) = $b' "$fx/ledger-facts.json" | sv_ledger_from)"
  expect "ledger: builds unreadable ($b): none skipped, reason named" \
    "$(echo "$nb" | jq -c '{s:(.projects[] | select(.name == "web") | [.skipped, (.problem | test("could not be read"))]), t:.total.skipped}')" \
    '{"s":[0,true],"t":2}'
done
expect "print: the reason is said" "$(echo "$nb" | sv_print | grep -c 'web.*could not be read')" 1
expect "Vercel builds: an answer without deployments is an error" \
  "$( vercel_call() { echo '{"error":{"code":"rate_limited"}}'; }; sv_builds vercel web web | jq 'has("error")')" true
expect "Vercel builds: no answer is an error" "$( vercel_call() { :; }; sv_builds vercel web web | jq 'has("error")')" true
expect "Render builds: no answer is an error" "$( render_call() { :; }; sv_builds render svc srv-x | jq 'has("error")')" true

# GitHub's activity list goes back a year at most: older than that is partial.
expect "pushes: older than a year: marked partial" "$(sv_pushes me/web main $(( $(date +%s) - 400 * 86400 )) | jq -c '[.partial, (.why | test("year"))]')" '[true,true]'
expect "pushes: within a year: not partial" "$(sv_pushes me/web main $(( $(date +%s) - 300 * 86400 )) | jq '.partial')" null
expect "pushes: commits are not limited to a year" "$(GH_NO_ACTIVITY=1 sv_pushes me/web main $(( $(date +%s) - 400 * 86400 )) | jq '.partial')" null

# Unknown length of the builds is said, never "null minutes".
unknown="$(echo "$nob" | sv_print | head -n 1)"
expect "print: unknown minutes are said, not null" "$(grep -c null <<<"$unknown"):$(grep -c '? Render pipeline minutes' <<<"$unknown")" "0:1"

echo
[ "$fails" = 0 ] && echo "All savings tests passed." || { echo "$fails savings tests failed."; exit 1; }
