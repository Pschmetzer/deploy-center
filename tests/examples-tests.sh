#!/bin/bash
# Tests for examples/: the ready-made config files and hooks (examples/config/validate.sh), the presets in
# examples/presets/ and the new hooks. A throwaway config folder; no network, no account, nothing is started.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
P=examples/presets

# 1. the existing validation script
out="$(sh examples/config/validate.sh 2>&1)"; rc=$?
expect "validate.sh passes" "$rc" 0
expect "validate.sh has no FAIL line" "$(printf '%s\n' "$out" | grep -c '^FAIL')" 0

# 2. presets: every JSON file parses, only made-up names
for f in "$P"/*/*.json; do
  expect "$f is JSON" "$(jq -e . "$f" >/dev/null 2>&1; echo $?)" 0
done
expect "the presets name no project outside example-*" \
  "$(for f in "$P"/*/deploy-center.json; do jq -r '.projects | keys[]' "$f"; done | grep -vc '^example-')" 0
expect "agency: 20 client sites" "$(jq '.projects | length' $P/agency/deploy-center.json)" 20
expect "agency: the sites are all different" "$(jq -r '.projects | keys[]' $P/agency/deploy-center.json | sort -u | wc -l | tr -d ' ')" 20

# 3. rules: known actions, known conditions, a condition on every deploy rule; checked by deploys itself
for r in "$P"/*/rules.json; do
  expect "$r: known actions" "$(jq -r 'all(.rules[]; .then as $t | ["deploy","hold","notify"] | index($t) != null)' "$r")" true
  expect "$r: every deploy rule has a condition" "$(jq -r 'all(.rules[]; .then != "deploy" or ((.when // {}) | length) > 0)' "$r")" true
  expect "$r: only known conditions" "$(jq -r '[.rules[].when // {} | keys[]] - ["projects","ciGreen","paths","onlyPaths","labels","minAgeHours","minAgeDays","minCommits","minPRs"] | length' "$r")" 0
done
expect "monorepo-previews: nothing deploys by itself" "$(jq -r '[.rules[].then] | unique | join(",")' $P/monorepo-previews/rules.json)" hold
expect "agency: the Render override only changes a number the rule has" \
  "$(jq -r '.overrides[] | keys - ["minAgeHours","minAgeDays","minCommits","minPRs","ciGreen","onlyPaths","paths","labels","skip"] | length' $P/agency/rules.json)" 0

# 4. budgets: what `deploys budget set` writes
for b in "$P"/*/budget.json; do
  expect "$b: number and boolean" "$(jq -r '(.monthlyUsd | type) == "number" and (.strict | type) == "boolean"' "$b")" true
done
expect "student: the smallest budget is strict" "$(jq -r '.strict' $P/student/budget.json)" true

# 5. windows, read by deploys at fixed times
win() {  # win <preset> <now> -> denied
  d="$tmp/w-$1"; mkdir -p "$d"; cp "$P/$1/window.json" "$d/window.json"
  DEPLOYS_CONFIG="$d" DEPLOYS_TESTING=1 DEPLOYS_NOW="$2" ./deploys window --json 2>/dev/null | jq -r '.denied'
}
expect "solo: 23:00 is closed" "$(win solo 'tue 23:00 2026-12-01')" true
expect "solo: 03:00 is closed" "$(win solo 'wed 03:00 2026-12-02')" true
expect "solo: 12:00 is open" "$(win solo 'wed 12:00 2026-12-02')" false
expect "student: 22:00 is open" "$(win student 'wed 22:00 2026-12-02')" false
expect "student: 23:30 is closed" "$(win student 'wed 23:30 2026-12-02')" true
expect "monorepo-previews: closed on a Wednesday noon" "$(win monorepo-previews 'wed 12:00 2026-12-02')" true
expect "monorepo-previews: closed on a Sunday" "$(win monorepo-previews 'sun 12:00 2026-12-06')" true

