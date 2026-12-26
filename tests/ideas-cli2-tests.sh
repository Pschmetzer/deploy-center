#!/bin/bash
# docs/IDEAS.md, CLI and disk (second group): secrets scan, logs, locks, completion, schedule every, certs, the
# Anthropic call that may have been billed, rollback flags, the GitLab compare. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_LIB=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
# shellcheck source=../deploys
. ./deploys
set +e
root="$PWD"
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
cli() { env -u DEPLOYS_LIB bash "$root/deploys" "$@" $(yes_for "$@"); }

# --- 59: secrets flags keys, not email addresses or long lines ---
long="$(head -c 5000 /dev/zero | tr '\0' x)"
sd="$(printf '+++ b/app.env\n@@ -0,0 +1,3 @@\n+API_TOKEN=abcd1234efgh5678\n+contact jane@example.com\n+%s\n' "$long")"
out="$(printf '%s\n' "$sd" | cli secrets --stdin --json 2>/dev/null)"
expect "secrets: only the token is a hit" "$(jq -c '[.found, (.hits | map(.masked))]' <<<"$out")" '[1,["API_TOKEN=[masked]"]]'
expect "af_mask: logs still mask email addresses" "$(printf 'mail jane@example.com\n' | af_mask)" "mail [email]"
expect "af_mask: logs still cut a long line" "$(printf '%s\n' "$long" | af_mask | grep -c 'line cut')" "1"

# --- 81: logs with a word where the line count goes ---
out="$(cli logs web foo 2>&1)"; rc=$?
expect "logs: a word is not a line count" "$rc:$(echo "$out" | grep -c 'line count must be a number')" "2:1"
out="$(cli logs web --bogus 2>&1)"; rc=$?
expect "logs: an unknown option says so" "$rc:$(echo "$out" | grep -c 'Unknown option --bogus')" "2:1"

# --- 82: a project lock with a space in the name ---
expect "lock: a name with a space" "$(cli lock "my api" "db move" 2>&1)" "my api is locked: db move. Starts are refused until: deploys unlock my api"
expect "lock: denied for that name" "$(lock_denied "my api" | cut -c1-17)" "my api is locked:"
expect "unlock: a name with a space" "$(cli unlock "my api" 2>&1)" "my api is open again."
cli lock " lead" "x" >/dev/null 2>&1; expect "lock: a space at the start is refused" "$?" "2"

# --- 79: completion offers only what the commands take ---
comp="$(cli completion bash)"
expect "completion: journal backup and restore" "$(echo "$comp" | grep -c 'compgen -W "verify export report prune backup restore head"')" "1"
expect "completion: no journal search" "$(echo "$comp" | grep -c 'report search')" "0"
expect "completion: deploy has no --yes" "$(echo "$comp" | grep -F '= deploy ]' | grep -c -- '--force --yes')" "0"
expect "completion: status has no --platform" "$(echo "$comp" | grep -F '= status ]' | grep -c -- '--platform')" "0"
expect "completion: changed has no --no-github" "$(echo "$comp" | grep -F '= changed ]' | grep -c -- '--no-github')" "0"

# --- 83: schedule every takes --wait and --wait-for-window, as daily does ---
if ! command -v launchctl >/dev/null 2>&1; then
  out="$(cli schedule every 1h --wait-for-window 3h --when-green --wait 20m 2>&1)"
  expect "schedule every: --wait-for-window and --wait go into the job" "$(echo "$out" | grep -c -- "deploy-changed' '--yes' '--wait-for-window' '3h' '--when-green' '--wait' '20m'")" "1"
  cli schedule every 1h --wait-for-window soon >/dev/null 2>&1; expect "schedule every: --wait-for-window takes a time" "$?" "1"
else ok "schedule every: skipped (launchd here)"; fi

# --- 57: no "Autofix runs every" when only a cron line was printed ---
if ! command -v launchctl >/dev/null 2>&1; then
  out="$(cli autofix schedule on 2>&1)"
  expect "autofix schedule on: no runs-every claim without launchd" "$(echo "$out" | grep -c 'Autofix runs every'):$(echo "$out" | grep -c 'crontab -e')" "0:1"
else ok "autofix schedule on: skipped (launchd here)"; fi

