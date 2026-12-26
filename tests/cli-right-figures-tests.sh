#!/bin/bash
# Right figures of the CLI: --max picks the same projects in plan and deploy-changed, forecasts over complete days,
# status counts as changed does, costs over one period, all pages of checks and deployments, local days in merges.
# A made-up platform in a copy of the program: no network, no real project.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL DEPLOYS_READONLY
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  auth*) exit 0 ;;
  # A repo gh can read, with no team file: what real gh says, so no rule of the team applies.
  *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  "api repos/acme/shop"|"api repos/acme/blog") echo '{"full_name":"x"}' ;;
  *check-runs*) echo '{"check_runs":[]}' ;;
  */status*) echo '{"state":"success","statuses":[]}' ;;
  */commits/main*) echo '{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","commit":{"committer":{"date":"2026-01-01T00:00:00Z"},"message":"change"}}' ;;
  "api repos/acme/"*/*) exit 1 ;;
  "api repos/acme/"*) echo '{"full_name":"acme/x","default_branch":"main"}' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"cancel":true,"logs":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","repo":"acme/shop","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true},{"id":"p2","name":"blog","repo":"acme/blog","ref":"main","lastSha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","auto":false,"deployable":true}]'; }
zfake_has() { case "$1" in shop) echo p1;; blog) echo p2;; *) return 1;; esac; }
zfake_deploy_json() { echo "deploy $1" >> "$CALLS"; echo "{\"id\":\"dpl_$1\",\"state\":\"building\"}"; }
zfake_cancel() { echo "cancel $*" >> "$CALLS"; echo '{}'; }
zfake_status() { printf 'dpl_p1\tbuilding\tBUILDING\n'; }
zfake_latest() { printf 'dpl_p1\tbuilding\tBUILDING\n'; }
zfake_cli_latest() { case "${LATEST:-line}" in
  line) echo '{"id":"dpl_9","phase":"building","state":"BUILDING"}' ;;
  pretty) printf '{\n  "id": "dpl_9",\n  "phase": "queued",\n  "state": "QUEUED"\n}\n' ;;
  done) echo '{"id":"dpl_9","phase":"ready","state":"READY"}' ;;
  tab) printf 'dpl_9\tbuilding\tBUILDING\n' ;; esac; }
FAKE
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
fake() { bash "$app/deploys" "$@" $(yes_for "$@"); }
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
export CALLS="$tmp/calls"
calls() { sort "$CALLS" | tr '\n' ' '; }
reset() { : > "$CALLS"; : > "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_JOURNAL".* 2>/dev/null; }

rule() { echo '{"deny":[{"days":["fri"],"projects":["shop"],"reason":"payday"}]}' > "$DEPLOYS_CONFIG/window.json"; }

# --- --max: what cannot start is left out first, as in plan ---
sed -i.bak 's/"name":"shop",/"name":"shop","phase":"failed","latestSha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",/' "$app/providers/zfake.sh"
: > "$CALLS"
expect "plan --max 1 takes the project that can start" "$(fake plan --max 1 --json 2>/dev/null | jq -r '[.projects[] | select(.action != "would-skip") | .name] | join(" ")')" "blog"
fake deploy-changed --yes --max 1 >/dev/null 2>&1
expect "deploy-changed --max 1 takes the same one" "$(calls)" "deploy p2 "

# --- status counts as changed does ---
expect "status: both with changes" "$(fake status 2>/dev/null | tail -n 1)" "0 building, 2 with changes."
fake ignore shop >/dev/null 2>&1
expect "status: an ignored project is not with changes" "$(fake status 2>/dev/null | tail -n 1)" "0 building, 1 with changes."
expect "status --json: an ignored project is unchanged" "$(fake status --json 2>/dev/null | jq -r '[.[] | select(.changed) | .name] | join(" ")')" "blog"
fake ignore --undo shop >/dev/null 2>&1; rm -f "$DEPLOYS_CONFIG/ignored.json"
sed -i.bak 's|"repo":"acme/blog"|"repo":"acme/gone"|' "$app/providers/zfake.sh"
sed -i.bak 's|\*/commits/main\*)|*/acme/gone/*) exit 1 ;;\
  */commits/main*)|' "$tmp/bin/gh"
expect "status: a project of unknown state is said" "$(fake status 2>/dev/null | tail -n 1)" "0 building, 1 with changes, 1 unknown."

