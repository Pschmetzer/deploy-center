#!/bin/bash
# Tests for `deploys preview` (lib/preview.sh). Pure function with made-up JSON: no network, no real projects.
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

proj='{"name":"web","platform":"vercel"}'
notes='{"commits":[{"sha":"abc1234567","message":"Fix header","author":"ann"},{"sha":"def7654321","message":"Add page","author":"bo"}]}'
green='{"level":"green","reasons":[],"files":3,"lines":40}'
red='{"level":"red","reasons":[{"level":"red","text":"database migrations: db/001.sql"}],"files":5,"lines":90}'
open='{"denied":false}'
shut='{"denied":true,"reason":"Friday"}'

j="$(preview_from "$proj" "$notes" "$green" '[]' "$open" null)"
expect "ok: two commits, nothing blocks" "$(jq -c '{v:.verdict, n:.commits.count, s:.startedNothing}' <<<"$j")" '{"v":"ok","n":2,"s":true}'
expect "files and lines are shown" "$(jq -c '[.files,.lines]' <<<"$j")" '[3,40]'
expect "red risk is careful" "$(preview_from "$proj" "$notes" "$red" '[]' "$open" null | jq -r .verdict)" "careful"
expect "freeze blocks" "$(preview_from "$proj" "$notes" "$green" '[]' "$shut" null | jq -c '[.verdict, .blockers[0]]')" '["blocked","deploy window closed: Friday"]'
expect "a hold rule blocks" "$(preview_from "$proj" "$notes" "$green" '[{"rule":"nofri","index":1,"matched":true,"action":"hold"}]' "$open" null | jq -r .verdict)" "blocked"
expect "over the team's budget does not block, it only informs" "$(preview_from "$proj" "$notes" "$green" '[]' "$open" '{"monthlyUsd":10,"spentUsd":9,"over":true,"from":"acme/shop:deploy-center.json"}' | jq -c '[.verdict != "blocked", .blockers, .budget.over]')" "[true,[],true]"
expect "over budget blocks" "$(preview_from "$proj" "$notes" "$green" '[]' "$open" '{"monthlyUsd":10,"spentUsd":9,"over":true}' | jq -r .verdict)" "blocked"
expect "unmatched rule is ignored" "$(preview_from "$proj" "$notes" "$green" '[{"rule":"x","index":1,"matched":false,"action":"hold"}]' "$open" null | jq -r .rule)" "null"
expect "the judged branch head is named" "$(preview_from "$proj" "$notes" '{"level":"green","head":"abc1234"}' '[]' "$open" null | jq -r .head)" "abc1234"
expect "nothing waits" "$(preview_from "$proj" '{"commits":[]}' "$green" '[]' "$open" null | jq -r .verdict)" "nothing-waits"
out="$(preview_from "$proj" "$notes" "$green" '[]' "$open" null | preview_print)"
expect "text: title" "$(head -n 1 <<<"$out")" "Preview of a production deploy: web (vercel)"
expect "text: ends by saying nothing started" "$(grep -c '^Nothing was started' <<<"$out")" "1"
expect "text: a commit line" "$(grep -c 'abc1234  Fix header (ann)' <<<"$out")" "1"

# --- domains_from ---
tsv=$'vercel\tweb\tweb.vercel.app\t80\nvercel\tweb\tshop.example.test\t12\nrender\tapi\tapi.example.test\t-3\nrender\tapi\tapi.onrender.com\t\n'
d="$(domains_from 30 <<<"$tsv")"
expect "domains: states" "$(jq -c '[.domains[].state]' <<<"$d")" '["ok","warn","expired","unknown"]'
expect "domains: kinds" "$(jq -c '[.domains[].kind]' <<<"$d")" '["platform","custom","custom","platform"]'
expect "domains: problems count" "$(jq .problems <<<"$d")" "2"
expect "domains: a lower threshold" "$(domains_from 10 <<<"$tsv" | jq .problems)" "1"
expect "domains: empty input" "$(domains_from 30 </dev/null | jq -c '{problems, n:(.domains|length)}')" '{"problems":0,"n":0}'
expect "domains: bad --warn refused" "$(env -u DEPLOYS_LIB bash ./deploys domains --warn x >/dev/null 2>&1; echo $?)" "2"

