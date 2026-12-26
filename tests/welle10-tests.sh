#!/bin/bash
# Tests for the round-10 fixes in `deploys`, lib/ and providers/: file modes, options, one risk list, token shapes,
# paging, hooks, traps, escapes. No network, no real projects. Run: tests/welle10-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/home" NO_COLOR=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
# gh and curl stand in, so nothing here reaches a network.
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
# shellcheck source=../deploys
. ./deploys
set +e   # deploys sets -e; the tests look at failures themselves
cli() { env -u DEPLOYS_LIB bash ./deploys "$@"; }

# --- metrics --out: readable by the account that scrapes it (644, not mktemp's 0600) ---
echo '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
cli metrics --out "$tmp/m.prom" >/dev/null 2>&1
expect "metrics --out: the file is 644" "$(ls -l "$tmp/m.prom" 2>/dev/null | cut -c1-10)" "-rw-r--r--"

# --- changed --platform with that platform off: an error that says how to turn it on, not "Nothing to deploy" ---
out="$(cli changed --platform netlify 2>&1)"; rc=$?
expect "changed --platform <off>: exit 1" "$rc" "1"
expect "changed --platform <off>: says it is off and how to turn it on" "$(grep -c 'is off. Turn it on: deploys providers enable netlify' <<<"$out")" "1"
expect "changed --platform <off>: no 'Nothing to deploy'" "$(grep -c 'Nothing to deploy' <<<"$out")" "0"

# --- watch a <id> --and b: a deploy id belongs to one project ---
out="$(cli watch a dpl_123 --and b 2>&1)"; rc=$?
expect "watch --and with a deploy id: refused" "$rc:$(grep -c 'A deploy id belongs to one project' <<<"$out")" "1:1"
out="$(cli watch a --and b --timeout 1s --preview 2>&1 | grep -c 'deploy id belongs')"
expect "watch --and: --timeout's value is not taken for an id" "$out" "0"

# --- log rotation: the cron line writes to ~/.local/state, which rotates too ---
mkdir -p "$HOME/.local/state" "$HOME/Library/Logs"
head -c 200 /dev/zero | tr '\0' x > "$HOME/.local/state/deploys-DeployCenter-daily.log"
head -c 200 /dev/zero | tr '\0' x > "$HOME/Library/Logs/DeployCenter-daily.log"
DEPLOYS_LOG_ROTATE=1 DEPLOYS_LOG_MAX_BYTES=100 log_rotate DeployCenter-daily
expect "log_rotate: the launchd log and the cron log both rotate" \
  "$([ -f "$HOME/Library/Logs/DeployCenter-daily.log.1" ] && echo a)$([ -f "$HOME/.local/state/deploys-DeployCenter-daily.log.1" ] && echo b)" "ab"
head -c 20 /dev/zero | tr '\0' x > "$HOME/.local/state/deploys-DeployCenter-daily.log"
DEPLOYS_LOG_ROTATE=1 DEPLOYS_LOG_MAX_BYTES=100 log_rotate DeployCenter-daily
expect "log_rotate: a small log stays" "$([ -f "$HOME/.local/state/deploys-DeployCenter-daily.log" ] && echo stays)" "stays"

# --- one list of risky files: risk and details .risky come from the same regexes ---
files='{"files":[{"filename":"prisma/migrations/1/x.sql"},{"filename":"package.json"},{"filename":"yarn.lock"},{"filename":".env.production"},{"filename":"vercel.json"},{"filename":".github/workflows/ci.yml"},{"filename":"src/app.ts"},{"filename":"README.md"}]}'
expect "risky_files: migrations, dependency files, env, config" \
  "$(echo "$files" | jq -c "$RISK_DEF"' risky_files')" '["prisma/migrations/1/x.sql","package.json","yarn.lock",".env.production","vercel.json",".github/workflows/ci.yml"]'
expect "risk: every risky file is named by some reason (the two lists agree)" \
  "$(echo "$files" | jq -c "$RISK_DEF"' . as $d | ([risk.reasons[].files[]] | sort) == (risky_files | sort)')" "true"
