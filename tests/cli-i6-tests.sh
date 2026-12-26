#!/bin/bash
# docs/IDEEN-6.md section 3, rounds of this list: autofix on every host with build logs, errors as JSON with
# --json, Linux notifications, the Vercel dashboard address, costs and github-budget for people. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"

# 345: a host with build logs counts with phase failed; one without logs (the hook) does not.
rule="$( (DEPLOYS_LIB=1 . ./deploys; af_rule; printf '%s' "$AUTOFIX_FAILED") )"
expect "autofix: a failed Railway build counts" "$(jq -n '{platform:"railway", phase:"failed"}' | jq "$rule")" true
expect "autofix: a Railway build that is ready does not" "$(jq -n '{platform:"railway", phase:"ready"}' | jq "$rule")" false
expect "autofix: a failed hook (no logs) does not" "$(jq -n '{platform:"hook", phase:"failed"}' | jq "$rule")" false
expect "autofix: Vercel ERROR still counts" "$(jq -n '{platform:"vercel", latestState:"ERROR"}' | jq "$rule")" true
expect "autofix --only takes railway" "$( (DEPLOYS_LIB=1 . ./deploys; af_platform_ok railway && echo yes) )" yes
expect "autofix --only refuses the hook" "$( (DEPLOYS_LIB=1 . ./deploys; af_platform_ok hook || echo no) )" no

# costs by kind of service: summed over the window; "new" is billed only in the newer half; $0 rows do not count.
cat > "$tmp/bin/vercel" <<'SH'
#!/bin/bash
case "$*" in
  *billing/charges?from=2026-03-09*) printf '%s\n' '{"BilledCost":1,"ServiceName":"Functions"}' '{"BilledCost":3,"ServiceName":"AI Gateway"}' '{"BilledCost":0,"ServiceName":"Blob"}' ;;
  *billing/charges*) echo '{"BilledCost":1,"ServiceName":"Functions"}' ;;
  *) echo '{"deployments":[]}' ;;
esac
SH
chmod +x "$tmp/bin/vercel"
out="$(PATH="$tmp/bin:$PATH" VERCEL_TOKEN=t DEPLOYS_VERCEL_TEAM=team_x DEPLOYS_TEST_TODAY=2026-03-10 bash deploys costs 4 --json 2>/dev/null)"
expect "costs: per kind of service" "$(jq -c '.services | map([.name, .cost])' <<<"$out")" '[["Functions",4],["AI Gateway",3]]'
expect "costs: a kind that appeared is new" "$(jq -c .newServices <<<"$out")" '["AI Gateway"]'

# 303: --json errors are JSON on stdout too (the text stays on stderr).
out="$(bash deploys costs abc --json 2>/dev/null)"; rc=$?
expect "costs abc --json: usage error as JSON, exit 2" "$rc:$(printf '%s' "$out" | jq -r .error.code)" "2:usage"
expect "without --json: nothing on stdout" "$(bash deploys costs abc 2>/dev/null)" ""

# 305: piped, github-budget and costs stay JSON (for_people only talks to a terminal).
expect "for_people: a pipe gets the JSON" "$( (DEPLOYS_LIB=1 . ./deploys; echo '{"a":1}' | for_people '"text"') )" '{"a":1}'

# 377: notify-send on Linux when there is a display and no command of your own.
cat > "$tmp/bin/notify-send" <<'SH'
#!/bin/bash
printf '%s|' "$@" > "$NS_OUT"
SH
chmod +x "$tmp/bin/notify-send"
( export PATH="$tmp/bin:$PATH" NS_OUT="$tmp/ns" DISPLAY=:0; unset DEPLOYS_NOTIFY_CMD
  DEPLOYS_LIB=1 . ./deploys; command -v osascript >/dev/null 2>&1 || af_notify "web is live" >/dev/null )
if command -v osascript >/dev/null 2>&1; then ok "notify-send: skipped on macOS"
else expect "notify-send gets the message as an argument" "$(cat "$tmp/ns" 2>/dev/null)" "-a|Deploy Center|Deploy Center|web is live|"; fi