# --- forecast_from ---
fnow=1799841600   # 2027-01-13 12:00 UTC: day 13 of 31
fj="$(printf '%s\n' '{"at":"2027-01-05T10:00:00Z","platform":"vercel","name":"web","result":"live"}' '{"at":"2027-01-06T10:00:00Z","platform":"vercel","name":"web","result":"live"}' '{"at":"2027-01-07T10:00:00Z","platform":"vercel","name":"api","result":"other","detail":"Started from the terminal"}' '{"at":"2027-01-08T10:00:00Z","platform":"render","name":"old","result":"live"}' '{"at":"2026-12-30T10:00:00Z","platform":"vercel","name":"web","result":"live"}' '{"at":"2027-01-06T10:00:00Z","platform":"vercel","name":"web","result":"failed"}' 'junk')"
f="$(forecast_from "$fnow" 12 30 80 <<<"$fj")"
expect "forecast: projection by days" "$(jq -c '[.daysInMonth, .projectedUsd]' <<<"$f")" '[31,31]'
expect "forecast: over the limit warns" "$(jq -r .warning <<<"$f")" "over"
expect "forecast: the day the budget is reached at this pace" "$(jq -r .budgetReachedOn <<<"$f")" "2027-01-30"
expect "forecast: no such day under the budget" "$(forecast_from "$fnow" 12 100 80 <<<"$fj" | jq -r .budgetReachedOn)" "null"
expect "forecast: reached already" "$(forecast_from "$fnow" 12 10 80 <<<"$fj" | jq -r .budgetReachedOn)" "2027-01-10"
expect "forecast: printed" "$(forecast_from "$fnow" 12 30 80 <<<"$fj" | forecast_print | grep -c 'at this pace it is reached on 2027-01-30')" 1
expect "forecast: printed when reached" "$(forecast_from "$fnow" 12 10 80 <<<"$fj" | forecast_print | grep -c 'it is reached already')" 1
expect "forecast: near the limit" "$(forecast_from "$fnow" 12 35 80 <<<"$fj" | jq -r .warning)" "near"
expect "forecast: under the limit" "$(forecast_from "$fnow" 12 100 80 <<<"$fj" | jq -r .warning)" "null"
expect "forecast: spend unknown" "$(forecast_from "$fnow" null 30 80 <<<"$fj" | jq -c '[.projectedUsd, .warning]')" '[null,null]'
expect "forecast: this month only, failures left out" "$(jq -c '[.projects[] | "\(.name)=\(.deploys)"]' <<<"$f")" '["web=2","api=1","old=1"]'
expect "forecast: render has no estimate" "$(jq -c '[.projects[] | select(.platform == "render") | .estimateUsd]' <<<"$f")" '[null]'
expect "forecast: no journal" "$(forecast_from "$fnow" 0 null 80 </dev/null | jq -c '.projects')" '[]'

# --- envdiff_from: names only, a value never shows ---
secret="sk_test_FAKE_SECRET_VALUE_123"
ev="[{\"key\":\"DB_URL\",\"targets\":[\"production\",\"preview\"],\"value\":\"$secret\"},{\"key\":\"API_KEY\",\"targets\":[\"production\"],\"value\":\"$secret\"},{\"key\":\"DEBUG\",\"targets\":[\"preview\",\"development\"]}]"
e="$(envdiff_from <<<"$ev")"
expect "env-diff: only in production" "$(jq -c .onlyProduction <<<"$e")" '["API_KEY"]'
expect "env-diff: only in preview" "$(jq -c .onlyPreview <<<"$e")" '["DEBUG"]'
expect "env-diff: counts" "$(jq -c '[.production,.preview,.both,.same]' <<<"$e")" '[2,2,1,false]'
expect "env-diff: a value is not in the JSON" "$(grep -c "$secret" <<<"$e")" "0"
expect "env-diff: a value is not in the text" "$(envdiff_print web <<<"$e" | grep -c "$secret")" "0"
expect "env-diff: same names" "$(envdiff_from <<<'[{"key":"A","targets":["production","preview"]}]' | jq .same)" "true"
expect "env-diff: a single string target" "$(envdiff_from <<<'[{"key":"A","targets":"production"}]' | jq -c .production)" "1"

# --- the check before a deploy: off by default, names only, cached ---
fakeenv_env_names() { echo x >> "$tmp/envcalls"; echo "$ev"; }   # a made-up host whose answer carries a value
expect "env check: off by default" "$(envdiff_warn_on && echo on || echo off)" "off"
expect "env check: plan rows untouched while off" "$(echo '[{"platform":"fakeenv","name":"web","id":"p1"}]' | envdiff_rows | jq -c '.[0] | has("envDiff")')" "false"
expect "env check: on" "$(envdiff_warn on)" "Before a deploy, name projects whose production and preview variable names differ: on"
rows="$(echo '[{"platform":"fakeenv","name":"web","id":"p1"},{"platform":"hook","name":"h","id":"h1"},{"platform":"fakeenv","name":"x","id":null}]' | envdiff_rows)"
expect "env check: the differing project is named" "$(jq -c '.[0].envDiff' <<<"$rows")" '{"onlyProduction":["API_KEY"],"onlyPreview":["DEBUG"]}'
expect "env check: hook and a row without id stay null" "$(jq -c '[.[1].envDiff, .[2].envDiff]' <<<"$rows")" '[null,null]'
echo '[{"platform":"fakeenv","name":"web","id":"p1"}]' | envdiff_rows >/dev/null
expect "env check: the names are cached (one call)" "$(grep -c . "$tmp/envcalls")" "1"
expect "env check: no value in the cache" "$(grep -c "$secret" "$DEPLOYS_CONFIG/env-diff-cache.json")" "0"
expect "env check: the cache is the user's own" "$(stat -c %a "$DEPLOYS_CONFIG/env-diff-cache.json" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/env-diff-cache.json")" "600"
DEPLOYS_ENVDIFF_TTL=0 envdiff_quick fakeenv p1 >/dev/null
expect "env check: read again once old" "$(grep -c . "$tmp/envcalls")" "2"
expect "env check: hook_env_names is not the env list" "$(envdiff_supported hook && echo yes || echo no)" "no"
pj="$(preview_from "$proj" "$notes" "$green" '[]' "$open" null '[]' "$(envdiff_quick fakeenv p1)")"
expect "preview: envDiff with the names" "$(jq -c '.envDiff.onlyProduction' <<<"$pj")" '["API_KEY"]'
expect "preview: the verdict does not change" "$(jq -r .verdict <<<"$pj")" "ok"
expect "preview: one line" "$(preview_print <<<"$pj" | grep -c '^  Env names: production and preview differ — only in production: API_KEY — only in preview: DEBUG')" "1"
expect "preview: no line when the same" "$(preview_from "$proj" "$notes" "$green" '[]' "$open" null '[]' '{"same":true,"onlyProduction":[],"onlyPreview":[]}' | jq -c .envDiff)" "null"
load_savings
pl='{"projects":[{"platform":"vercel","name":"web","action":"would-deploy","usd":0.1,"envDiff":{"onlyProduction":["API_KEY"],"onlyPreview":[]}}],"total":{"builds":1,"usd":0.1,"unpriced":0},"method":"m"}'
expect "plan: the line under the project" "$(plan_print <<<"$pl" | grep -c '^      env names: production and preview differ — only in production: API_KEY$')" "1"
expect "plan: the summary line" "$(plan_print <<<"$pl" | grep -c '^Variable names differ between production and preview in 1 project')" "1"
expect "env check: a wrong word" "$( (envdiff_warn maybe) >/dev/null 2>&1; echo $?)" "2"
envdiff_warn off >/dev/null
expect "env check: off again" "$(envdiff_warn status)" "Before a deploy, name projects whose production and preview variable names differ: off"