# 300 files is what GitHub lists at most: the answer is a floor, said so.
many="$(jq -nc '{files:[range(0;300) | {filename:"f\(.).txt", additions:1, deletions:0}]}')"
expect "risk: 300 files is partial" "$(echo "$many" | jq -c "$RISK_DEF"' risk | [.partial, .level]')" '[true,"yellow"]'
docs_only() { jq -c "$RISK_DEF"' risk | .docsOnly' <<<"$1"; }
expect "risk: Markdown and docs/ are docs only" "$(docs_only '{"files":[{"filename":"README.md"},{"filename":"docs/a.png"}]}')" "true"
expect "risk: one code file is not docs only" "$(docs_only '{"files":[{"filename":"README.md"},{"filename":"src/a.js"}]}')" "false"
expect "risk: a file renamed into docs/ is not docs only" "$(docs_only '{"files":[{"filename":"docs/a.md","previous_filename":"src/a.js"}]}')" "false"
expect "risk: the same on GitLab, whose comparison names both paths" "$(jq -c "$RISK_DEF$GITLAB_JQ"' glfiles | risk | .docsOnly' <<<'{"diffs":[{"old_path":"src/a.js","new_path":"docs/a.md"}]}')" "false"
expect "risk: nothing changed is not docs only" "$(docs_only '{"files":[]}')" "false"
expect "risk: 20 files is not partial" "$(echo '{"files":[{"filename":"a"}]}' | jq -c "$RISK_DEF"' risk | .partial')" "false"
cmp300="$(jq -nc '{files:[range(0;300) | {filename:"f\(.).txt", additions:1, deletions:0, patch:"@@ -0,0 +1 @@\n+hello"}]}')"
expect "secret scan: 300 files is partial, not clean" "$(echo "$cmp300" | jq -c "$SECRETS_JQ"' | [.secrets, .secretsPartial]')" '[[],true]'
expect "secret scan: a small clean diff is clean" "$(echo '{"files":[{"filename":"a","patch":"@@ -0,0 +1 @@\n+hello"}]}' | jq -c "$SECRETS_JQ"' | .secretsPartial')" "false"
expect "secret scan: a file without its patch (too big) is partial" "$(echo '{"files":[{"filename":"a","changes":900}]}' | jq -c "$SECRETS_JQ"' | .secretsPartial')" "true"

# --- token shapes: the masker and the diff scan know the newer ones ---
masked="$(af_mask < tests/fixtures/mask/secrets-new.txt)"
expect "mask: no newer token shape survives" "$(grep -c SECRET <<<"$masked")" "0"
expect "mask: the same number of lines stays" "$(wc -l < tests/fixtures/mask/secrets-new.txt | tr -d ' ')" "$(wc -l <<<"$masked" | tr -d ' ')"
patch="$(awk 'BEGIN{printf "@@ -0,0 +1,%d @@\\n", 0} {printf "+%s\\n", $0}' tests/fixtures/mask/secrets-new.txt)"
n="$(wc -l < tests/fixtures/mask/secrets-new.txt | tr -d ' ')"
found="$(jq -nc --arg p "$(printf '@@ -0,0 +1,%s @@\n' "$n"; sed 's/^/+/' tests/fixtures/mask/secrets-new.txt)" '{files:[{filename:"x.env", patch:$p}]}' | jq -c "$SECRETS_JQ"' | [.secrets[].kind] | unique')"
for k in vercel-token cloudflare-token heroku-key fly-token digitalocean-token gitlab-token npm-token render-key; do
  expect "secret scan: $k is found" "$(jq -r --arg k "$k" 'index($k) != null' <<<"$found")" "true"
done
: "$patch"

# --- ci_of reads every page of the combined status ---
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  *"/status?per_page=100"*) echo '{"state":"success","statuses":[{"context":"ci/a","state":"success"}]}'; echo '{"state":"success","statuses":[{"context":"ci/b","state":"failure"}]}' ;;
  *"/check-runs?per_page=100"*) echo '{"total_count":0,"check_runs":[]}' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
expect "ci_of: a red status on the second page is red" "$(ci_of me/app abc123 | jq -c '[.state, .checks, .failed]')" '["red",2,1]'
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"