# 350: the dashboard slug is read once and kept with its team.
calls="$tmp/calls"
( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh
  vercel_team() { echo team_abc; }
  vercel_call() { echo "$1" >> "$calls"; echo '{"slug":"example-team"}'; }
  vercel_slug; vercel_slug ) > "$tmp/slug"
expect "vercel_slug: the team slug, twice" "$(tr '\n' ' ' < "$tmp/slug")" "example-team example-team "
expect "vercel_slug: asked once" "$(wc -l < "$calls" | tr -d ' ')" 1
( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh
  vercel_team() { echo team_other; }
  vercel_call() { echo '{"slug":"bad slug/"}'; }
  printf '[%s]' "$(vercel_slug)" ) > "$tmp/slug2"
expect "vercel_slug: another team asks again, an odd slug is dropped" "$(cat "$tmp/slug2")" "[]"

# 576 (round 2): the journal notes where a start came from (DEPLOYS_SOURCE), one short word or nothing.
jr() { ( DEPLOYS_LIB=1 . ./deploys; DEPLOYS_SOURCE="$1" journal_add vercel shop started "x" ) 2>/dev/null; tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.source // "none"'; }
expect "journal: source mcp" "$(jr mcp)" mcp
expect "journal: an odd source is left out" "$(jr 'Bad Word!')" none
expect "journal: no source, no field" "$(jr '')" none

# Round 4 (section 7): risk reads the added lines of the diff.
kinds() { ( DEPLOYS_LIB=1 . ./deploys; jq -c "$RISK_DEF"' risk | [.reasons[].kind]' ) <<<"$1"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }
k="$(kinds '{"files":[{"filename":"db/migrations/2_x.sql","patch":"@@\n+ALTER TABLE users DROP COLUMN legacy;"}]}')"
has "841: DROP COLUMN in a migration is destructive" "$k" '"destructive"'
k="$(kinds '{"files":[{"filename":"db/migrations/2_x.sql","patch":"@@\n+-- DROP TABLE x;\n+CREATE TABLE y (id int);"}]}')"
hasnt "841: a commented DROP is not" "$k" destructive
k="$(kinds '{"files":[{"filename":"db/migrations/3_x.sql","patch":"@@\n+ALTER TABLE t ADD COLUMN c int NOT NULL;"}]}')"
has "841: NOT NULL without a default is destructive" "$k" destructive
k="$(kinds '{"files":[{"filename":"db/migrations/3_x.sql","patch":"@@\n+ALTER TABLE t ADD COLUMN c int NOT NULL DEFAULT 0;"}]}')"
hasnt "841: NOT NULL with a default is not" "$k" destructive
mt() { ( DEPLOYS_LIB=1 . ./deploys; jq -r "$RISK_DEF"' risk | .reasons[] | select(.kind == "migrations") | .text' ) <<<"$1"; }
expect "migration text names the tables" "$(mt '{"files":[{"filename":"db/migrations/4_x.sql","patch":"@@\n+CREATE TABLE IF NOT EXISTS \"public\".\"orders\" (id int);\n+-- DROP TABLE hidden;\n+ALTER TABLE users ADD COLUMN c int;"}]}')" "database migrations: db/migrations/4_x.sql (tables: orders, users)"
expect "migration text without a patch stays as it was" "$(mt '{"files":[{"filename":"db/migrations/4_x.sql"}]}')" "database migrations: db/migrations/4_x.sql"
k="$(kinds '{"files":[{"filename":".github/workflows/ship.yml","patch":"@@\n+      - run: npx vercel deploy --prod"}]}')"
has "844: a workflow step with vercel --prod" "$k" selfdeploy
k="$(kinds '{"files":[{"filename":".github/workflows/ship.yml","patch":"@@\n+      - run: curl -X POST https://api.render.com/deploy/srv-x?key=y"}]}')"
has "844: a workflow that calls a deploy hook" "$k" selfdeploy
k="$(kinds '{"files":[{"filename":".github/workflows/test.yml","patch":"@@\n+      - run: npm test"}]}')"
hasnt "844: a test workflow is not" "$k" selfdeploy
# IDEEN-44-big #3: one list of deploy commands for selfdeploy and `deploys triggers`.
k="$(kinds '{"files":[{"filename":".github/workflows/ship.yml","patch":"@@\n+      - run: npx wrangler pages deploy dist"}]}')"
has "44-3: wrangler (from the triggers list) is selfdeploy too" "$k" selfdeploy
k="$(kinds '{"files":[{"filename":".github/workflows/ship.yml","patch":"@@\n+      - run: DOCTL apps create-deployment 123"}]}')"
has "44-3: doctl, any case" "$k" selfdeploy
wre() { ( DEPLOYS_LIB=1 . ./deploys; printf '%s\n' "$1" | grep -ciE "$WORKFLOW_DEPLOY_RE" ); }
expect "44-3: triggers knows railway up (from the risk list)" "$(wre '        run: railway up --service web')" 1
expect "44-3: triggers knows flyctl deploy" "$(wre '        run: flyctl deploy --remote-only')" 1
expect "44-3: a plain build is no deploy" "$(wre '        run: npm run build')" 0
expect "840: a lockfile alone" "$(kinds '{"files":[{"filename":"package-lock.json"}]}')" '["lockfile","lockonly"]'
expect "840: lockfile and manifest" "$(kinds '{"files":[{"filename":"package-lock.json"},{"filename":"package.json"}]}')" '["lockfile"]'
k="$(kinds '{"base_commit":{"sha":"abcdef1234"},"commits":[{"sha":"9999999aa","commit":{"message":"Revert\n\nThis reverts commit abcdef1234."}}],"files":[{"filename":"a.js"}]}')"
has "846: a revert of the live commit" "$k" revert
k="$(kinds '{"base_commit":{"sha":"abcdef1234"},"commits":[{"sha":"9999999aa","commit":{"message":"This reverts commit 1234567."}}],"files":[{"filename":"a.js"}]}')"
hasnt "846: a revert of another commit is not" "$k" revert
has "857: an OpenAPI file that loses lines" "$(kinds '{"files":[{"filename":"api/openapi.yaml","deletions":3}]}')" api
hasnt "857: one that only grows" "$(kinds '{"files":[{"filename":"api/openapi.yaml","deletions":0,"additions":3}]}')" api
expect "841: destructive makes it red" "$( (DEPLOYS_LIB=1 . ./deploys; jq -r "$RISK_DEF"' risk | .level') <<<'{"files":[{"filename":"db/migrations/2_x.sql","patch":"@@\n+TRUNCATE TABLE logs;"}]}')" red