# --- groups ---
g="$(groups_add_json '{}' api api web)"
expect "group: add keeps the order" "$(jq -c .api <<<"$g")" '["api","web"]'
expect "group: add replaces and keeps others" "$(groups_add_json "$g" site a | jq -c 'keys')" '["api","site"]'
expect "group: remove" "$(groups_remove_json "$g" api | jq -c .)" '{}'
expect "group: print" "$(groups_print <<<"$g")" "api: api -> web"
expect "group: print empty" "$(groups_print <<<'{}' | head -c 15)" "No groups yet: "
gcli() { env -u DEPLOYS_LIB bash ./deploys "$@"; }
expect "group: add" "$(gcli group add stack api web >/dev/null 2>&1; jq -c .stack "$DEPLOYS_CONFIG/groups.json")" '["api","web"]'
expect "group: run without --yes and without a terminal starts nothing" "$(gcli group run stack 2>&1 | grep -c 'Nothing was started')" "1"
expect "group: an unknown group is refused" "$(gcli group run nope >/dev/null 2>&1; echo $?)" "1"
expect "group: a bad name is refused" "$(gcli group add 'a b' x y >/dev/null 2>&1; echo $?)" "2"

# --- groups_run with --yes, and the rest of groups_main (the deploys it starts are a stand-in that records them) ---
mkdir -p "$tmp/grp"
cat > "$tmp/grp/deploys" <<'SH'
#!/bin/bash
echo "$*" >> "$GRP_LOG"
case " $GRP_FAIL " in *" $2 "*) exit 1;; esac
SH
chmod +x "$tmp/grp/deploys"
export GRP_LOG="$tmp/grp/log"
echo '{"trio":["api","web","docs"]}' > "$tmp/grp/groups.json"
gr() { : > "$GRP_LOG"; ( export SELF="$tmp/grp/deploys"; export GROUPS_FILE="$tmp/grp/groups.json"
  window_json() { if [ -n "${1:-}" ] && [ "${1:-}" = "${GRP_CLOSED:-}" ]; then echo '{"denied":true,"reason":"its own"}'; else echo "${GRP_WINDOW:-{\"denied\":false\}}"; fi; }; require_write() { :; }; "$@" ); }