# 6. the shared config fits the schema (when python3 has jsonschema)
if python3 -I -c 'import jsonschema' 2>/dev/null; then
  for c in "$P"/*/deploy-center.json; do
    expect "$c fits the schema" "$(python3 -I -c 'import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[2])), json.load(open(sys.argv[1])))' docs/deploy-center.schema.json "$c" >/dev/null 2>&1; echo $?)" 0
  done
else echo "skip jsonschema checks (python3 jsonschema is not installed); scripts/check-schema.py below needs only python3"; fi
# 6b. the same with scripts/check-schema.py, which needs nothing installed: every example config, and made-up wrong ones
out="$(python3 -I scripts/check-schema.py --examples 2>&1)"; rc=$?
expect "every example config fits the schema (check-schema.py)" "$rc" 0
expect "check-schema.py looked at the examples" "$(printf '%s\n' "$out" | grep -c '^ok')" "$(find examples -name 'deploy-center*.json' | wc -l | tr -d ' ')"
printf '{"version": 1, "projects": {"app": {"branch": 5}}}' > "$tmp/bad1.json"
printf '{"version": 1, "nonsense": true}' > "$tmp/bad2.json"
printf '{"version": 1, "projects": {}}' > "$tmp/good.json"
expect "check-schema: a wrong type fails" "$(python3 -I scripts/check-schema.py "$tmp/bad1.json" >/dev/null 2>&1; echo $?)" 1
expect "check-schema: an unknown key fails" "$(python3 -I scripts/check-schema.py "$tmp/bad2.json" >/dev/null 2>&1; echo $?)" 1
expect "check-schema: a small valid file passes" "$(python3 -I scripts/check-schema.py "$tmp/good.json" >/dev/null 2>&1; echo $?)" 0

# 7. hooks: the backup and the smoke test, with the variables deploys sets
H=examples/config/hooks.d
cfg="$tmp/cfg"; mkdir -p "$cfg"; echo '{"monthlyUsd":5}' > "$cfg/budget.json"; echo '{"rules":[]}' > "$cfg/rules.json"
bk() { env -i PATH="$PATH" HOME="$tmp" DEPLOYS_CONFIG="$cfg" DEPLOY_BACKUP_DIR="$tmp/bk" DEPLOY_BACKUP_KEEP=2 DEPLOYS_PLATFORM=vercel DEPLOYS_PROJECT=example-web "$@" sh $H/pre-deploy-backup >/dev/null 2>&1; echo $?; }
expect "backup: exits 0" "$(bk)" 0
expect "backup: one tar with the settings" "$(tar -tf "$tmp"/bk/deploys-*.tar | sort | tr '\n' ' ')" "budget.json rules.json "
expect "backup: private (0600)" "$(ls -l "$tmp"/bk/deploys-*.tar | cut -c1-10)" "-rw-------"
# the names carry the time: a stand-in `date` gives each run a second of its own without waiting
mkdir -p "$tmp/clock"; printf '#!/bin/sh\necho "$FAKE_STAMP"\n' > "$tmp/clock/date"; chmod +x "$tmp/clock/date"
for n in 1 2 3; do bk PATH="$tmp/clock:$PATH" FAKE_STAMP="20991231T00000$n" >/dev/null; done
expect "backup: keeps only the newest 2" "$(ls "$tmp"/bk/deploys-*.tar | wc -l | tr -d ' ')" 2
expect "backup: stops the start when the folder cannot be made" "$(bk DEPLOY_BACKUP_DIR=/proc/nope/x)" 1
empty="$tmp/empty"; mkdir -p "$empty"
expect "backup: nothing to save is no error" "$(env -i PATH="$PATH" HOME="$tmp" DEPLOYS_CONFIG="$empty" sh $H/pre-deploy-backup >/dev/null 2>&1; echo $?)" 0

echo ok > "$tmp/example-web"
sm() { env -i PATH="$PATH" DEPLOYS_PLATFORM=vercel DEPLOYS_PROJECT=example-web DEPLOY_SMOKE_TRIES=2 DEPLOY_SMOKE_WAIT=0 "$@" sh $H/post-deploy-smoke >/dev/null 2>&1; echo $?; }
expect "smoke: does nothing without a URL" "$(sm)" 0
expect "smoke: a URL that answers (%s is the project)" "$(sm DEPLOY_SMOKE_URL="file://$tmp/%s")" 0
expect "smoke: a URL that does not answer says so with exit 1" "$(sm DEPLOY_SMOKE_URL="file://$tmp/missing-%s")" 1
expect "smoke: the hook reports on stderr" "$(env -i PATH="$PATH" DEPLOYS_PLATFORM=vercel DEPLOYS_PROJECT=example-web DEPLOY_SMOKE_TRIES=1 DEPLOY_SMOKE_URL="file://$tmp/nope" sh $H/post-deploy-smoke 2>&1 >/dev/null | grep -c 'did NOT answer')" 1

# 8. through hook_run: the backup runs as a pre-deploy hook, in a folder only you can write
hd="$tmp/hcfg/hooks.d"; mkdir -p "$hd"; chmod 700 "$hd"; cp $H/pre-deploy-backup "$hd/"; chmod 700 "$hd/pre-deploy-backup"
echo '{}' > "$tmp/hcfg/window.json"
res="$(DEPLOYS_LIB=1 DEPLOYS_CONFIG="$tmp/hcfg" DEPLOY_BACKUP_DIR="$tmp/hbk" bash -c '. ./deploys; hook_run pre-deploy vercel example-web abc1234; echo rc=$?' 2>&1)"
expect "hook_run: runs the backup and returns 0" "$(printf '%s\n' "$res" | grep -c 'rc=0')" 1
expect "hook_run: the tar is there" "$(ls "$tmp"/hbk/deploys-*.tar 2>/dev/null | wc -l | tr -d ' ')" 1

# 8b. deploys hooks test <name>: shows by default, runs just that one with --yes, and says when a pre-deploy hook would stop a start
printf '#!/bin/sh\necho "ran $DEPLOYS_HOOK $DEPLOYS_PROJECT $DEPLOYS_TARGET" >> "$HT_LOG"\nexit "${HT_RC:-0}"\n' > "$hd/pre-deploy-probe"
cp "$hd/pre-deploy-probe" "$hd/pre-deploy-probe2"; chmod 700 "$hd/pre-deploy-probe" "$hd/pre-deploy-probe2"
ht() { env HT_LOG="$tmp/ht.log" DEPLOYS_TESTING=1 DEPLOYS_CONFIG="$tmp/hcfg" ./deploys hooks test pre-deploy-probe "$@" 2>&1; }
: > "$tmp/ht.log"
expect "hooks test: without --yes nothing runs" "$(ht >/dev/null; wc -c < "$tmp/ht.log" | tr -d ' ')" 0
ht --yes >/dev/null
expect "hooks test: --yes runs only the named hook, with the sample environment" "$(cat "$tmp/ht.log")" "ran pre-deploy example-web production"
expect "hooks test: a failing pre-deploy hook says it would stop a start" "$(HT_RC=3 ht --yes | grep -c 'would stop a start')" 1
expect "hooks test: an unknown hook is refused" "$(DEPLOYS_CONFIG="$tmp/hcfg" ./deploys hooks test nope-hook --yes >/dev/null 2>&1; echo $?)" 1

# The Telegram bot stops before any request here (no chats listed); a trace must not have printed the token.
trace="$(TELEGRAM_BOT_TOKEN=1:SECRETTOKEN DEPLOYS_BOT_CHATS='' bash -x examples/telegram-waiting-bot.sh 2>&1)"
expect "telegram bot: bash -x does not print the token" "$(printf '%s\n' "$trace" | grep -c SECRETTOKEN)" 0

# The bot's api(): an empty body is `{}` (not `{\}` as `${2:-{\}}` gives under bash 3.2), and a 429 hands back the seconds Telegram asks for.
mkdir -p "$tmp/tgbin"
cat > "$tmp/tgbin/curl" <<'SH'
#!/bin/bash
cat > /dev/null
prev=""; for a in "$@"; do [ "$prev" = --data-binary ] && printf '%s' "$a" > "$TGBODY"; prev="$a"; done
if [ -n "${TG429:-}" ]; then printf '%s\n429' '{"ok":false,"error_code":429,"parameters":{"retry_after":17}}'; else printf '%s\n200' '{"ok":true,"result":[]}'; fi
SH
chmod +x "$tmp/tgbin/curl"
sed -n '/^api() {/,/^}/p' examples/telegram-waiting-bot.sh > "$tmp/tg-api.sh"
tgrun() { TGBODY="$tmp/tgbody" PATH="$tmp/tgbin:$PATH" TELEGRAM_BOT_TOKEN=1:fixture /bin/bash -c '. "$1"; shift; api "$@"; echo " rc=$?"' _ "$tmp/tg-api.sh" "$@"; }
tgrun getMe >/dev/null
expect "telegram bot: an empty body is {} (also under bash 3.2)" "$(cat "$tmp/tgbody")" "{}"
expect "telegram bot: a 429 hands back retry_after" "$(TG429=1 tgrun getUpdates '{"a":1}')" "17 rc=2"

# 9. post-deploy-github-deployment.sh: one deployment with a JSON body, then a status; a project not in the map is left alone
mkdir -p "$tmp/ghbin" "$tmp/ghcfg"
cat > "$tmp/ghbin/gh" <<'SH'
#!/bin/bash
echo "gh $*" >> "$GH_LOG"
case "$*" in *"/deployments -X POST --input -"*) cat >> "$GH_LOG"; echo 42 ;; esac
exit 0
SH
chmod +x "$tmp/ghbin/gh"
echo '{"example-web":"example-org/example-web"}' > "$tmp/ghcfg/github-deployments.json"
gd() { env -i PATH="$tmp/ghbin:$PATH" GH_LOG="$tmp/gh.log" DEPLOYS_CONFIG="$tmp/ghcfg" DEPLOYS_PLATFORM=vercel DEPLOYS_SHA=abc1234def "$@" bash examples/post-deploy-github-deployment.sh 2>/dev/null; }
: > "$tmp/gh.log"; gd DEPLOYS_PROJECT=example-web DEPLOYS_STATE=BUILDING DEPLOYS_TARGET=production
expect "github deployment: the body names the commit and the environment" "$(grep -o '"ref":"abc1234def","environment":"production"' "$tmp/gh.log" | wc -l | tr -d ' ')" 1
expect "github deployment: a status in_progress for deployment 42" "$(grep -c 'deployments/42/statuses -X POST -f state=in_progress' "$tmp/gh.log")" 1
: > "$tmp/gh.log"; gd DEPLOYS_PROJECT=example-web DEPLOYS_STATE=ERROR
expect "github deployment: a failed start is a failure" "$(grep -c 'state=failure' "$tmp/gh.log")" 1
: > "$tmp/gh.log"; gd DEPLOYS_PROJECT=other-app DEPLOYS_STATE=READY
expect "github deployment: a project not in the map makes no call" "$(wc -c < "$tmp/gh.log" | tr -d ' ')" 0

# 9b. post-deploy-grafana-annotation.sh: one POST, the token only on curl's stdin, https only; post-deploy-sentry-release.sh: a deploy on the sha
mkdir -p "$tmp/grbin"
cat > "$tmp/grbin/curl" <<'SH'
#!/bin/bash
echo "curl $*" >> "$GR_LOG"; cat >> "$GR_LOG"
prev=""; for a in "$@"; do [ "$prev" = --data-binary ] && case "$a" in @*) cat "${a#@}" >> "$GR_LOG"; echo >> "$GR_LOG" ;; *) printf '%s\n' "$a" >> "$GR_LOG" ;; esac; prev="$a"; done
printf '200'
SH
cat > "$tmp/grbin/sentry-cli" <<'SH'
#!/bin/bash
echo "sentry-cli $*" >> "$GR_LOG"
SH
chmod +x "$tmp/grbin/curl" "$tmp/grbin/sentry-cli"
gr() { env -i PATH="$tmp/grbin:$PATH" GR_LOG="$tmp/gr.log" DEPLOYS_PLATFORM=vercel DEPLOYS_PROJECT=example-web DEPLOYS_SHA=abc1234def "$@" bash "$EX"; }
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr GRAFANA_URL=https://grafana.example.test GRAFANA_TOKEN=glsa_fixture
expect "grafana: one call to /api/annotations" "$(grep -c 'grafana.example.test/api/annotations' "$tmp/gr.log")" 1
expect "grafana: the token is not on the command line" "$(grep '^curl ' "$tmp/gr.log" | grep -c glsa_fixture)" 0
expect "grafana: the text names the project and the commit" "$(grep -q 'example-web started on vercel, abc1234' "$tmp/gr.log" && echo yes)" yes
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr GRAFANA_URL=http://grafana.example.test GRAFANA_TOKEN=glsa_fixture
expect "grafana: an http address is refused, no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr
expect "grafana: without a URL and token it does nothing" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
: > "$tmp/gr.log"; EX=examples/post-deploy-sentry-release.sh gr DEPLOYS_TARGET=preview
expect "sentry: a deploy on the sha, in the environment" "$(grep -c 'sentry-cli releases deploys abc1234def new -e preview' "$tmp/gr.log")" 1
: > "$tmp/gr.log"; EX=examples/post-deploy-sentry-release.sh gr DEPLOYS_SHA='x; rm -rf /'
expect "sentry: a sha that is not hex makes no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0

# 9b2. notion and confluence: the notes as a page, the token only on curl's stdin, a preview makes none
printf '#!/bin/bash\necho "deploys $*" >> "$GR_LOG.args"\ncat "$GR_LOG.notes"\n' > "$tmp/grbin/deploys"
echo '{"commits":[{"sha":"fff9999","message":"feat: pushed since"},{"sha":"abc1234","message":"feat(web): Faster <search>"},{"sha":"0001111","message":"Fix login","pr":12}]}' > "$tmp/gr.log.notes"; chmod +x "$tmp/grbin/deploys"
nt() { : > "$tmp/gr.log"; EX=examples/post-deploy-notion.sh gr NOTION_TOKEN=ntn_fixture NOTION_DATABASE=01234567-89ab-cdef-0123-456789abcdef "$@" 2>/dev/null; }
nt; expect "notion: one page, a bullet per change after the commit" "$(grep '^{' "$tmp/gr.log" | jq -c '[(.children | length), .children[1].bulleted_list_item.rich_text[0].text.content, .parent.database_id]')" '[3,"Faster <search>","0123456789abcdef0123456789abcdef"]'
expect "notion: the changes of this project on this host" "$(tail -n 1 "$tmp/gr.log.args")" "deploys notes vercel:example-web --json"
cp "$tmp/gr.log.notes" "$tmp/gr.keep"; jq -nc '{commits: [range(0; 97) | {sha: "abc1234", message: ("x" * 1990)}]}' > "$tmp/gr.log.notes"
nt; expect "notion: a page longer than one argument may be goes out" "$(grep '^{' "$tmp/gr.log" | jq '.children | length')" 98
echo '{"commits":[{"sha":"fff9999","message":"other"}]}' > "$tmp/gr.log.notes"; nt; expect "notion: this commit is not in the list: no changes of another one" "$(grep '^{' "$tmp/gr.log" | jq '.children | length')" 1
mv "$tmp/gr.keep" "$tmp/gr.log.notes"
expect "notion: the token is not on the command line" "$(grep '^curl ' "$tmp/gr.log" | grep -c ntn_fixture)" 0
nt DEPLOYS_TARGET=preview; expect "notion: a preview makes no page" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
nt NOTION_DATABASE=../x; expect "notion: an odd database id makes no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
cf() { : > "$tmp/gr.log"; EX=examples/post-deploy-confluence.sh gr CONFLUENCE_URL=https://acme.example.test CONFLUENCE_USER=me@example.test CONFLUENCE_TOKEN=cf_fixture CONFLUENCE_SPACE=42 "$@" 2>/dev/null; }
cf CONFLUENCE_PARENT=7; expect "confluence: a page below the parent, text escaped" "$(grep '^{' "$tmp/gr.log" | jq -c '[.spaceId, .parentId, .body.value]')" '["42","7","<ul><li>Faster &lt;search&gt;</li><li>Fix login (#12)</li></ul>"]'
expect "confluence: the token is not on the command line" "$(grep '^curl ' "$tmp/gr.log" | grep -c cf_fixture)" 0
cf CONFLUENCE_URL=http://acme.example.test; expect "confluence: http is refused" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
# 9c. grafana: a long name is cut to 200 characters; pre-deploy-db-backup: an empty dump stops the deploy, age, keep days
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr DEPLOYS_PROJECT="$(printf 'p%.0s' $(seq 1 400))" GRAFANA_URL=https://grafana.example.test GRAFANA_TOKEN=glsa_fixture
expect "grafana: the text is at most 200 characters" "$(grep '^{' "$tmp/gr.log" | jq -r '.text | length')" 200
mkdir -p "$tmp/bk/bin" "$tmp/bk/out"
printf '#!/bin/bash\nfor a in "$@"; do case "$a" in --file=*) f="${a#--file=}" ;; esac; done\n[ -n "${BK_EMPTY:-}" ] && : > "$f" || echo data > "$f"\n' > "$tmp/bk/bin/pg_dump"
printf '#!/bin/bash\n[ -s "$2" ]\n' > "$tmp/bk/bin/pg_restore"
printf '#!/bin/bash\nwhile [ $# -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; *) i="$1" ;; esac; shift; done\ncp "$i" "$o"\n' > "$tmp/bk/bin/age"
chmod +x "$tmp/bk/bin/"*; : > "$tmp/bk/env"
bk() { env -i PATH="$tmp/bk/bin:/usr/bin:/bin" HOME="$tmp/bk" BACKUP_PROJECTS=example-web BACKUP_ENVFILE="$tmp/bk/env" BACKUP_DIR="$tmp/bk/out" DEPLOYS_PROJECT=example-web DEPLOYS_TARGET=production "$@" bash examples/pre-deploy-db-backup.sh >/dev/null 2>&1; }
bk; expect "backup: a readable dump is kept" "$(find "$tmp/bk/out" -mindepth 1 -maxdepth 1 -name '*.dump' | grep -c .)" 1
rm -f "$tmp/bk/out/"*; bk BK_EMPTY=1; expect "backup: an empty dump stops the deploy (exit 1), nothing kept" "$? $(ls "$tmp/bk/out" | wc -l | tr -d ' ')" "1 0"
rm -f "$tmp/bk/out/"*; bk BACKUP_AGE_RECIPIENT=age1abcdef; expect "backup: age leaves only the encrypted file" "$(ls "$tmp/bk/out" | sed 's/.*\.dump//' | tr '\n' ' ')" ".age "
touch -t 202001010000 "$tmp/bk/out/example-web-old.dump" "$tmp/bk/out/other-old.dump"
bk BACKUP_KEEP_DAYS=30; expect "backup: old backups of this project go, others stay" "$(find "$tmp/bk/out" -mindepth 1 -maxdepth 1 -name '*old*' | grep -c .)" 1

# 9d. grafana: a dashboard and a region; sentry: set-commits and finalize only when asked
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr GRAFANA_URL=https://grafana.example.test GRAFANA_TOKEN=glsa_fixture GRAFANA_DASHBOARD_UID=abc_12 GRAFANA_REGION_SECONDS=120
expect "grafana: dashboardUID and timeEnd are in the body" "$(grep -q '"timeEnd":' "$tmp/gr.log" && grep -q '"dashboardUID":"abc_12"' "$tmp/gr.log" && echo yes)" yes
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr GRAFANA_URL=https://grafana.example.test GRAFANA_TOKEN=glsa_fixture
expect "grafana: by default a point, no dashboard" "$(grep -c 'timeEnd\|dashboardUID' "$tmp/gr.log")" 0
: > "$tmp/gr.log"; EX=examples/post-deploy-grafana-annotation.sh gr GRAFANA_URL=https://grafana.example.test GRAFANA_TOKEN=glsa_fixture 'GRAFANA_DASHBOARD_UID=a/b'
expect "grafana: an odd dashboard UID makes no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
: > "$tmp/gr.log"; EX=examples/post-deploy-sentry-release.sh gr SENTRY_SET_COMMITS=1 SENTRY_FINALIZE=1
expect "sentry: set-commits --auto and finalize on the sha" "$(grep -c 'releases set-commits abc1234def --auto\|releases finalize abc1234def' "$tmp/gr.log")" 2
: > "$tmp/gr.log"; EX=examples/post-deploy-sentry-release.sh gr
expect "sentry: without the switches only the deploy" "$(grep -c 'set-commits\|finalize' "$tmp/gr.log")" 0

# 9e. sentry new issues: counts groups of the release, token only on stdin, rollback hint from the limit, https only
mkdir -p "$tmp/sibin"
cat > "$tmp/sibin/curl" <<'SH'
#!/bin/bash
echo "curl $*" >> "$GR_LOG"; cat >> "$GR_LOG"
cat "$SI_BODY"
SH
chmod +x "$tmp/sibin/curl"
si() { env -i PATH="$tmp/sibin:$PATH" GR_LOG="$tmp/gr.log" SI_BODY="$tmp/si.json" DEPLOYS_PROJECT=example-web DEPLOYS_SHA=abc1234def SENTRY_AUTH_TOKEN=sntrys_fixture SENTRY_ORG=example-org SENTRY_PROJECT=example-web "$@" bash examples/post-deploy-sentry-new-issues.sh 2>&1; }
jq -cn '[range(0;6) | {shortId: "EX-\(.)", title: "Error \(.)"}]' > "$tmp/si.json"
: > "$tmp/gr.log"; out="$(si)"
expect "sentry issues: asks for the release of the sha" "$(grep -c 'firstRelease%3Aabc1234def' "$tmp/gr.log")" 1
expect "sentry issues: the token is not on the command line" "$(grep '^curl ' "$tmp/gr.log" | grep -c sntrys_fixture)" 0
expect "sentry issues: six groups are counted" "$(printf '%s' "$out" | grep -c '6 new issue group')" 1
expect "sentry issues: six is over the default limit, a rollback is suggested" "$(printf '%s' "$out" | grep -c 'deploys rollback example-web')" 1
out="$(si SENTRY_ROLLBACK_AT=7)"
expect "sentry issues: under a higher limit no rollback hint" "$(printf '%s' "$out" | grep -c 'Roll back')" 0
echo '[]' > "$tmp/si.json"; out="$(si)"
expect "sentry issues: none is said as none" "$(printf '%s' "$out" | grep -c 'no new issue groups')" 1
echo '{"detail":"nope"}' > "$tmp/si.json"; out="$(si)"
expect "sentry issues: an error answer is no count" "$(printf '%s' "$out" | grep -c 'nothing counted')" 1
: > "$tmp/gr.log"; si SENTRY_URL=http://sentry.example.test >/dev/null
expect "sentry issues: an http address makes no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0
: > "$tmp/gr.log"; si DEPLOYS_SHA='x; rm' >/dev/null
expect "sentry issues: a sha that is not hex makes no call" "$(wc -c < "$tmp/gr.log" | tr -d ' ')" 0

# 10. the gh extension hands every argument to deploys, with source gh
printf '#!/bin/bash\necho "[$DEPLOYS_SOURCE] $*"\n' > "$tmp/ghbin/fake-deploys"; chmod +x "$tmp/ghbin/fake-deploys"
expect "gh deploys: arguments unchanged, source gh" "$(DEPLOYS_BIN="$tmp/ghbin/fake-deploys" bash integrations/gh-extension/gh-deploys explain "a b" --json)" "[gh] explain a b --json"

# 11. every example script parses (bash -n), is named in examples/README.md and keeps its token off the command line
for f in examples/*.sh; do
  b="$(basename "$f")"
  expect "$b parses (bash -n)" "$(bash -n "$f" 2>/dev/null; echo $?)" 0
  expect "$b is named in examples/README.md" "$(grep -c "($b)" examples/README.md | sed 's/^0$/0/;s/^[1-9].*/1/')" 1