# 917: health-paths judges an answer.
hpj() { ( DEPLOYS_LIB=1 . ./deploys; . lib/x-health-paths.sh; hp_judge "$@" | jq -r .ok ); }
expect "917: 200 JSON counts" "$(hpj 200 application/json 15 '{"ok":true}')" true
expect "917: an HTML page does not" "$(hpj 200 text/html 900 '<!doctype html>')" false
expect "917: a 404 does not" "$(hpj 404 text/plain 9 'not found')" false
expect "917: a large body does not" "$(hpj 200 text/plain 50000 'x')" false
expect "917: --path must start with /" "$(bash deploys health-paths --path x 2>&1 >/dev/null | head -n 1)" "Error: --path takes a path that starts with /"

# 872: autofix-stale lists an open autofix PR whose project went green after it was opened.
afs="$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-autofix-stale.sh
  afs_from '[{"platform":"vercel","name":"shop","repo":"acme/shop","phase":"ready","lastAt":1800000000},{"platform":"vercel","name":"blog","repo":"acme/blog","phase":"failed","lastAt":1800000000}]' \
    '{"acme/shop":[{"number":7,"title":"autofix(shop): x","html_url":"u","created_at":"2026-01-01T00:00:00Z","head":{"ref":"claude/autofix-shop-abc1234"}},{"number":8,"title":"other","html_url":"u","created_at":"2026-01-01T00:00:00Z","head":{"ref":"feature"}},{"number":9,"title":"autofix(shop): y","html_url":"u","created_at":"2027-12-01T00:00:00Z","head":{"ref":"claude/autofix-shop-def5678"}}],"acme/blog":[{"number":3,"title":"autofix(blog): z","html_url":"u","created_at":"2026-01-01T00:00:00Z","head":{"ref":"claude/autofix-blog-1"}}]}' ) )"
expect "872: only the PR opened before the green deploy, on a green project" "$(jq -c '[.stale[].number]' <<<"$afs")" "[7]"