out="$(GRP_FAIL='' gr groups_run trio --yes 2>&1)"; rc=$?
expect "group run --yes: each member waited for, in order" "$(paste -sd'|' "$GRP_LOG")" "deploy api --wait --yes|deploy web --wait --yes|deploy docs --wait --yes"
expect "group run --yes: says live" "$rc $(grep -c 'Group trio is live.' <<<"$out") $(grep -c '^\[2/3\] web$' <<<"$out")" "0 1 1"
out="$(GRP_FAIL='web' gr groups_run trio --yes 2>&1)"; rc=$?
expect "group run: stops at the first failure" "$(paste -sd'|' "$GRP_LOG")" "deploy api --wait --yes|deploy web --wait --yes"
expect "group run: the failure is said, rc 1" "$rc $(grep -c 'web did not go live; the rest of the group was not started.' <<<"$out")" "1 1"
GRP_FAIL='' gr groups_run --preview trio --yes >/dev/null 2>&1
expect "group run --preview: every member as a preview" "$(paste -sd'|' "$GRP_LOG")" "deploy api --wait --yes --preview|deploy web --wait --yes --preview|deploy docs --wait --yes --preview"
expect "group run --preview: the list marks it" "$(GRP_FAIL='' gr groups_run trio --preview 2>&1 | grep -c '^  1\. api (preview)$')" "1"
out="$(GRP_WINDOW='{"denied":true,"reason":"Friday"}' gr groups_run trio --yes 2>&1)"; rc=$?
expect "group run: a closed window starts nothing" "$rc $(grep -c 'deploy window says "Friday"' <<<"$out") $(wc -c < "$GRP_LOG" | tr -d ' ')" "1 1 0"
GRP_WINDOW='{"denied":true,"reason":"Friday"}' forced=1 gr groups_run trio --yes >/dev/null 2>&1
expect "group run: --force goes past the window" "$(grep -c . "$GRP_LOG")" "3"
out="$(GRP_CLOSED=web gr groups_run trio --yes 2>&1)"; rc=$?
expect "group run: a rule for a later member starts nothing" "$rc $(grep -c 'No deploys of web now' <<<"$out") $(wc -c < "$GRP_LOG" | tr -d ' ')" "1 1 0"
expect "group run: a preview is not asked about the window" "$(GRP_WINDOW='{"denied":true,"reason":"Friday"}' gr groups_run trio --preview --yes >/dev/null 2>&1; grep -c . "$GRP_LOG")" "3"
expect "group run: an unknown option" "$(gr groups_run trio --fast 2>&1 >/dev/null | grep -c 'Unknown option --fast'; wc -c < "$GRP_LOG" | tr -d ' ')" $'1\n0'
expect "group run: two names is a usage error" "$(gr groups_run trio web >/dev/null 2>&1; echo $?)" "2"
expect "group run: no name is a usage error" "$(gr groups_run >/dev/null 2>&1; echo $?)" "2"
expect "group: remove" "$(gr groups_main remove trio; jq -c . "$tmp/grp/groups.json")" $'Group trio removed.\n{}'
expect "group: remove an unknown group" "$(gr groups_main remove trio 2>&1 >/dev/null | grep -c 'No group named "trio".')" "1"
echo '{"a":["x","y"]}' > "$tmp/grp/groups.json"
expect "group: list --json" "$(json=1 gr groups_main list | jq -c .)" '{"a":["x","y"]}'
expect "group: list" "$(gr groups_main)" "a: x -> y"
expect "group: add prints the order" "$(gr groups_main add b p q r)" "Group b: p -> q -> r"
expect "group: add needs two members" "$(gr groups_main add b p >/dev/null 2>&1; echo $?)" "2"
echo '["not","an","object"]' > "$tmp/grp/groups.json"
expect "group: a file that is not an object reads as none" "$(gr groups_read)" "{}"
echo 'broken' > "$tmp/grp/groups.json"
expect "group: a broken file reads as none" "$(gr groups_read)" "{}"
expect "group: an unknown subcommand" "$(gr groups_main rename a b 2>&1 >/dev/null | grep -c '^.*Usage: deploys group list')" "1"

# --- prepare_decide ---
rows='[{"platform":"vercel","name":"web","action":"would-deploy"},{"platform":"vercel","name":"api","action":"would-skip"}]'
c0='{"noFreeze":true,"yes":false,"whenGreen":true,"args":[]}'
expect "prepare: prepares, starts nothing" "$(prepare_decide "$c0" false "$rows" | jq -c '[.state, (.rows|length)]')" '["prepared",1]'
expect "prepare: frozen does nothing" "$(prepare_decide "$c0" true "$rows" | jq -r .state)" "frozen"
expect "prepare: frozen is ignored without --no-freeze" "$(prepare_decide '{"noFreeze":false,"yes":false}' true "$rows" | jq -r .state)" "prepared"
expect "prepare: nothing waits" "$(prepare_decide "$c0" false '[]' | jq -r .state)" "nothing"
expect "prepare: yes stored starts" "$(prepare_decide '{"noFreeze":true,"yes":true}' false "$rows" | jq -r .state)" "start"
expect "prepare: yes stored, still frozen: no start" "$(prepare_decide '{"noFreeze":true,"yes":true}' true "$rows" | jq -r .state)" "frozen"
expect "prepare: args" "$(prepare_args '{"whenGreen":true,"args":["--only","web"]}' | paste -sd' ' -)" "--when-green --only web"
expect "prepare: status without an entry" "$(env -u DEPLOYS_LIB bash ./deploys prepare status 2>&1 | head -c 24)" "No prepared deploy is sc"