# --- forecasts: the spend covers complete days up to yesterday ---
lib() { ( export DEPLOYS_LIB=1; . "$root/deploys"; set +e; "$@" ); }
root="$PWD"
jan1=1798804800; jan11=1799668800   # 2027-01-01 and 2027-01-11, 12:00 UTC
expect "forecast: ten days of spend over ten days" "$(lib forecast_from $jan11 10 100 80 </dev/null | jq .projectedUsd)" 31
expect "forecast: unknown on the first day" "$(lib forecast_from $jan1 0 100 80 </dev/null | jq .projectedUsd)" null
expect "team budget: the same days" "$(echo '[{"spentUsd":10,"monthlyUsd":100}]' | lib tbudget_rows $jan11 80 | jq '.[0].projectedUsd')" 31
expect "team budget: unknown on the first day" "$(echo '[{"spentUsd":0,"monthlyUsd":100}]' | lib tbudget_rows $jan1 80 | jq '.[0].projectedUsd')" null

# --- costs: builds of the same days as the dollars; an incomplete count is said ---
builds() { ( vercel_call() { echo '{"deployments":[{"name":"web","created":1799582400000},{"name":"web","created":1798977600000}],"pagination":{}}'; }; . lib/cliout.sh
  b="$(costs_builds 2027-01-04 2027-01-11)"; [ "${2:-}" = "" ] || b='{"complete":false,"builds":[]}'
  jq -nc '[{day:"2027-01-03",total:1,build:1,projects:[{name:"web",build:1}]},{day:"2027-01-10",total:2,build:2,projects:[{name:"web",build:2}]}][]' |
    jq -s --argjson bc "$b" --arg from 2027-01-04 --arg off "" --argjson want 8 "$COSTS_JQ" | jq -r "$1" ); }
expect "costs: dollars and builds of the last 7 days only" "$(builds '.projects[] | "\(.build) \(.builds)"')" "2 1"
expect "costs: an incomplete count is said" "$(builds 'if .buildsComplete then "" else "incomplete" end' x)" "incomplete"
expect "costs: the text says it" "$( . lib/cliout.sh; echo '{"days":[],"months":[],"missingDays":0,"buildsComplete":false,"projects":[{"name":"web","build":1,"builds":3}]}' | jq -r "$COSTS_TEXT" | awk '/in 3 builds/ {n++} /could not be read in full/ {s++} END {print n+0 ":" s+0}')" "0:1"

# --- a required check on the second page ---
dead() { ( gh() { case "$*" in *protection*) echo late ;; *rules/*) : ;; *--paginate*check-runs*) printf 'early\nlate\n' ;; *check-runs*) echo early ;; esac; }; . lib/prsfix.sh; prs_dead_checks acme/shop main abc ); }
expect "dead checks: every page is read" "$(dead)" ""

# --- triggers: every page ---
pages() { lib eval 'vercel_call() { case "$1" in *until=*) echo "{\"deployments\":[{\"n\":\"two\"}],\"pagination\":{}}" ;; *) echo "{\"deployments\":[{\"n\":\"one\"}],\"pagination\":{\"next\":5}}" ;; esac; }; trig_vercel_rows() { jq -r ".deployments[].n"; }; trig_vercel 1 ""'; }
expect "triggers: the second page is read" "$(pages | tr '\n' ' ')" "one two "
full="$(jq -nc '[range(100) | {deploy:{createdAt:"2027-01-10T10:00:00.5Z"}}]')"
printf '%s' "$full" | lib trig_render_full srv1 1 "$tmp/full.out" >/dev/null
expect "triggers: a full Render page is said as unchecked" "$(jq -r .kind "$tmp/full.out" 2>/dev/null)" "unchecked"

# --- merges: local days across a clock change ---
printf '{"at":"2026-10-20T22:30:00Z","result":"live","repo":"acme/shop","prs":[{"n":7}]}\n' > "$DEPLOYS_JOURNAL"
echo '{}' > "$tmp/mc.json"; nov=1793880000   # 2026-11-05 12:00 UTC: after the clock went back
expect "merges: 00:30 local is that local day, not the one before" "$(TZ=Europe/Berlin lib eval "MERGES_CACHE='$tmp/mc.json'; merges_zone $nov; merges_report $nov 20 acme/shop acme" | jq -r '[.rows[] | select(.live > 0) | .date] | join(" ")')" "2026-10-21"
expect "merges: each day is asked with its own offset" "$(TZ=Europe/Berlin lib eval 'merges_local_day 2026-10-20; merges_range 2026-10-20; echo; merges_local_day 2026-10-25; merges_range 2026-10-25' | tr '\n' ' ')" "2026-10-20T00:00:00+02:00..2026-10-20T23:59:59+02:00 2026-10-25T00:00:00+02:00..2026-10-25T23:59:59+01:00"

echo; [ "$fails" = 0 ] && echo "cli-right-figures: all passed" || echo "cli-right-figures: $fails failed"
[ "$fails" = 0 ]