# --- 76: the pid file decides, also when mkdir answers two at once with success ---
jd="$tmp/joblock"; mkdir -p "$jd"; echo "$$" > "$jd/pid"
expect "job_lock: a held lock with its pid is not taken when mkdir lies" "$(mkdir() { return 0; }; job_lock "$jd"; echo "rc=$?")" "rc=1"
expect "job_lock: the holder's pid stays" "$(cat "$jd/pid")" "$$"
rm -rf "$jd"
expect "job_lock: a free lock is taken" "$(job_lock "$jd"; echo "rc=$?"; job_unlock "$jd")" "rc=0"
adl="$CONFIG_DIR/locks/autodeploy"; rm -rf "$adl"
ad_lock; expect "ad_lock: owner file made" "$([ -f "$adl/owner" ] && echo yes)" "yes"
expect "ad_lock: a second one waits while mkdir lies" "$(mkdir() { return 0; }; sleep() { :; }; ad_lock 2>/dev/null; echo "rc=$?")" "rc=1"
ad_unlock; expect "ad_unlock: gone with its owner file" "$([ -e "$adl" ] && echo left || echo gone)" "gone"

# --- 52: the perf lock of a living process is not broken for its age; unlock takes only its own ---
PERF_DIR="$tmp/perf"; mkdir -p "$PERF_DIR/admit.lock"; sleep 600 & other=$!
echo "$other" > "$PERF_DIR/admit.lock/pid"; touch -t 202001010000 "$PERF_DIR/admit.lock"
expect "perf_lock: an old lock of a living process is waited for" "$(sleep() { :; }; perf_lock; echo "rc=$?")" "rc=1"
perf_unlock; expect "perf_unlock: another's lock stays" "$(cat "$PERF_DIR/admit.lock/pid")" "$other"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
expect "perf_lock: the lock of a dead process is taken" "$(perf_lock; echo "rc=$?:$(cat "$PERF_DIR/admit.lock/pid")"; perf_unlock)" "rc=0:$$"
expect "perf_unlock: its own lock goes" "$([ -e "$PERF_DIR/admit.lock" ] && echo left || echo gone)" "gone"

# --- 72: a request that went out and got no answer is not asked again ---
mkdir -p "$tmp/ai/bin"
cat > "$tmp/ai/bin/curl" <<'C'
#!/bin/bash
cat >/dev/null; echo try >> "$AITRIES"
case "$AISTUB" in
  sent) printf '\n000 512'; exit 28 ;;
  nosend) printf '\n000 0'; exit 7 ;;
esac
C
chmod +x "$tmp/ai/bin/curl"
export AITRIES="$tmp/ai-tries"
: > "$AITRIES"; r="$(AISTUB=sent PATH="$tmp/ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-x ai_http POST /messages "$tmp/ai-tries")"
expect "ai_http: sent and no answer is 001" "${r%%$'\t'*}" "001"
r="$(AISTUB=nosend PATH="$tmp/ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-x ai_http POST /messages "$tmp/ai-tries")"
expect "ai_http: nothing sent is 000" "${r%%$'\t'*}" "000"
echo q > "$tmp/ai-u"; echo s > "$tmp/ai-s"; : > "$AITRIES"
out="$(sleep() { :; }; AISTUB=sent PATH="$tmp/ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-x ai_ask "$tmp/ai-s" "$tmp/ai-u" 2>&1)"
expect "ai_ask: 001 is not asked again" "$(wc -l < "$AITRIES" | tr -d ' '):$(echo "$out" | grep -c 'not asked again')" "1:1"
: > "$AITRIES"; ( sleep() { :; }; AISTUB=nosend PATH="$tmp/ai/bin:$PATH" ANTHROPIC_API_KEY=sk-ant-x ai_ask "$tmp/ai-s" "$tmp/ai-u" ) >/dev/null 2>&1
expect "ai_ask: no connection is asked three times" "$(wc -l < "$AITRIES" | tr -d ' ')" "3"