# --- forecast_main and forecast_print (the command itself; the spend comes from a stand-in for budget_spent) ---
load_savings   # BUDGET and budget_spent, as the command loads them
fc() {  # fc <spent JSON> [forecast options]: runs forecast_main in a subshell, prints the output and then "rc=<status>"
  local s="$1"; shift
  ( budget_spent() { printf '{"spentUsd":%s}\n' "$s"; }; forecast_main "$@" ) 2>&1; echo "rc=$?"
}
rm -f "$BUDGET"
out="$(fc 13)"
expect "forecast cmd: title" "$(head -n 1 <<<"$out" | grep -c '^Forecast for [0-9]\{4\}-[0-9][0-9] (day [0-9]* of [0-9]*), an estimate$')" "1"
expect "forecast cmd: spent so far" "$(grep -c '  Spent so far: \$13$' <<<"$out")" "1"
expect "forecast cmd: no budget says how to set one" "$(grep -c '(no budget set: deploys budget set 50)' <<<"$out")" "1"
expect "forecast cmd: without a budget no warning, exit 0" "$(grep -ci 'warning' <<<"$out"):$(tail -n 1 <<<"$out")" "0:rc=0"
out="$(fc null)"
expect "forecast cmd: spend unknown" "$(grep -c 'unknown (the billing could not be read)' <<<"$out"):$(grep -c 'End of month: unknown' <<<"$out")" "1:1"
printf '{"monthlyUsd":1}\n' > "$BUDGET"
out="$(fc 13)"
expect "forecast cmd: over the budget warns and exits 1" "$(grep -c 'WARNING: the forecast is over the budget.' <<<"$out"):$(tail -n 1 <<<"$out")" "1:rc=1"
expect "forecast cmd: names the budget" "$(grep -c ' of the \$1 budget$' <<<"$out")" "1"
printf '{"monthlyUsd":1000000}\n' > "$BUDGET"
expect "forecast cmd: far under the budget, exit 0" "$(fc 13 | grep -ci warning):$(fc 13 | tail -n 1)" "0:rc=0"
# near: the projection is the spend over the days so far times the days of the month; a budget just above it, warn at 1 %
near="$(fc 13 | sed -n 's/.*End of month: about \$\([0-9.]*\).*/\1/p')"
printf '{"monthlyUsd":%s}\n' "$(awk -v p="$near" 'BEGIN { printf "%.2f", p + 1 }')" > "$BUDGET"
expect "forecast cmd: near the budget warns, exit 0" "$(fc 13 --warn 1 | grep -c 'Warning: the forecast is close to the budget.'):$(fc 13 --warn 1 | tail -n 1)" "1:rc=0"
expect "forecast cmd: --json" "$(json=1 fc 13 | sed '$d' | jq -c '[.spentUsd, (.daysInMonth >= 28), (.projects | type)]')" '[13,true,"array"]'
expect "forecast cmd: --warn 0 is refused" "$(fc 13 --warn 0 | tail -n 1)" "rc=2"
expect "forecast cmd: --warn without a number is refused" "$(fc 13 --warn | grep -c 'a percent of the budget'):$(fc 13 --warn | tail -n 1)" "1:rc=2"
expect "forecast cmd: an unknown option is refused" "$(fc 13 --soon | grep -c 'Unknown option --soon'):$(fc 13 --soon | tail -n 1)" "1:rc=2"
printf 'not json\n' > "$BUDGET"
# An unreadable budget is an error that names the file (as budget_json): under set -e it ended without a word.
expect "forecast cmd: an unreadable budget is named" "$(fc 13 | grep -c 'could not be read (not JSON)'):$(fc 13 | tail -n 1)" "1:rc=1"
rm -f "$BUDGET"
# The journal: this month's started deploys are counted per project, the spend shared among the Vercel ones.
now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '%s\n' "{\"at\":\"$now_iso\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"live\"}" \
  "{\"at\":\"$now_iso\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"other\",\"detail\":\"Started by hand\"}" \
  "{\"at\":\"$now_iso\",\"platform\":\"render\",\"name\":\"queue\",\"result\":\"live\"}" \
  "{\"at\":\"$now_iso\",\"platform\":\"vercel\",\"name\":\"docs\",\"result\":\"failed\"}" > "$tmp/journal.jsonl"
out="$(DEPLOYS_JOURNAL="$tmp/journal.jsonl" fc 13)"
expect "forecast cmd: per project from the journal" "$(grep -c '    vercel/shop: 2 deploys, about \$' <<<"$out"):$(grep -c '    render/queue: 1 deploy$' <<<"$out")" "1:1"
expect "forecast cmd: a failed deploy is not counted" "$(grep -c 'docs' <<<"$out")" "0"
expect "forecast cmd: a missing journal is no error" "$(DEPLOYS_JOURNAL="$tmp/none.jsonl" fc 13 | tail -n 1)" "rc=0"