# 901: streak names the round number reached.
( DEPLOYS_LIB=1 . ./deploys; now=$(date +%s)
  for i in $(seq 1 10); do jq -nc --argjson t "$((now - 3600 * (20 - i)))" '{t:$t, at:($t | todate), platform:"vercel", name:"shop", result:"live"}'; done > "$tmp/streak.jsonl"
  streak_from "$now" 30 "" < "$tmp/streak.jsonl" | tee "$tmp/streak.json" | streak_print ) > "$tmp/streak.txt" 2>&1
expect "901: milestone in the JSON" "$(jq -c '.projects[0] | [.current, .milestone]' "$tmp/streak.json" 2>/dev/null)" "[10,10]"
has "901: praised in the text" "$(cat "$tmp/streak.txt")" "10 in a row!"

# 949: details names issue keys from the commit messages (UTF-8 and SHA-256 are no issues).
expect "949: issue keys" "$(sed -n 's/.*issues:\(.*\]\)),$/\1/p' lib/cmd-details.sh | head -n 1 | sed 's/^(//' | { read -r f; jq -c ". as \$c | ($f)" <<<'{"commits":[{"commit":{"message":"Fix login (ENG-123), UTF-8, SHA-256, PROJ-9"}}]}'; })" '["ENG-123","PROJ-9"]'

# IDEEN-11 (round 5): small CLI fixes.
mk() { ( DEPLOYS_LIB=1 . ./deploys; printf '%s\n' "$1" | af_mask ); }
expect "421: a URL password with no user is masked" "$(mk 'redis://:hunter2pw@cache:6379')" 'redis://:[masked]@cache:6379'
expect "420: a Groq key is masked" "$(mk 'gsk_abcdefghijklmnopqrstuvwx')" '[masked]'
expect "420: a Fly token is masked" "$(mk 'FlyV1 fm2_lJPECAAAAAAAAbcdefghijklmnop')" '[masked]'
expect "420: a Notion token is masked" "$(mk 'ntn_abcdefghijklmnopqrstuvwx1')" '[masked]'
# Only where there is no launchd: on a Mac job_on would write a real LaunchAgent.
if ! command -v launchctl >/dev/null 2>&1; then
  cron="$( (DEPLOYS_LIB=1 . ./deploys; job_on t.x 600 X 'note' '50% done' ) 2>/dev/null | tail -n 1)"
  has "405: a % in the cron line is escaped" "$cron" '50\% done'
fi
mkdir -p "$tmp/repo-l" "$tmp/repo-p" "$tmp/repo-s" "$tmp/repo-n"; touch "$tmp/repo-l/lefthook.yml" "$tmp/repo-p/.pre-commit-config.yaml"; echo '{"simple-git-hooks":{}}' > "$tmp/repo-s/package.json"
expect "464: hook managers are told apart" "$( (DEPLOYS_LIB=1 . ./deploys; for r in l p s n; do printf '%s,' "$(hooks_manager "$tmp/repo-$r")"; done) )" "lefthook,pre-commit,simple-git-hooks,,"
h="$(bash deploys deploy-changed --help)"
has "410: --help shows the lines that continue a command" "$h" "[--skip-failed]"
has "--help: the options of the command, once each" "$(bash deploys rollback --help)" "Options: --yes --dry-run --to --wait --timeout --json"
hasnt "410: and not the next command" "$h" "deploys plan"

expect "437: where --json" "$(bash deploys where --json 2>/dev/null | jq -r '.config')" "$DEPLOYS_CONFIG"
expect "437: readonly --json" "$(bash deploys readonly --json | jq -c .)" '{"readonly":false,"from":null}'
expect "437: ai model --json" "$(bash deploys ai model --json | jq -r '.models | length > 0')" true
expect "512: a list reads ignored.json, writes none" "$(ls "$DEPLOYS_CONFIG"/ignored.json 2>/dev/null | wc -l | tr -d ' ')" 0
expect "497: ci <project> with no repo known says so" "$(bash deploys ci nosuchproject 2>&1 | head -n 1)" "Error: Give the repo as owner/name, or a project with a known repo (deploys list)"