# --- 71: a cost row without ServiceName does not lose the day ---
vercel_cli() { printf '%s\n' '{"BilledCost":1.5,"ServiceCategory":"Other"}' '{"BilledCost":2,"ServiceName":"Build Minutes","Tags":{"ProjectName":"web"}}'; }
mkdir -p "$tmp/cost"; cost_day 2026-12-01 2026-12-02 "" "$tmp/cost"
expect "cost_day: a row without ServiceName still counts" "$(jq -c '[.total, .build, .projects]' "$tmp/cost/2026-12-01.json" 2>/dev/null)" '[3.5,2,[{"name":"web","build":2}]]'
unset -f vercel_cli

# --- 49: home paths with # or regex characters ---
home2="$tmp/a#b.c"; mkdir -p "$home2"
expect "disk: home path with # becomes ~" "$(printf '%s\n' "$home2/x" "/other/x" | jq -Rsc --arg h "$home2" 'split("\n") | map(select(length > 0) | if . == $h or startswith($h + "/") then "~" + .[($h | length):] else . end)')" '["~/x","/other/x"]'
# disk_du without perl: timeout(1) keeps the limit (a PATH with only the tools it needs).
mkdir -p "$tmp/np" "$tmp/du"; echo hi > "$tmp/du/f"
for t in timeout gtimeout nice du awk; do p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$tmp/np/$t"; done
if [ -e "$tmp/np/timeout" ] || [ -e "$tmp/np/gtimeout" ]; then
  expect "disk_du: counts without perl" "$(PATH="$tmp/np" disk_du 30 "$tmp/du" | awk '{print ($1 > 0) ":" $2}')" "1:0"
  mkdir -p "$tmp/np2"; cp -P "$tmp/np/nice" "$tmp/np/du" "$tmp/np/awk" "$tmp/np2/"
  printf '#!/bin/bash\nexit 124\n' > "$tmp/np2/timeout"; chmod +x "$tmp/np2/timeout"
  expect "disk_du: exit 124 of timeout(1) is a timeout" "$(PATH="$tmp/np2" disk_du 30 "$tmp/du")" "0 1"
else ok "disk_du without perl: skipped (no timeout here)"; fi

# --- 89: rollback and cancel keep --json and --force ---
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"rollback":true,"cancel":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","auto":false}]'; }
zfake_has() { case "$1" in shop) echo p1;; *) return 1;; esac; }
zfake_rollback() { echo "rollback $* json=$json forced=${forced:-} reason=${force_reason:-}"; }
zfake_cancel() { echo "cancel $* json=$json"; }
FAKE
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
# shellcheck disable=SC2046  # yes_for prints several words or none
fake() { env -u DEPLOYS_LIB bash "$app/deploys" "$@" $(yes_for "$@"); }
expect "rollback: --json and --force go to the provider" "$(fake rollback shop --json --force "hotfix" 2>&1)" "rollback p1 json=1 forced=1 reason=hotfix"
expect "cancel: --json goes to the provider" "$(fake cancel shop --json 2>&1)" "cancel p1 json=1"
# cancel without an id looks up the running deploy; a finished one is not canceled
cat >> "$app/providers/zfake.sh" <<'FAKE'
zfake_latest() { printf '%b\n' "${ZLATEST:-none\t\tnone}"; }
FAKE
expect "cancel without an id: the building deploy is canceled" "$(ZLATEST='d9\tbuilding\tBUILDING' fake cancel shop 2>&1)" "cancel p1 d9 json=0"
expect "cancel without an id: a finished deploy is refused" "$(ZLATEST='d9\tready\tREADY' fake cancel shop 2>&1; echo rc=$?)" "Error: shop: no deploy is running (the newest one is ready); nothing was canceled.
rc=1"

# --- 69, 70: GitLab details: the shared risky list, and a failed compare says so ---
gitlab_api() {
  case "$2" in
    *repository/compare*) [ "${GLFAIL:-}" = 1 ] && return 1
      echo '{"commit":{"id":"bbbb"},"commits":[],"diffs":[{"new_path":"src/Dockerfile.md","diff":"+a"},{"new_path":"docker/Dockerfile","diff":"+a"},{"new_path":"bun.lockb","diff":"+a"},{"new_path":"db/migrate/1_x.rb","diff":"+a"}]}' ;;
    *statuses*) echo '[]' ;;
    *merge_requests*) echo '[]' ;;
    *) echo '{}' ;;
  esac
}
d="$(gitlab_details gitlab.com/acme/shop aaaa main)"
expect "gitlab details: risky files as for GitHub" "$(jq -c '.risky' <<<"$d")" '["docker/Dockerfile","bun.lockb","db/migrate/1_x.rb"]'
expect "gitlab details: a compare is no error" "$(jq -c '.compareError' <<<"$d")" "null"
d="$(GLFAIL=1 gitlab_details gitlab.com/acme/shop aaaa main)"
expect "gitlab details: a failed compare is named" "$(jq -r '.compareError' <<<"$d")" "GitLab could not compare aaaa with main"
unset -f gitlab_api