# --- envdiff_main (the command; resolve and the provider are stand-ins, a value never reaches the output) ---
ed() {  # ed <env names JSON or "fail" or "none"> [env-diff arguments]: envdiff_main in a subshell, then "rc=<status>"
  ED_NAMES="$1"; shift   # global: envdiff_main has a local `names` of its own that would hide it from the stand-in
  (
    resolve() { PLAT=vercel PID=prj_1 PNAME="$1"; export PLAT PID PNAME; }   # read by envdiff_main
    case "$ED_NAMES" in
      none) unset -f vercel_env_names ;;
      fail) vercel_env_names() { return 1; } ;;
      *) vercel_env_names() { printf '%s\n' "$ED_NAMES"; } ;;
    esac
    envdiff_main "$@"
  ) 2>&1; echo "rc=$?"
}
diffnames='[{"key":"API_KEY","targets":["production"]},{"key":"DEBUG","targets":["preview"]},{"key":"SHARED","targets":["production","preview"]}]'
out="$(ed "$diffnames" web)"
expect "env-diff cmd: names the project" "$(head -n 1 <<<"$out")" "Environment variable names of web (values are never read here)"
expect "env-diff cmd: counts" "$(grep -c '  production: 2, preview: 2, in both: 1$' <<<"$out")" "1"
expect "env-diff cmd: lists both sides" "$(grep -A1 'Only in production' <<<"$out" | grep -c -- '- API_KEY'):$(grep -A1 'Only in preview' <<<"$out" | grep -c -- '- DEBUG')" "1:1"
expect "env-diff cmd: differing names exit 1" "$(tail -n 1 <<<"$out")" "rc=1"
out="$(ed '[{"key":"A","targets":["production","preview"]}]' web)"
expect "env-diff cmd: the same names, exit 0" "$(grep -c 'The same names in production and preview.' <<<"$out"):$(tail -n 1 <<<"$out")" "1:rc=0"
expect "env-diff cmd: --json has project and platform" "$(json=1 ed "$diffnames" web | sed '$d' | jq -c '[.project, .platform, .onlyProduction, .same]')" '["web","vercel",["API_KEY"],false]'
out="$(ed none web)"
expect "env-diff cmd: a host without the list says so, exit 0" "$(grep -c 'does not list environment variables for preview and production here' <<<"$out"):$(tail -n 1 <<<"$out")" "1:rc=0"
expect "env-diff cmd: a host without the list, --json" "$(json=1 ed none web | sed '$d' | jq -c .)" '{"project":"web","platform":"vercel","exposed":false}'
expect "env-diff cmd: a failed read is an error" "$(ed fail web | grep -c 'could not be read'):$(ed fail web | tail -n 1)" "1:rc=1"
expect "env-diff cmd: an answer that is not JSON is an error" "$(ed 'not json' web | grep -c 'unexpected answer'):$(ed 'not json' web | tail -n 1)" "1:rc=1"
expect "env-diff cmd: no project is refused" "$(ed "$diffnames" | tail -n 1)" "rc=2"
expect "env-diff cmd: two projects are refused" "$(ed "$diffnames" web api | grep -c 'Usage: deploys env-diff'):$(ed "$diffnames" web api | tail -n 1)" "1:rc=2"
expect "env-diff cmd: an option is refused" "$(ed "$diffnames" web --all | grep -c 'Unknown option --all')" "1"
rm -f "$DEPLOYS_CONFIG/env-diff-cache.json"
expect "env-diff --cached: JSON with the switch state, exit 0" "$(json=1 ed "$diffnames" web --cached | sed '$d' | jq -c '[.warn, .exposed, .same, .onlyProduction]'):$(ed "$diffnames" web --cached | tail -n 1)" '[false,true,false,["API_KEY"]]:rc=0'
expect "env-diff --cached: one line" "$(ed "$diffnames" web --cached | head -n 1)" "production and preview have different variable names: only in production: API_KEY; only in preview: DEBUG"
rm -f "$DEPLOYS_CONFIG/env-diff-cache.json"
expect "env-diff --cached: a failed read is no error" "$(json=1 ed fail web --cached | sed '$d' | jq -c .exposed):$(ed fail web --cached | tail -n 1)" "false:rc=0"
expect "env-diff warn: the switch, not a project" "$(ed "$diffnames" warn status | head -n 1)" "Before a deploy, name projects whose production and preview variable names differ: off"

# --- domains_print and domains_main (no network: all_json and cert_days_left are stand-ins) ---
out="$(domains_from 30 <<<"$tsv" | domains_print)"
expect "domains print: header" "$(head -n 1 <<<"$out" | tr -s ' ')" "PLATFORM PROJECT HOST KIND CERT LEFT NOTE"
expect "domains print: renew soon" "$(grep 'shop.example.test' <<<"$out" | grep -c '12 days *RENEW SOON')" "1"
expect "domains print: expired" "$(grep 'api.example.test' <<<"$out" | grep -c 'expired 3 days ago *EXPIRED')" "1"
expect "domains print: unknown" "$(grep 'api.onrender.com' <<<"$out" | grep -c 'unknown')" "1"
dm() {  # dm <days left for every host> [options]: domains_main in a subshell, then "rc=<status>"
  DM_DAYS="$1"; shift
  (
    all_json() { echo '[{"platform":"vercel","name":"web","domain":"shop.example.test","url":"https://web.example.test/x"},{"platform":"render","name":"api","domain":"","url":null}]'; }
    cert_days_left() { echo "$DM_DAYS"; }
    domains_main "$@"
  ) 2>&1; echo "rc=$?"
}
if command -v openssl >/dev/null 2>&1; then
  out="$(dm 90)"
  expect "domains cmd: every host of a project, scheme and path cut" "$(grep -c 'web.example.test\|shop.example.test' <<<"$out"):$(grep -c 'https://\|/x' <<<"$out")" "2:0"
  expect "domains cmd: a project without a domain is left out" "$(grep -c 'api' <<<"$out")" "0"
  expect "domains cmd: all fine, exit 0" "$(tail -n 1 <<<"$out")" "rc=0"
  expect "domains cmd: one renewing soon, exit 1" "$(dm 5 | tail -n 1)" "rc=1"
  expect "domains cmd: --warn moves the line" "$(dm 5 --warn 3 | tail -n 1)" "rc=0"
  expect "domains cmd: --json" "$(json=1 dm 5 | sed '$d' | jq -c '[.problems, (.domains | length)]')" '[2,2]'
  expect "domains cmd: complete when every host was read" "$(json=1 dm 90 | sed '$d' | jq -c .complete)" "true"
  out="$( ( all_json() { echo '[{"platform":"vercel","name":"web","domain":"shop.example.test"}]'; return 1; }; cert_days_left() { echo 90; }; json=1 domains_main ) 2>&1; echo "rc=$?")"
  expect "domains cmd: a host that could not be listed: complete false, exit 1" "$(sed '$d' <<<"$out" | jq -c .complete):$(tail -n 1 <<<"$out")" "false:rc=1"
  expect "domains cmd: an unknown option" "$(dm 5 --all | grep -c 'Unknown option --all')" "1"