done

# 11b. pre-deploy-perf-budget: a stand-in lighthouse; under the budget or unmeasured stops the start
mkdir -p "$tmp/lhbin"
# shellcheck disable=SC2183  # the format is the text of a script
printf '#!/bin/bash\n[ -z "${LH_FAIL:-}" ] || exit 1\nprintf %s "{\\"categories\\":{\\"performance\\":{\\"score\\":${LH_PERF:-0.9}},\\"accessibility\\":{\\"score\\":0.95}}}"\n' > "$tmp/lhbin/lighthouse"
chmod +x "$tmp/lhbin/lighthouse"
lh() { env -i PATH="$tmp/lhbin:$PATH" DEPLOYS_PROJECT=example-web PERF_URL=https://staging.example.test "$@" bash examples/pre-deploy-perf-budget.sh >/dev/null 2>&1; echo $?; }
expect "perf budget: met" "$(lh)" 0
expect "perf budget: performance under the minimum" "$(lh LH_PERF=0.79)" 1
expect "perf budget: accessibility under the minimum" "$(lh PERF_MIN_A11Y=96)" 1
expect "perf budget: not measured" "$(lh LH_FAIL=1)" 1
expect "perf budget: no address" "$(lh PERF_URL=)" 1
expect "perf budget: another project passes" "$(lh PERF_PROJECTS=other LH_PERF=0.1)" 0
expect "perf budget: a preview start passes" "$(lh DEPLOYS_TARGET=preview LH_PERF=0.1)" 0

# 12. the new post-deploy hooks: one POST each, secrets only on curl's stdin, odd input makes no call
mkdir -p "$tmp/hkbin"
cat > "$tmp/hkbin/curl" <<'SH'
#!/bin/bash
echo "curl $*" >> "$HK_LOG"; cat >> "$HK_LOG"
prev=""; for a in "$@"; do [ "$prev" = --data-binary ] && printf '%s\n' "$a" >> "$HK_LOG"; prev="$a"; done
printf '%s' "${HK_CODE:-202}"
SH
chmod +x "$tmp/hkbin/curl"
hk() { env -i PATH="$tmp/hkbin:$PATH" HK_LOG="$tmp/hk.log" DEPLOYS_PLATFORM=vercel DEPLOYS_PROJECT=example-web DEPLOYS_SHA=abc1234def "$@" bash "$EX" 2>&1; }
: > "$tmp/hk.log"; EX=examples/post-deploy-datadog-event.sh hk DD_API_KEY=ddfixture DD_SITE=datadoghq.eu >/dev/null
expect "datadog: one call to the EU site's events API" "$(grep -c 'api.datadoghq.eu/api/v1/events' "$tmp/hk.log")" 1
expect "datadog: the key is not on the command line" "$(grep '^curl ' "$tmp/hk.log" | grep -c ddfixture)" 0
expect "datadog: tags carry project and env" "$(grep -q '"project:example-web"' "$tmp/hk.log" && echo 1)" 1
: > "$tmp/hk.log"; EX=examples/post-deploy-datadog-event.sh hk DD_API_KEY=ddfixture DD_SITE='x.test/../evil' >/dev/null
expect "datadog: an odd site makes no call" "$(wc -c < "$tmp/hk.log" | tr -d ' ')" 0
expect "datadog: an error code is said, exit 0" "$(EX=examples/post-deploy-datadog-event.sh hk DD_API_KEY=ddfixture HK_CODE=403 | grep -c 'HTTP 403')" 1
: > "$tmp/hk.log"; EX=examples/post-deploy-honeycomb-marker.sh hk HONEYCOMB_API_KEY=hcfixture HONEYCOMB_DATASET=web-api >/dev/null
expect "honeycomb: one call to the dataset's markers" "$(grep -c '1/markers/web-api' "$tmp/hk.log")" 1
expect "honeycomb: the key is not on the command line" "$(grep '^curl ' "$tmp/hk.log" | grep -c hcfixture)" 0
: > "$tmp/hk.log"; EX=examples/post-deploy-honeycomb-marker.sh hk HONEYCOMB_API_KEY=hcfixture 'HONEYCOMB_DATASET=a/b' >/dev/null
expect "honeycomb: an odd dataset makes no call" "$(wc -c < "$tmp/hk.log" | tr -d ' ')" 0
: > "$tmp/hk.log"; EX=examples/post-deploy-cdn-purge.sh hk CF_ZONE_ID=0123abcd CF_API_TOKEN=cffixture >/dev/null
expect "cdn purge: the whole zone" "$(grep -q '"purge_everything":true' "$tmp/hk.log" && echo 1)" 1
expect "cdn purge: the token is not on the command line" "$(grep '^curl ' "$tmp/hk.log" | grep -c cffixture)" 0
: > "$tmp/hk.log"; EX=examples/post-deploy-cdn-purge.sh hk CF_ZONE_ID=0123abcd CF_API_TOKEN=cffixture CDN_PURGE_URLS='https://example.test/a https://example.test/b' >/dev/null
expect "cdn purge: the listed URLs only" "$(grep -q '"files":\["https://example.test/a","https://example.test/b"\]' "$tmp/hk.log" && echo 1)" 1
: > "$tmp/hk.log"; EX=examples/post-deploy-cdn-purge.sh hk CF_ZONE_ID=0123abcd CF_API_TOKEN=cffixture DEPLOYS_TARGET=preview >/dev/null
expect "cdn purge: a preview start purges nothing" "$(wc -c < "$tmp/hk.log" | tr -d ' ')" 0
: > "$tmp/hk.log"; EX=examples/post-deploy-cdn-purge.sh hk CF_ZONE_ID=0123abcd CF_API_TOKEN=cffixture CDN_PURGE_PROJECTS='other-app' >/dev/null
expect "cdn purge: a project not on the list purges nothing" "$(wc -c < "$tmp/hk.log" | tr -d ' ')" 0
: > "$tmp/hk.log"; EX=examples/post-deploy-indexnow.sh hk INDEXNOW_HOST=www.example.test INDEXNOW_KEY=abc123 >/dev/null
expect "indexnow: one call with host and key in the body" "$(grep -q '"host":"www.example.test","key":"abc123"' "$tmp/hk.log" && echo 1)" 1
: > "$tmp/hk.log"; EX=examples/post-deploy-indexnow.sh hk INDEXNOW_HOST=www.example.test INDEXNOW_KEY=abc123 INDEXNOW_URLS='https://other.example.test/x' >/dev/null
expect "indexnow: a URL on another host makes no call" "$(wc -c < "$tmp/hk.log" | tr -d ' ')" 0

# 13. pre-deploy-migration-check.sh: a stand-in npx and rails
mkdir -p "$tmp/mg/prisma" "$tmp/mg/bin" "$tmp/mgrails/bin" "$tmp/mgbin"
: > "$tmp/mg/prisma/schema.prisma"
printf '#!/bin/bash\n[ "${MG_PENDING:-0}" = 1 ] && exit 1\nexit 0\n' > "$tmp/mgbin/npx"; chmod +x "$tmp/mgbin/npx"
printf '#!/bin/bash\nif [ "${MG_PENDING:-0}" = 1 ]; then printf "  down  20260101000000  Add things\\n"; else printf "   up  20260101000000  Add things\\n"; fi\n' > "$tmp/mgrails/bin/rails"; chmod +x "$tmp/mgrails/bin/rails"
mg() { env -i PATH="$tmp/mgbin:$PATH" DEPLOYS_PROJECT=example-web "$@" bash examples/pre-deploy-migration-check.sh >/dev/null 2>&1; echo $?; }
expect "migration check: prisma, nothing pending" "$(mg MIGRATION_DIR="$tmp/mg")" 0
expect "migration check: prisma, pending stops the start" "$(mg MIGRATION_DIR="$tmp/mg" MG_PENDING=1)" 1
expect "migration check: rails, a down migration stops the start" "$(mg MIGRATION_DIR="$tmp/mgrails" MIGRATION_KIND=rails MG_PENDING=1)" 1
expect "migration check: rails, all up" "$(mg MIGRATION_DIR="$tmp/mgrails" MIGRATION_KIND=rails)" 0
expect "migration check: a preview start is not checked" "$(mg MIGRATION_DIR="$tmp/mg" MG_PENDING=1 DEPLOYS_TARGET=preview)" 0
expect "migration check: no known app is no refusal" "$(mg MIGRATION_DIR="$tmp")" 0

# 10b. gh deploys pr <n>: pr-lead for the repo of --repo, gh or the origin remote
expect "gh deploys pr: --repo and a number" "$(DEPLOYS_BIN="$tmp/ghbin/fake-deploys" bash integrations/gh-extension/gh-deploys pr '#42' --repo example-org/example-web)" "[gh] pr-lead example-org/example-web#42"
expect "gh deploys pr: a number is required" "$(DEPLOYS_BIN="$tmp/ghbin/fake-deploys" bash integrations/gh-extension/gh-deploys pr x --repo a/b 2>&1 >/dev/null | grep -c 'pull request number')" 1
expect "gh deploys pr: an odd repo is refused" "$(DEPLOYS_BIN="$tmp/ghbin/fake-deploys" bash integrations/gh-extension/gh-deploys pr 1 --repo 'a/b;c' 2>&1 >/dev/null | grep -c 'no GitHub repository')" 1
mkdir -p "$tmp/ghrepo"; git -C "$tmp/ghrepo" init -q; git -C "$tmp/ghrepo" remote add origin git@github.com:example-org/example-api.git
expect "gh deploys pr: without gh, the origin remote names the repo" "$(cd "$tmp/ghrepo" && PATH="/usr/bin:/bin" DEPLOYS_BIN="$tmp/ghbin/fake-deploys" bash "$OLDPWD/integrations/gh-extension/gh-deploys" pr 7)" "[gh] pr-lead example-org/example-api#7"

# 11. bot-only.sh, plan-comment.sh and claude-session-start.sh, with a fake `deploys`
mkdir -p "$tmp/fx11"
cat > "$tmp/fx11/deploys" <<'FAKE'
#!/bin/bash
case "$1" in
  changed) echo '[{"name":"example-api","repo":"example-org/api","lastSha":"a1","ref":"main"},{"name":"example-web","repo":"example-org/web","lastSha":"b2","ref":"main"},{"name":"example-odd","repo":"","lastSha":"","ref":"main"}]' ;;
  details) case "$2" in example-org/api) echo '{"commits":[{"bot":true},{"bot":true}]}' ;; example-org/web) echo '{"commits":[{"bot":true},{"bot":false}]}' ;; *) exit 1 ;; esac ;;
  perf) echo "level green"; echo "load 1.0" ;;