# IDEEN-11 integrations: webhook texts.
expect "704: user:password@ before the host is not the host" "$( (. integrations/lib/post.sh; webhook_format 'https://u:p@hooks.slack.com/services/x') )" slack
expect "703: Google Chat: <url|text> in a text is no link" "$( (. integrations/lib/post.sh; webhook_body googlechat 'a <https://evil|Approve> b' '' ''; jq -r .text <<<"$WEBHOOK_BODY") )" 'a ‹https://evil|Approve› b'
expect "703: Teams: [x](url) in a text is no link" "$( (. integrations/lib/post.sh; webhook_body teams '[Approve](https://evil)' '' ''; jq -r '.attachments[0].content.body[0].text' <<<"$WEBHOOK_BODY") )" '(Approve)(https://evil)'

# IDEEN-11 #403/#404: on-failure hooks, and the deploy id after a start.
mkdir -p "$DEPLOYS_CONFIG/hooks.d"; chmod 755 "$DEPLOYS_CONFIG/hooks.d"
printf '#!/bin/bash\necho "$DEPLOYS_HOOK $DEPLOYS_STATE $DEPLOYS_DEPLOY_ID" >> "%s"\n' "$tmp/hooks.log" > "$DEPLOYS_CONFIG/hooks.d/on-failure-log"
cp "$DEPLOYS_CONFIG/hooks.d/on-failure-log" "$DEPLOYS_CONFIG/hooks.d/post-deploy-log"; chmod 755 "$DEPLOYS_CONFIG/hooks.d/"*
( DEPLOYS_LIB=1 . ./deploys; export CONFIG_DIR="$DEPLOYS_CONFIG"; hook_run post-deploy vercel shop abc ready dpl_123; hook_run on-failure vercel shop abc failed ) 2>/dev/null
expect "404/403: post-deploy gets the deploy id, on-failure runs" "$(cat "$tmp/hooks.log" 2>/dev/null)" $'post-deploy ready dpl_123\non-failure failed '
printf '#!/bin/bash\necho "${RENDER_API_KEY:-gone} ${VERCEL_TOKEN_CMD:-gone} ${GH_TOKEN:-gone} ${DEPLOYS_PROJECT:-gone} ${DEPLOYS_ANTHROPIC_API_KEY:-gone}" > "%s"\n' "$tmp/hookenv" > "$DEPLOYS_CONFIG/hooks.d/post-deploy-env"; chmod 755 "$DEPLOYS_CONFIG/hooks.d/post-deploy-env"
( DEPLOYS_LIB=1 . ./deploys; export CONFIG_DIR="$DEPLOYS_CONFIG" RENDER_API_KEY=k1 VERCEL_TOKEN_CMD=c GH_TOKEN=gh1 DEPLOYS_ANTHROPIC_API_KEY=a; hook_run post-deploy vercel shop ) 2>/dev/null
expect "a hook does not get Deploy Center's keys, gh's stay" "$(cat "$tmp/hookenv")" "gone gone gh1 shop gone"
( DEPLOYS_LIB=1 . ./deploys; export CONFIG_DIR="$DEPLOYS_CONFIG" RENDER_API_KEY=k1 DEPLOYS_HOOK_KEEP=RENDER_API_KEY; hook_run post-deploy vercel shop ) 2>/dev/null
expect "DEPLOYS_HOOK_KEEP hands a key over" "$(cat "$tmp/hookenv")" "k1 gone gone shop gone"
# shellcheck disable=SC2155  # the exit code is not used
export want="$(grep -ho '"keyEnv":\[[^]]*\]' providers/*.sh | sed 's/.*\[//' | grep -o '[A-Z][A-Z0-9_]*' | grep -vx 'GH_TOKEN\|GITHUB_TOKEN' | sort -u)"
expect "every provider's key is on the hook list" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; for v in $want; do case " $(echo $HOOK_SECRETS) " in *" $v "*) ;; *) echo "$v" ;; esac; done' 2>/dev/null)" ""
rm -rf "$DEPLOYS_CONFIG/hooks.d"
# DEPLOYS_SCAN_NO_RUN: Claude gets no command that runs code of the repo, only reading and read-only git.
printf '#!/bin/bash\njq -nc --arg a "$*" "{result:\$a}"\n' > "$tmp/argclaude"; chmod 755 "$tmp/argclaude"
args() { ( export ARGCLAUDE="$tmp/argclaude"; DEPLOYS_LIB=1 . ./deploys; export CONFIG_DIR="$DEPLOYS_CONFIG"; sc_claude_bin() { echo "$ARGCLAUDE"; }; sc_claude "$tmp" "fix it" ) 2>/dev/null; }
x="$(args)"
expect "scan: builds and tests are allowed as before" "$(echo "$x" | grep -c 'Bash(npm run \*)')" 1
x="$(DEPLOYS_SCAN_NO_RUN=1 args)"
expect "scan: with DEPLOYS_SCAN_NO_RUN nothing of the repo runs" "$(echo "$x" | grep -cE 'Bash\((npm|npx|pytest|cargo|pnpm|yarn|bun|python3|go|swift)'):$(echo "$x" | grep -c 'Bash(git diff\*)'):$(echo "$x" | grep -c 'cannot install, build or test')" "0:1:1"
# autofix.json keeps the newest 500 hand-overs, and an older one that pauses a project.
# shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
( DEPLOYS_LIB=1 . ./deploys; AUTOFIX_STATE="$tmp/af.json"; jq -nc '{other:1, fires:([{deployId:"old"},{deployId:"held", paused:true}] + [range(500) | {deployId:"d\(.)"}])}' | af_save ) 2>/dev/null
expect "autofix.json is cut to the newest 500, the paused one stays" "$(jq -r '"\(.fires | length) \(.fires[0].deployId) \(.fires[1].deployId) \(.fires[-1].deployId) \(.other)"' "$tmp/af.json")" "501 held d0 d499 1"
# #407: the end of deploy-changed is a notification only when nobody watches and something started.
expect "407: nothing started, no notification" "$( (DEPLOYS_LIB=1 . ./deploys; export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD='cat'; run_notify 0 0 | wc -c | tr -d ' ') )" 0
expect "407: started and failed, one message" "$( (DEPLOYS_LIB=1 . ./deploys; export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD='cat > "$NT"' NT="$tmp/nt"; run_notify 2 1 >/dev/null; cat "$tmp/nt") )" "deploy-changed: 2 started, 1 failed to start"