# --- verify: --watch-timeout is checked, and named in the usage ---
out="$(cli verify web --watch-timeout soon 2>&1)"; rc=$?
expect "verify --watch-timeout: a bad time is refused (exit 3, nothing checked)" "$rc:$(grep -c -- '--watch-timeout takes a time' <<<"$out")" "3:1"
expect "verify: the usage names --watch-timeout" "$(cli verify web --nope 2>&1 | grep -c -- '--watch-timeout 30m')" "1"

# --- schedule daily: more options go on, --weekdays means Monday to Friday ---
mkdir -p "$tmp/lc" "$tmp/agents"
printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
sd() { PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" cli schedule daily "$@"; }
out="$(sd 08:15 --weekdays --when-green --only web --exclude api --platform vercel --max 3 --wait 20m --wait-for-window 2h 2>&1)"
plist="$tmp/agents/app.deploycenter.daily.plist"
expect "schedule daily: the options are in the job" \
  "$(grep -c '<string>deploy-changed</string><string>--yes</string><string>--when-green</string><string>--only</string><string>web</string><string>--exclude</string><string>api</string><string>--platform</string><string>vercel</string><string>--max</string><string>3</string><string>--wait</string><string>20m</string><string>--wait-for-window</string><string>2h</string>' "$plist")" "1"
expect "schedule daily --weekdays: five calendar entries, Monday to Friday, at 08:15" \
  "$(grep -o '<key>Weekday</key><integer>[1-5]</integer><key>Hour</key><integer>8</integer><key>Minute</key><integer>15</integer>' "$plist" | wc -l | tr -d ' ')" "5"
expect "schedule daily: saved with its options and the weekdays" "$(jq -c '.daily | [.at, .weekdays, .args[0:2]]' "$DEPLOYS_CONFIG/schedule.json" 2>/dev/null)" '["08:15",true,["--when-green","--only"]]'
expect "schedule daily: the message says weekday" "$(grep -c 'every weekday (Monday to Friday) at 08:15' <<<"$out")" "1"
rm -f "$plist"
sd 07:00 >/dev/null 2>&1
expect "schedule daily: without --weekdays one calendar entry, no Weekday" "$(grep -c '<key>Weekday</key>' "$plist"):$(grep -c '<key>StartCalendarInterval</key><dict>' "$plist")" "0:1"
for bad in "--only" "--max 0" "--max x" "--wait soon" "--platform nope" "--nope" "--only a/b"; do
  # shellcheck disable=SC2086  # the words are the point
  rc=0; sd 09:00 $bad >/dev/null 2>&1 || rc=$?
  want=1; case "$bad" in --nope|--max*|--platform*|--only|--wait*) want=2 ;; esac   # an unknown option or a bad number is a wrong call
  expect "schedule daily: [$bad] is refused" "$rc" "$want"
done
mkdir -p "$tmp/nolc"; for b in sed dirname basename; do ln -sf "$(command -v "$b")" "$tmp/nolc/$b"; done
# shellcheck disable=SC2123  # a PATH without launchctl is the point
expect "schedule daily --weekdays without launchd: a cron line for 1-5" \
  "$( (PATH="$tmp/nolc"; JOB_WEEKDAYS=1 job_on app.deploycenter.daily @07:30 DeployCenter-daily deploy-changed --yes) | grep -c '^30 7 \* \* 1-5 mkdir -p ')" "1"

# --- names for completion: plain ASCII only, in any locale ---
printf '%s\n' '[]' > "$DEPLOYS_CONFIG/names.json"
printf '%s' '[{"name":"web-1","id":"1"},{"name":"app.v2","id":"2"},{"name":"$(touch '"$tmp"'/pwn)","id":"3"},{"name":"a`b","id":"4"},{"name":"x;y","id":"5"}]' | LC_ALL=C remember_names vercel
expect "names: plain names are kept, shell syntax is not" "$(paste -sd, "$DEPLOYS_CONFIG/names")" "app.v2,web-1"
expect "names: nothing ran" "$([ -e "$tmp/pwn" ] && echo ran || echo clean)" "clean"

# --- team add: parallel adds lose none ---
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
sleep 0.2; exit 1
GH
for i in 1 2 3 4 5 6; do cli team add "me/repo$i" >/dev/null 2>&1 & done
wait
expect "team add: six at once, six repos" "$(sort -u "$DEPLOYS_CONFIG/team-repos" 2>/dev/null | wc -l | tr -d ' ')" "6"
expect "team add: no lock left behind" "$(ls -d "$DEPLOYS_CONFIG"/team-repos.lock 2>/dev/null | wc -l | tr -d ' ')" "0"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"