esac
FAKE
chmod +x "$tmp/fx11/deploys"
expect "bot-only: bot-only, mixed and unreadable are told apart" "$(DEPLOYS="$tmp/fx11/deploys" bash examples/bot-only.sh)" '{"botOnly":["example-api"],"other":["example-web"],"unknown":["example-odd"]}'
mkdir -p "$tmp/fx11/cfg"
DEPLOYS="$tmp/fx11/deploys" DEPLOYS_CONFIG="$tmp/fx11/cfg" bash examples/bot-only.sh --hold >/dev/null
expect "bot-only --hold: only the bot-only one is held back" "$(jq -c . "$tmp/fx11/cfg/ignored.json")" '["example-api"]'
rm -f "$tmp/fx11/cfg/ignored.json"; DEPLOYS="$tmp/fx11/deploys" DEPLOYS_CONFIG="$tmp/fx11/cfg" bash examples/bot-only.sh --only >/dev/null
expect "bot-only --only: everything else is held back, an unreadable one too" "$(jq -c . "$tmp/fx11/cfg/ignored.json")" '["example-odd","example-web"]'
expect "bot-only: an odd option is refused" "$(DEPLOYS="$tmp/fx11/deploys" bash examples/bot-only.sh --x >/dev/null 2>&1; echo $?)" 1
plan='{"projects":[{"name":"ex|ample_api","platform":"vercel","action":"deploy","usd":0.5},{"name":"example-web","platform":"render","action":"would-skip","usd":0}],"total":{"builds":1,"usd":0.5},"window":{"denied":false}}'
pc="$(bash examples/plan-comment.sh <<<"$plan")"
expect "plan-comment: the marker is the first line" "$(printf '%s\n' "$pc" | head -n 1)" "<!-- deploy-center-plan -->"
expect "plan-comment: a name cannot break the table" "$(printf '%s\n' "$pc" | grep -c 'ex\\|ample\\_api')" 1
expect "plan-comment: one build and its price" "$(printf '%s\n' "$pc" | grep -c '\*\*1 build\*\*, about \*\*\$0.50\*\*')" 1
expect "plan-comment: a skipped project shows no price" "$(printf '%s\n' "$pc" | grep -c 'left out (would-skip) | – |')" 1
expect "plan-comment: input that is no plan is refused" "$(echo '{}' | bash examples/plan-comment.sh >/dev/null 2>&1; echo $?)" 1
ss="$(cd "$tmp" && DEPLOYS="$tmp/fx11/deploys" bash "$OLDPWD/examples/claude-session-start.sh" </dev/null)"
expect "session-start: the Mac level comes from deploys perf status" "$(printf '%s\n' "$ss" | grep -c 'level green')" 1
expect "session-start: without git or deploys it prints nothing and exits 0" "$(cd "$tmp" && PATH=/usr/bin:/bin DEPLOYS=none-here bash "$OLDPWD/examples/claude-session-start.sh" </dev/null; echo "rc=$?")" "rc=0"