else
  ok "domains cmd: skipped (no openssl here)"
fi

# --- preview_main: the command, with a stand-in for deploys itself (notes, risk, rules) and no network ---
mkdir -p "$tmp/pv"
cat > "$tmp/pv/deploys" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "notes web"|"notes norisk") echo '{"commits":[{"sha":"abc1234567","message":"Fix header","author":"ann"}]}' ;;
  "risk web") echo '{"level":"red","reasons":[{"level":"red","text":"database migrations: db/001.sql"}],"files":2,"lines":9}' ;;
  "rules check") [ -z "${PV_LOG:-}" ] || echo "${DEPLOYS_ONLY_PLATFORM:-all}" >> "$PV_LOG"
    echo '[{"name":"norisk","platform":"vercel","rule":"nofri","index":1,"matched":false,"action":"hold"},{"name":"web","platform":"vercel","rule":"nofri","index":1,"matched":false,"action":"hold"},{"name":"other","platform":"vercel","rule":"x","index":2,"matched":true,"action":"hold"}]' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/pv/deploys"
pm() {  # pm [window JSON] -- [preview arguments]: preview_main in a subshell, then "rc=<status>"
  PM_WIN="$1"; shift
  (
    export SELF="$tmp/pv/deploys"   # the stand-in, read by preview_main and prepare_run
    resolve() { PLAT=vercel PID=prj_1 PNAME="$1"; export PLAT PID PNAME; }   # read by preview_main
    window_json() { echo "$PM_WIN"; }
    budget_json() { echo null; }
    preview_main "$@"
  ) 2>&1; echo "rc=$?"
}
out="$(pm '{"denied":false}' web)"
expect "preview cmd: title" "$(head -n 1 <<<"$out")" "Preview of a production deploy: web (vercel)"
expect "preview cmd: the commit from notes" "$(grep -c 'abc1234  Fix header (ann)' <<<"$out")" "1"
expect "preview cmd: says nothing started, exit 0" "$(grep -c '^Nothing was started' <<<"$out"):$(tail -n 1 <<<"$out")" "1:rc=0"
j="$(json=1 pm '{"denied":false}' web | sed '$d')"
expect "preview cmd: red risk is careful" "$(jq -r .verdict <<<"$j")" "careful"
PV_LOG="$tmp/pv/log" pm '{"denied":false}' web >/dev/null
expect "preview cmd: rules check lists only this project's platform" "$(cat "$tmp/pv/log" 2>/dev/null)" "vercel"
expect "preview cmd: only this project's rules count" "$(jq -r .rule <<<"$j")" "null"
expect "preview cmd: a closed window blocks" "$(json=1 pm '{"denied":true,"reason":"Friday"}' web | sed '$d' | jq -c '[.verdict, .blockers[0]]')" '["blocked","deploy window closed: Friday"]'
expect "preview cmd: notes and risk that fail are no error; that project's hold rule blocks" "$(json=1 pm '{"denied":false}' other | sed '$d' | jq -c '[.verdict, .commits.count, .rule.name]')" '["blocked",0,"x"]'
expect "preview cmd: commits wait but the risk failed: unknown, not ok" "$(json=1 pm '{"denied":false}' norisk | sed '$d' | jq -c '[.verdict, (.blockers | join(""))]')" '["unknown","the risk could not be judged"]'
expect "preview cmd: no project is refused" "$(pm '{"denied":false}' | tail -n 1)" "rc=2"
expect "preview cmd: two projects are refused" "$(pm '{"denied":false}' web api | tail -n 1)" "rc=2"
expect "preview cmd: an option is refused" "$(pm '{"denied":false}' web --yes | grep -c 'Unknown option --yes')" "1"

# --- prepare_on and prepare_run: the schedule (job_on is a stand-in: no LaunchAgent, no cron) and a run, where
#     deploy-changed is a stand-in that logs its arguments: nothing is ever started for real ---
cat > "$tmp/pv/deploys" <<'EOF'
#!/bin/bash
echo "$*" >> "$PREP_LOG"
case "$*" in
  "deploy-changed --json"*) cat "$PREP_ROWS" ;;
  "deploy-changed --yes"*) echo "stand-in: deploy-changed --yes"; exit "${PREP_FAIL:-0}" ;;