# --- the journal: a forced start that did not happen is written; a write that fails is said ---
export DEPLOYS_JOURNAL="$tmp/j.jsonl"
export frozen="Friday freeze" force_reason="hotfix"   # read by journal_forced
journal_forced vercel web failed
expect "journal_forced: a start that failed is in the journal" "$(jq -r '[.result, (.detail | contains("did not start"))] | join(":")' "$DEPLOYS_JOURNAL")" "forced:true"
: > "$DEPLOYS_JOURNAL"; journal_forced vercel web
expect "journal_forced: a start that happened says deployed" "$(jq -r '.detail | startswith("Deployed in the window")' "$DEPLOYS_JOURNAL")" "true"
chmod 444 "$DEPLOYS_JOURNAL"
if [ "$(id -u)" != 0 ]; then
  expect "journal_add: a file that cannot be written gives a warning" "$(journal_add vercel web live x 2>&1 >/dev/null | grep -c 'could not write the history')" "1"
else ok "journal_add: warning (skipped as root)"; fi
chmod 644 "$DEPLOYS_JOURNAL"
unset DEPLOYS_JOURNAL frozen force_reason

# --- with_timeout: without perl, timeout or gtimeout does it ---
mkdir -p "$tmp/tb"
printf '#!/bin/bash\necho "timeout $*"\n' > "$tmp/tb/timeout"; chmod +x "$tmp/tb/timeout"
printf '#!/bin/bash\necho hello\n' > "$tmp/tb/hello"; chmod +x "$tmp/tb/hello"
# shellcheck disable=SC2123  # a PATH without perl is the point
expect "with_timeout: no perl, timeout is used" "$( (PATH="$tmp/tb"; with_timeout 5 hello) )" "timeout 5 hello"
rm "$tmp/tb/timeout"; printf '#!/bin/bash\necho "gtimeout $*"\n' > "$tmp/tb/gtimeout"; chmod +x "$tmp/tb/gtimeout"
# shellcheck disable=SC2123  # a PATH without perl is the point
expect "with_timeout: no perl and no timeout, gtimeout is used" "$( (PATH="$tmp/tb"; with_timeout 5 hello) )" "gtimeout 5 hello"
rm "$tmp/tb/gtimeout"
# shellcheck disable=SC2123  # a PATH without perl is the point
expect "with_timeout: none of them, the command runs as it is" "$( (PATH="$tmp/tb"; with_timeout 5 hello) )" "hello"

# --- terminal escapes in a log never reach a terminal ---
printf 'build\033]0;pwned\007 ok\n\033[31mred\033[0m \033[2Jcleared\r\nbell\007 tab\there\n\033Pdevice\033\\after\n' > "$tmp/esc.log"
cp "$tmp/esc.log" "$tmp/esc.raw"
DEPLOYS_STRIP_ESC=1 log_clean "$tmp/esc.log"
expect "log_clean: escapes, bells and returns are gone, text and tabs stay" "$(cat "$tmp/esc.log")" $'build ok\nred cleared\nbell tab\there\nafter'
log_clean "$tmp/esc.raw"
expect "log_clean: off a terminal, the log is left alone" "$(grep -c $'\033' "$tmp/esc.raw")" "3"