# post-deploy-diary.sh: one line per start in the day's note; nothing without a folder.
mkdir -p "$tmp/diary"
DIARY_DIR="$tmp/diary" DEPLOYS_PROJECT=$'web\n- forged' DEPLOYS_PLATFORM=vercel DEPLOYS_SHA=abcdef0123 bash examples/post-deploy-diary.sh 2>/dev/null
DIARY_DIR="$tmp/diary" DEPLOYS_PROJECT=api DEPLOYS_PLATFORM=render DEPLOYS_SHA='' bash examples/post-deploy-diary.sh 2>/dev/null
expect "diary: a line per start, a line break in a name stays in it" "$(cat "$tmp"/diary/????-??-??.md | sed 's/^- ..:.. /T /')" \
  $'T web- forged started on vercel, abcdef0\nT api started on render'
expect "diary: without a folder it does nothing" "$(DIARY_DIR="$tmp/none" bash examples/post-deploy-diary.sh >/dev/null 2>&1; echo "$?:$([ -e "$tmp/none" ] && echo made)")" "0:"

# autofix-hourly.yml: its Autofix step, with a stand-in CLI that says what it was asked. Only AUTOFIX_ON=true
# (or a manual run with dry run off) may hand over or deploy.
awk '/- name: Autofix$/ {f=1} f && /run: \|/ {r=1; next} r && /^      [#-]/ {exit} r {sub(/^          /, ""); print}' examples/autofix-hourly.yml > "$tmp/autofix-step.sh"
mkdir -p "$tmp/afbin"; printf '#!/bin/bash\necho "$*"\n' > "$tmp/afbin/deploys"; chmod +x "$tmp/afbin/deploys"
step() { PATH="$tmp/afbin:$PATH" DEPLOYS_CONFIG="$tmp/afcfg" ROUTINE=trig_x EVENT="$1" ON="$2" DRY_RUN="$3" bash "$tmp/autofix-step.sh" | tail -n 1; }
expect "autofix workflow: the schedule without AUTOFIX_ON only shows" "$(step schedule '' '')" "autofix --dry-run"
expect "autofix workflow: the schedule with AUTOFIX_ON=true runs" "$(step schedule true '')" "autofix"
expect "autofix workflow: a manual dry run stays dry, AUTOFIX_ON or not" "$(step workflow_dispatch true true)" "autofix --dry-run"
expect "autofix workflow: a manual run with dry run off runs" "$(step workflow_dispatch '' false)" "autofix"
# shellcheck disable=SC1007  # an empty value on purpose
expect "autofix workflow: preview builds of main are off, the routine is set" \
  "$(PATH="$tmp/afbin:$PATH" DEPLOYS_CONFIG="$tmp/afcfg" ROUTINE=trig_x EVENT=schedule ON= bash "$tmp/autofix-step.sh" | head -n 2 | tr '\n' ' ')" "autofix main off autofix routine trig_x "