esac
EOF
chmod +x "$tmp/pv/deploys"
export PREP_LOG="$tmp/pv/log" PREP_ROWS="$tmp/pv/rows"
po() {  # po <prepare_on or prepare_run> [arguments]: in a subshell with the stand-ins, then "rc=<status>"
  local fn="$1"; shift
  (
    export SELF="$tmp/pv/deploys"   # the stand-in, read by preview_main and prepare_run
    export DEPLOYS_NOTIFY=0         # no desktop notification from a test run; DEPLOYS_NOTIFY_CMD still gets the text
    job_on() { echo "job_on $*"; }
    window_json() { if [ -n "${PREP_WINBAD:-}" ]; then return 1; elif [ -n "${PREP_WIN:-}" ]; then echo "$PREP_WIN"; else echo '{"denied":false}'; fi; }
    "$fn" "$@"
  ) 2>&1; echo "rc=$?"
}
rm -f "$PREPARE_FILE" "$PREPARED_FILE" "$PREP_LOG"
expect "prepare run: without an entry it says how to set one up" "$(po prepare_run | grep -c 'No prepared deploy is set up'):$(po prepare_run | tail -n 1)" "1:rc=1"
out="$(po prepare_on 07:45 --weekdays --when-green --only web --exclude api)"
expect "prepare on: the entry" "$(jq -c '[.at, .weekdays, .whenGreen, .noFreeze, .yes, .args]' "$PREPARE_FILE")" '["07:45",true,true,false,false,["--only","web","--exclude","api"]]'
expect "prepare on: the job at that time" "$(grep -c '^job_on app.deploycenter.prepare @07:45 DeployCenter-prepare prepare run$' <<<"$out")" "1"
expect "prepare on: shows the status, exit 0" "$(grep -c 'Every weekday at 07:45: get a deploy ready, only green commits; starts nothing' <<<"$out"):$(tail -n 1 <<<"$out")" "1:rc=0"
expect "prepare on: 24:00 is refused" "$(po prepare_on 24:00 | grep -c '00:00 to 23:59')" "1"
expect "prepare on: --only without a name" "$(po prepare_on --only | grep -c 'takes a project name')" "1"
expect "prepare on: --max 0 is refused" "$(po prepare_on --max 0 | grep -c 'a number of projects')" "1"
expect "prepare on: an unknown platform" "$(po prepare_on --platform nowhere | grep -c 'is not a platform here')" "1"
expect "prepare on: an unknown option" "$(po prepare_on --soon | grep -c 'Unknown option --soon')" "1"
echo '[{"platform":"vercel","name":"web","action":"would-deploy","commits":3}]' > "$PREP_ROWS"
out="$(po prepare_run)"
expect "prepare run: prepared, nothing started" "$(grep -c '^Prepared 1 deploy(s), nothing was started' <<<"$out"):$(grep -c 'deploy-changed --yes' "$PREP_LOG")" "1:0"
expect "prepare run: asks deploy-changed with the stored options" "$(grep -c '^deploy-changed --json --when-green --only web --exclude api$' "$PREP_LOG")" "1"
expect "prepare run: the last run is kept" "$(jq -c '[.state, (.rows | length), .command]' "$PREPARED_FILE")" '["prepared",1,"deploys deploy-changed --yes --when-green --only web --exclude api"]'
expect "prepare show: the last run" "$(env -u DEPLOYS_LIB bash ./deploys prepare show 2>&1 | grep -c 'vercel/web  3 commits')" "1"
echo '[]' > "$PREP_ROWS"
expect "prepare run: nothing waits" "$(po prepare_run | grep -c '^Nothing waits that matches')" "1"
echo 'not json' > "$PREP_ROWS"
expect "prepare run: an answer that is not JSON is an error, not nothing" "$(po prepare_run | grep -c '^Could not look at what waits')" "1"
expect "prepare run: the error is kept" "$(jq -r .state "$PREPARED_FILE")" "error"
echo '[{"platform":"vercel","name":"web","action":"would-deploy"}]' > "$PREP_ROWS"
jq -c '.noFreeze = true' "$PREPARE_FILE" > "$tmp/pv/e" && mv "$tmp/pv/e" "$PREPARE_FILE"
expect "prepare run: a closed window prepares nothing" "$(PREP_WIN='{"denied":true}' po prepare_run | grep -c '^The deploy window is closed')" "1"
expect "prepare run: a window file that cannot be read prepares nothing" "$(PREP_WINBAD=1 po prepare_run | grep -c '^The deploy window is closed')" "1"
jq -c '.yes = true' "$PREPARE_FILE" > "$tmp/pv/e" && mv "$tmp/pv/e" "$PREPARE_FILE"; : > "$PREP_LOG"
out="$(po prepare_run)"
expect "prepare run: --yes stored starts deploy-changed --yes (a stand-in here)" "$(grep -c '^deploy-changed --yes --when-green --only web --exclude api$' "$PREP_LOG"):$(grep -c 'stand-in: deploy-changed --yes' <<<"$out")" "1:1"
expect "prepare run: prepared is notified" "$(jq -c '.yes = false' "$PREPARE_FILE" > "$tmp/pv/e" && mv "$tmp/pv/e" "$PREPARE_FILE"; DEPLOYS_NOTIFY_CMD="cat >> '$tmp/pv/told'" po prepare_run >/dev/null; grep -c '^Prepared 1 deploy(s)' "$tmp/pv/told")" 1
expect "prepare run: a failed --yes start is notified, its status kept" "$(jq -c '.yes = true' "$PREPARE_FILE" > "$tmp/pv/e" && mv "$tmp/pv/e" "$PREPARE_FILE"; : > "$tmp/pv/told"; out="$(PREP_FAIL=3 DEPLOYS_NOTIFY_CMD="cat >> '$tmp/pv/told'" po prepare_run)"; echo "$(grep -c 'did not go through (exit 3)' "$tmp/pv/told") ${out##*$'\n'}")" "1 rc=3"
: > "$PREP_LOG"; po prepare_run >/dev/null
expect "prepare run: --yes stored is refused in observer mode" "$(DEPLOYS_READONLY=1 po prepare_run | grep -c 'Observer mode'):$(grep -c 'deploy-changed --yes' "$PREP_LOG")" "1:1"
rm -f "$PREPARE_FILE" "$PREPARED_FILE"

[ "$fails" = 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