# --- hooks.d: group-writable files and slow hooks ---
hd="$CONFIG_DIR/hooks.d"; mkdir -p "$hd"
printf '#!/bin/bash\necho ran >> "%s"\n' "$tmp/hook.log" > "$hd/post-deploy-1"; chmod 775 "$hd/post-deploy-1"; : > "$tmp/hook.log"
hook_run post-deploy fake web abc 2>"$tmp/err"
expect "hooks.d: a hook its group can write to is not run" "$(grep -c 'writable by its group' "$tmp/err"):$(wc -c < "$tmp/hook.log" | tr -d ' ')" "1:0"
chmod 755 "$hd/post-deploy-1"; hook_run post-deploy fake web abc 2>/dev/null
expect "hooks.d: a 755 hook of mine runs" "$(cat "$tmp/hook.log")" "ran"
rm -f "${hd:?}"/*
printf '#!/bin/bash\nsleep 5\n' > "$hd/pre-deploy-1"; chmod 755 "$hd/pre-deploy-1"
start=$SECONDS; DEPLOYS_HOOK_TIMEOUT=1 hook_run pre-deploy fake web abc 2>"$tmp/err"; rc=$?
expect "hooks.d: a slow pre-deploy hook is stopped and refuses the start" "$rc:$(grep -c 'ran longer than 1s' "$tmp/err")" "1:1"
[ $((SECONDS - start)) -lt 4 ] && ok "hooks.d: and it did not wait for the hook" || fail "hooks.d: timeout" "took $((SECONDS - start)) s"
rm -rf "$hd"

# --- messages name the website, not a path of the repo ---
expect "provider_doc_url: hook is deploy-hooks on the site" "$(provider_doc_url hook)" "https://deploycenter.app/docs/deploy-hooks/"
expect "provider_doc_url: cloudflare, amplify, vercel" "$(provider_doc_url cloudflare) $(provider_doc_url amplify) $(provider_doc_url vercel)" \
  "https://deploycenter.app/docs/cloudflare-pages/ https://deploycenter.app/docs/aws-amplify/ https://deploycenter.app/docs/vercel/"
expect "no user-facing message points at docs/providers/ (a path a curl or Homebrew install does not have)" \
  "$(grep -hn 'docs/providers/' deploys providers/*.sh lib/*.sh | grep -vc '^[0-9]*:[[:space:]]*#')" "0"

# --- the bug scan never runs the repo's own hooks, and its report is masked ---
expect "scan: commit and push skip hooks of the scanned repo" "$(grep -c 'core.hooksPath=/dev/null' lib/scan.sh)" "2"
expect "scan: both pass --no-verify" "$(grep -c -- '--no-verify' lib/scan.sh)" "2"
expect "scan: the report goes through af_mask before the PR" "$(grep -c 'af_mask < "\$log"' lib/scan.sh)" "1"

# --- CI, owners and examples agree with the repo ---
miss=""
for s in tests/*-tests.sh; do
  case "$s" in tests/app-tests.sh|tests/cli-tests.sh|tests/savings-tests.sh) continue ;; esac   # the last two run from script-tests.sh
  grep -q "bash $s" .github/workflows/ci.yml || miss="$miss $s"
done
expect "ci.yml runs every shell suite (the app suite aside)" "$miss" ""
miss=""
for s in tests/*-tests.sh; do case "$s" in tests/app-tests.sh|tests/cli-tests.sh|tests/savings-tests.sh) continue ;; esac; grep -q "$s" tests/suites.txt || miss="$miss $s"; done
expect "suites.txt (the list all.sh runs) names every shell suite" "$miss" ""
miss=""
# a file in tests/cli/ either runs inside tests/cli-tests.sh or is a suite of its own
for s in tests/cli/*.sh; do grep -q "^\. $s$" tests/cli-tests.sh || grep -q "^$s" tests/suites.txt || miss="$miss $s"; done
expect "every file in tests/cli/ runs (cli-tests.sh or suites.txt)" "$miss" ""
miss=""
for s in $(grep -v '^#' tests/suites.txt | awk 'NF {print $1}'); do grep -q "^$s " tests/suites-map.txt || miss="$miss $s"; done
expect "suites-map.txt (all.sh --changed) has a row for every suite" "$miss" ""
miss=""
for s in $(sed 's/^[[:space:]]*#.*//' .github/workflows/ci.yml | grep -oE 'bash (\./)?tests/[A-Za-z0-9_-]+-tests\.sh' | awk '{print $2}' | sed 's|^\./||' | sort -u); do [ -f "$s" ] || miss="$miss $s"; done
expect "ci.yml names only suites that exist" "$miss" ""
miss=""
for s in $(grep -v '^#' tests/suites.txt | awk 'NF {print $1}'); do [ -f "$s" ] || miss="$miss $s"; done
expect "suites.txt names only suites that exist" "$miss" ""
expect "all.sh --changed: a changed lib file picks the CLI suites, not the app" "$(CHANGED_FILES='lib/clean.sh' bash tests/all.sh --changed --list | grep -c 'clean-tests\|script-tests')/$(CHANGED_FILES='lib/clean.sh' bash tests/all.sh --changed --list | grep -c 'app-tests')" "2/0"
expect "all.sh --changed: only a site file picks the release and site suites" "$(CHANGED_FILES='site/index.html' bash tests/all.sh --changed --list | tr '\n' ' ')" "tests/release-tests.sh tests/welle10-tests.sh tests/site-tests.sh "
expect "all.sh --changed: a changed example picks the examples suite" "$(CHANGED_FILES='examples/config/budget.json' bash tests/all.sh --changed --list | tr '\n' ' ')" "tests/welle10-tests.sh tests/examples-tests.sh "
expect "all.sh --changed: tests/cli-tests.sh picks script-tests.sh" "$(CHANGED_FILES='tests/cli-tests.sh' bash tests/all.sh --changed --list | tr '\n' ' ')" "tests/script-tests.sh "
expect "all.sh --changed: no change, no suite" "$(CHANGED_FILES='' bash tests/all.sh --changed --list 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "all.sh --changed refuses an unknown base" "$(CHANGED_BASE=no-such-ref bash tests/all.sh --changed --list >/dev/null 2>&1; echo $?)" "2"
expect "flaky-check.sh: a wrong call exits 2" "$(bash scripts/flaky-check.sh --runs 1 >/dev/null 2>&1; echo $?)" "2"
expect "flaky-check.sh: two runs of a small suite agree" "$(bash scripts/flaky-check.sh --only clean-tests >/dev/null 2>&1; echo $?)" "0"
printf 'echo "=== tests/a.sh"\nexit 1\n' > "$tmp/fake-none.sh"
expect "flaky-check.sh: no test line at all exits 2" "$(FLAKY_ALL_SH="$tmp/fake-none.sh" bash scripts/flaky-check.sh --history "$tmp/fk-none" >/dev/null 2>&1; echo $?)" "2"
expect "flaky-check.sh: and records no calm run" "$([ -e "$tmp/fk-none" ] && echo written || echo none)" "none"
# flaky-check --history: one line per run, the last --weeks as a table (a made-up all.sh whose second run differs)
cat > "$tmp/fake-all.sh" <<'EOF2'
n=$(($(cat "$FLAKY_COUNTER" 2>/dev/null || echo 0) + 1)); echo "$n" > "$FLAKY_COUNTER"
echo "=== tests/a.sh"; echo "ok   stable one"
if [ "${FLAKY_STABLE:-0}" = 1 ] || [ $((n % 2)) = 1 ]; then echo "ok   wobbly 12ms"; else echo "FAIL wobbly 15ms: timeout"; fi
EOF2
fk() { FLAKY_COUNTER="$tmp/fk-count" FLAKY_ALL_SH="$tmp/fake-all.sh" bash scripts/flaky-check.sh "$@"; }
fo="$(fk --history "$tmp/fk-hist")"; frc=$?
expect "flaky-check --history: a flaky run still exits 1" "$frc" "1"
expect "flaky-check --history: one line per run, the test named once" "$(cut -f2- "$tmp/fk-hist")" "$(printf '1\t3\t[tests/a.sh] wobbly Nms')"
expect "flaky-check --history: a table in Markdown" "$(echo "$fo" | grep -c '^| Date | Flaky | Compared | Tests |$')" "1"
fo="$(FLAKY_STABLE=1 fk --history "$tmp/fk-hist" --weeks 1)"
expect "flaky-check --history: a calm run is recorded as 0" "$(tail -1 "$tmp/fk-hist" | cut -f2,4)" "$(printf '0\t-')"
expect "flaky-check --weeks 1: one row" "$(echo "$fo" | grep -c '^| [0-9]')" "1"
for i in $(seq 1 60); do printf '2026-01-01\t0\t3\t-\n'; done >> "$tmp/fk-hist"
FLAKY_STABLE=1 fk --history "$tmp/fk-hist" >/dev/null
expect "flaky-check --history: keeps the last 52 runs" "$(wc -l < "$tmp/fk-hist" | tr -d ' ')" "52"
# The same test name in two suites: a flip is blamed on the suite it happened in.
cat > "$tmp/fake-all2.sh" <<'EOF2'
n=$(($(cat "$FLAKY_COUNTER" 2>/dev/null || echo 0) + 1)); echo "$n" > "$FLAKY_COUNTER"
echo "=== tests/a.sh"; if [ $((n % 2)) = 1 ]; then echo "ok   same name"; else echo "FAIL same name: x"; fi
echo "=== tests/b.sh"; echo "FAIL same name: x"
EOF2
FLAKY_COUNTER="$tmp/fk-count2" FLAKY_ALL_SH="$tmp/fake-all2.sh" bash scripts/flaky-check.sh --history "$tmp/fk-hist2" >/dev/null
expect "flaky-check: a flip is blamed on its own suite" "$(cut -f2,4 "$tmp/fk-hist2")" "$(printf '1\t[tests/a.sh] same name')"
expect "flaky-check --weeks 0 is a wrong call" "$(fk --weeks 0 >/dev/null 2>&1; echo $?)" "2"
expect "ci.yml: the weekly flaky job keeps its history in the cache" "$(sed -n '/^  flaky:/,/^  [a-z]/p' .github/workflows/ci.yml | grep -c -e 'actions/cache@' -e '--history')" "2"
expect "CODEOWNERS: lib/ and site/install.sh" "$(grep -c '^/lib/ \|^/site/install.sh ' .github/CODEOWNERS)" "2"
expect "examples pin the current release" "$(grep -h 'DEPLOYS_VERSION: "' examples/*.yml | grep -vc "\"$(cat VERSION)\"")" "0"