# --- 84: certs asks the hosts at the same time and keeps their order ---
cat > "$tmp/bin/openssl" <<'O'
#!/bin/bash
case "$1" in
  s_client) cat >/dev/null; for a in "$@"; do case "$a" in *.test:443) echo "$a" > "$OSSL_DIR/host.$$" ;; esac; done; sleep 1; echo x ;;
  x509) cat >/dev/null; echo "notAfter=Dec  1 12:00:00 2099 GMT" ;;
esac
O
chmod +x "$tmp/bin/openssl"; export OSSL_DIR="$tmp/ossl"; mkdir -p "$OSSL_DIR"
cat > "$app/providers/zcert.sh" <<'FAKE'
zcert_meta() { printf '%s\n' '{"id":"zcert","label":"Cert","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{}}'; }
zcert_ready() { return 0; }
zcert_json() { echo '[{"id":"1","name":"a","url":"https://a.test"},{"id":"2","name":"b","url":"https://b.test"},{"id":"3","name":"c","url":"https://c.test"},{"id":"4","name":"d","url":"https://d.test"}]'; }
zcert_has() { return 1; }
FAKE
printf '{"enabled":["zcert"]}' > "$DEPLOYS_CONFIG/providers.json"
t0=$SECONDS; out="$(PATH="$tmp/bin:$PATH" fake certs --json 2>/dev/null)"; took=$((SECONDS - t0))
expect "certs: every host, in order, with days left" "$(jq -c '[.[] | [.host, (.daysLeft > 1000)]]' <<<"$out")" '[["a.test",true],["b.test",true],["c.test",true],["d.test",true]]'
[ "$took" -lt 4 ] && ok "certs: four hosts at once ($took s)" || fail "certs: at once" "took $took s"

# --- 85: providers enable does not say "on" when the file could not be written ---
mkdir -p "$tmp/badjq"; printf '#!/bin/bash\nfor a in "$@"; do [ "$a" = "--arg" ] && exit 5; done\nexec %s "$@"\n' "$(command -v jq)" > "$tmp/badjq/jq"; chmod +x "$tmp/badjq/jq"
out="$(PATH="$tmp/badjq:$PATH" fake providers enable netlify 2>&1)"; rc=$?
pf=0; for f in "$DEPLOYS_CONFIG"/providers.*; do [ -e "$f" ] && pf=$((pf + 1)); done
expect "providers enable: a failed write is an error, no temp file left" "$rc:$(echo "$out" | grep -c 'is on'):$pf" "1:0:1"

expect "providers enable: the lock is released after a failed write" "$([ -e "$DEPLOYS_CONFIG/locks/providers" ] && echo held || echo free)" free
fake providers enable netlify >/dev/null 2>&1
mkdir -p "$DEPLOYS_CONFIG/locks/providers"; echo "$$" > "$DEPLOYS_CONFIG/locks/providers/pid"
out="$(fake providers enable netlify 2>&1 & p=$!; sleep 3; kill $p 2>/dev/null; wait $p 2>/dev/null)"
expect "providers enable: a held lock keeps the switch waiting (nothing written)" "$(echo "$out" | grep -c 'is on')" 0
rm -rf "$DEPLOYS_CONFIG/locks/providers"
expect "providers enable: the lock is released after a write" "$([ -e "$DEPLOYS_CONFIG/locks/providers" ] && echo held || echo free)" free
echo
[ "$fails" = 0 ] && echo "ideas-cli2: all passed" || echo "ideas-cli2: $fails failed"
[ "$fails" = 0 ]