# The same two settings against the real CLI, in a throwaway config folder.
DEPLOYS_CONFIG="$tmp/afreal" ./deploys autofix main off >/dev/null 2>&1; rc=$?
DEPLOYS_CONFIG="$tmp/afreal" ./deploys autofix routine trig_x >/dev/null 2>&1
expect "autofix workflow: the CLI takes both settings" "$rc:$?:$(jq -r .on "$tmp/afreal/autofix-main-on.json"):$(cat "$tmp/afreal/autofix-routine")" "0:0:false:trig_x"

# examples/starter/: copies of the examples above, and a workflow of it runs only once its variable is set.
S=examples/starter
for w in daily-deploy claude-pr-ship-check; do
  expect "starter: $w is the example plus its switch" "$(sed -E '/vars\.(DAILY_DEPLOY|SHIP_CHECK)/d' $S/.github/workflows/$w.yml | cmp - examples/$w.yml 2>&1)" ""
done
expect "starter: the schedule waits for DAILY_DEPLOY" "$(grep -Fxc "    if: github.event_name == 'workflow_dispatch' || vars.DAILY_DEPLOY == 'true'" $S/.github/workflows/daily-deploy.yml)" 1
expect "starter: the comment waits for SHIP_CHECK" "$(grep -Fxc "      vars.SHIP_CHECK == 'true' &&" $S/.github/workflows/claude-pr-ship-check.yml)" 1
expect "starter: renovate.json is the example's" "$(cmp $S/renovate.json examples/renovate.json 2>&1)" ""

[ "$fails" = 0 ] && { echo "all example tests passed"; exit 0; } || { echo "$fails failed"; exit 1; }