# check-strings.py: a short German docs page has to link the English one near the top
cs="$tmp/strings-root"; mkdir -p "$cs/scripts" "$cs/docs"; cp scripts/check-strings.py scripts/swiftstrings.py "$cs/scripts/"
awk 'BEGIN { for (i = 0; i < 100; i++) print "a long English line" }' > "$cs/docs/X.md"
printf '# X\n\nkurz\n' > "$cs/docs/X.de.md"
python3 -I "$cs/scripts/check-strings.py" >/dev/null 2>&1; expect "strings: a short German page without the link fails" "$?" 1
printf '# X\n\nKurzfassung, vollständig: [X.md](X.md).\n' > "$cs/docs/X.de.md"
python3 -I "$cs/scripts/check-strings.py" >/dev/null 2>&1; expect "strings: with the link it passes" "$?" 0

# --- views: nothing that loads hangs on a Group whose `if` may show nothing (it would never run, app/AlwaysThere.swift) ---
bare="$(python3 -I - <<'PY'
import glob, re
for f in sorted(glob.glob("app/*.swift")):
    lines = open(f, encoding="utf-8").read().split("\n")
    for n, line in enumerate(lines):
        m = re.match(r"( *)Group \{$", line)
        if not m:
            continue
        pad = m.group(1)
        end = next((k for k in range(n + 1, len(lines)) if lines[k] == pad + "}"), n)
        top = [l[len(pad) + 4:] for l in lines[n + 1:end] if l.startswith(pad + "    ") and l[len(pad) + 4:len(pad) + 5] != " "]
        # Only bare `if`s: with an `else` something is there, at least at first.
        if not any(t.startswith("if ") for t in top) or any(t.startswith("} else") or not t.startswith(("if ", "}", "//")) for t in top):
            continue
        for l in lines[end + 1:]:
            if not l.startswith((pad + ".", pad + " ", pad + "}", pad + "//")):
                break
            mod = re.match(re.escape(pad) + r"\.(\w+)", l)
            if mod and mod.group(1) == "alwaysThere":
                break
            if mod and mod.group(1) in ("task", "onAppear", "onReceive"):
                print(f"{f}:{n + 1}")
                break
PY
)"
expect "views: no load on a Group that can be empty" "$bare" ""

# The key question of the balances comes by itself, so Return must not save (SafeAlert: Cancel is the default).
expect "balances: Return does not save a new key" "$(grep -c 'SafeAlert.confirm(L("Save the new key' app/BalanceConnect.swift)" "1"

echo
[ "$fails" -eq 0 ] && echo "All round-10 tests passed." || { echo "$fails failed."; exit 1; }