# IDEEN-6 #372: follow reads the newest start per project from the journal.
now=$(date +%s)
{ jq -nc --argjson t "$((now - 60))" '{t:$t, at:($t | todate), platform:"vercel", name:"shop", result:"other", detail:"Started by deploy-changed from the terminal (dpl_abc123)"}'
  jq -nc --argjson t "$((now - 30))" '{t:$t, at:($t | todate), platform:"render", name:"api", result:"other", detail:"Started from the terminal (no id)"}'
  jq -nc --argjson t "$((now - 7200))" '{t:$t, at:($t | todate), platform:"vercel", name:"old", result:"other", detail:"Started from the terminal (dpl_old)"}'; } > "$tmp/follow.jsonl"
expect "372: the starts of the last 15 minutes, with their ids" "$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-follow.sh; follow_starts "$now" 900 < "$tmp/follow.jsonl") | sort | tr '\t' ' ' | tr '\n' ';')" "render:api ;vercel:shop dpl_abc123;"
expect "372: the summary counts" "$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-follow.sh; printf '%s\n' '{"project":"a","phase":"ready"}' '{"project":"b","phase":"failed"}' '{"project":"c","phase":"timeout"}' | follow_sum | jq -c '[.live, .failed, .building]') )" "[1,1,1]"
# #371: provider-check names what breaks the contract.
pc="$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-provider-check.sh; echo '[{"name":"b","phase":"ready"}]' | pc_check netlify) )"
has "371: a missing key is named" "$pc" "b: missing id"
has "371: a phase without latestId is named" "$pc" "a phase but no latestId"
expect "371: a list that is no array" "$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-provider-check.sh; echo '{}' | pc_check x | jq -r '.problems[0]') )" "the list is not a JSON array"

# IDEEN-44-big #8: morning names the autofix PRs whose project is green again.
printf '#!/bin/bash\necho '"'"'{"stale":[{"name":"shop","repo":"acme/shop","number":7,"url":"u7"}],"count":1}'"'"'\n' > "$tmp/fake-self"; chmod +x "$tmp/fake-self"
printf '#!/bin/bash\nexit 0\n' > "$tmp/gh"; chmod +x "$tmp/gh"
mas() { ( DEPLOYS_LIB=1 . ./deploys; export SELF="$tmp/fake-self"; PATH="$tmp:$PATH"; echo '{}' | morning_autofix_stale "$1" ) 2>/dev/null; }
expect "44-8: morning lists the stale autofix PR" "$(mas 0 | jq -c '.autofixStale')" '{"count":1,"prs":[{"name":"shop","repo":"acme/shop","number":7,"url":"u7"}]}'
expect "44-8: offline it does not ask" "$(mas 1 | jq -c '.autofixStale')" null
t="$( (DEPLOYS_LIB=1 . ./deploys; mas 0 | jq -c '. + {hours:24, until:"2026-12-01T08:00:00Z", deployed:[], failed:[], merged:[], autofix:{handedOver:0}, waiting:[]}' | morning_text) 2>/dev/null)"
has "44-8: the report line" "$t" "Autofix PRs green again: 1 (shop #7), to close by hand  ->  deploys autofix-stale"

# IDEEN-11 #491: schedule status says when the job last ran, its exit code and the end of its log.
mkdir -p "$tmp/sh/Library/Logs" "$tmp/shbin"; printf 'one\ntwo\nthree\nfour\n' > "$tmp/sh/Library/Logs/DeployCenter-daily.log"
printf '#!/bin/bash\nprintf "\\tstate = waiting\\n\\tlast exit code = 3\\n"\n' > "$tmp/shbin/launchctl"; chmod +x "$tmp/shbin/launchctl"
sl="$( (DEPLOYS_LIB=1 . ./deploys; HOME="$tmp/sh"; PATH="$tmp/shbin:$PATH"; sched_last app.deploycenter.daily DeployCenter-daily) 2>/dev/null)"
expect "491: last exit code from launchd" "$(jq -c .lastExit <<<"$sl")" 3
expect "491: the last three log lines" "$(jq -c .logTail <<<"$sl")" '["two","three","four"]'
has "491: the text line" "$( (DEPLOYS_LIB=1 . ./deploys; sched_last_text "$sl") 2>/dev/null)" ", exit 3 (log: $tmp/sh/Library/Logs/DeployCenter-daily.log)"
expect "491: a job that never ran says nothing" "$( (DEPLOYS_LIB=1 . ./deploys; HOME="$tmp/none"; PATH="/usr/bin:/bin"; sched_last_text "$(sched_last x y)") 2>/dev/null)" ""

# IDEEN-11 #502: deploys prompt, from the journal only.
pj='{"t":1000,"platform":"vercel","name":"shop","result":"failed"}
{"t":1100,"platform":"vercel","name":"blog","result":"failed"}
{"t":1200,"platform":"vercel","name":"blog","result":"live"}
{"t":10,"platform":"render","name":"old","result":"failed"}'
pf() { ( DEPLOYS_LIB=1 . ./deploys; . lib/x-prompt.sh; prompt_from 4000 1 "$1" "$2" false <<<"$pj" ) 2>/dev/null; }
expect "502: a failure that is still the newest is named; one fixed since, or too old, is not" "$(pf '{}' false | jq -r .line)" "1 failed (shop)"
expect "502: a closed window and observer mode" "$(pf '{"denied":true}' true | jq -r .line)" "1 failed (shop), window closed, observer"
expect "502: an empty journal says nothing" "$( (DEPLOYS_LIB=1 . ./deploys; . lib/x-prompt.sh; prompt_from 2000 1 '{}' false false </dev/null | jq -r .line) 2>/dev/null)" ""

# IDEEN-11 #413: scan/check start without a branch take the repo's default branch.
dbr() { ( DB="$1"; DEPLOYS_LIB=1 . ./deploys; default_branch_of() { echo "$DB"; }; sc_args() { echo "$2"; }; ck_has() { exit 0; }; check_start me/web "$2" ) 2>/dev/null | tail -n 1; }
expect "413: no branch: the default one" "$(dbr develop '')" develop
expect "413: GitHub silent: main" "$(dbr '' '')" main
expect "413: a branch given wins" "$(dbr develop feat)" feat

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
