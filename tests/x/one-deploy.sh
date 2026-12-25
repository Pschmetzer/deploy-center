#!/bin/bash
# Around one deploy: redeploy (the live commit again), who, a start without its approvals in deploy-changed, the order of
# your groups, group list --graph, plan --status, status --watch. A made-up host in a copy of the program: nothing is started.
# Run: bash tests/x/one-deploy.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  auth*) exit 0 ;;
  *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;   # no deploy-center.json, in a repo that can be read
  *check-runs*) echo '{"check_runs":[]}' ;;
  */status*) echo '{"state":"success","statuses":[]}' ;;
  */commits/main*) echo '{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","commit":{"committer":{"date":"2026-01-01T00:00:00Z"},"message":"change"}}' ;;
  "api repos/acme/"*/*) exit 1 ;;
  "api repos/acme/"*) echo '{"full_name":"acme/x","default_branch":"main"}' ;;
  *) exit 1 ;;
esac
GH
cat > "$tmp/bin/curl" <<'C'
#!/bin/sh
case "$*" in
  *githubstatus*) echo '{"status":{"indicator":"major","description":"Webhooks are late"}}' ;;
  *) exit 7 ;;
esac
C
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"cancel":true,"sha":true}}'; }
zfake_ready() { return 0; }
zfake_json() { jq -nc '[["p1","shop"],["p2","blog"],["p3","api"]] | map({id:.[0], name:.[1], repo:"acme/\(.[1])", ref:"main", lastSha:("a" * 40), lastBy:"mia", auto:false, deployable:true})'; }
zfake_has() { case "$1" in shop) echo p1;; blog) echo p2;; api) echo p3;; *) return 1;; esac; }
zfake_deploy_json() {
  [ "$1" != "${REFUSE:-}" ] || { : > "$CONFIG_DIR/team-refused.$$"; echo "Error: approvals" >&2; return 1; }
  [ "$1" != "${BREAK:-}" ] || return 1
  echo "deploy $*" >> "$CALLS"; echo "{\"id\":\"dpl_$1\",\"state\":\"building\"}"; }
zfake_status() { printf 'dpl_p1\tready\tREADY\n'; }
zfake_latest() { printf 'dpl_p1\tready\tREADY\n'; }
FAKE
fake() { bash "$app/deploys" "$@"; }
printf '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
export CALLS="$tmp/calls"; : > "$CALLS"
a40="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

# --- redeploy ---
expect "redeploy: without --yes nothing starts, it names the live commit" "$(fake redeploy shop 2>&1 | grep -c 'Would build aaaaaaa of shop'),$(wc -l < "$CALLS" | tr -d ' ')" "1,0"
fake redeploy shop --yes >/dev/null 2>&1
expect "redeploy --yes: exactly the live commit" "$(cat "$CALLS")" "deploy p1 --sha $a40"
: > "$CALLS"; echo '{"deny":[{"days":["mon","tue","wed","thu","fri","sat","sun"],"reason":"closed"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "redeploy: a closed window holds" "$(fake redeploy shop --yes >/dev/null 2>&1; echo "$?"),$(cat "$CALLS")" "1,"
fake redeploy shop --yes --force "hotfix" >/dev/null 2>&1
expect "redeploy --force: the reason is handed on" "$(wc -l < "$CALLS" | tr -d ' '),$(grep -c hotfix "$DEPLOYS_JOURNAL")" "1,1"
rm "$DEPLOYS_CONFIG/window.json"; : > "$CALLS"
expect "redeploy: an observer is refused" "$(DEPLOYS_READONLY=1 fake redeploy shop --yes >/dev/null 2>&1; echo "$?"),$(cat "$CALLS")" "1,"

# --- who ---
{ printf '%s\n' '{"at":"2026-03-01T10:00:00Z","platform":"Fake","name":"shop","result":"other","detail":"Started from the terminal at abc1234 (dpl_1)","by":"tom","source":"codex"}' \
  '{"at":"2026-03-02T10:00:00Z","platform":"Fake","name":"blog","result":"live","detail":"","by":"tom"}' \
  '{"at":"2026-03-03T10:00:00Z","platform":"Fake","name":"shop","result":"live","detail":""}'; } > "$DEPLOYS_JOURNAL"
expect "who: the newest first, this project only, and the host's word" "$(fake who shop --json | jq -c '[.hostSays, (.starts | map([.by, .source, .sha]))]')" '["mia",[[null,null,null],["tom","codex","abc1234"]]]'
expect "who: an unknown one is not guessed" "$(fake who shop --limit 1 | grep -c 'not recorded')" 1

# --- approvals missing: skipped, not failed ---
: > "$DEPLOYS_JOURNAL"
out="$(REFUSE=p1 fake deploy-changed --yes --json 2>/dev/null)"; rc=$?
expect "approvals: skipped, the run is no failure, the others start" "$rc $(jq -c '[.[] | [.name, .action]] | sort' <<<"$out")" '0 [["api","started"],["blog","started"],["shop","skipped"]]'
expect "approvals: the reason says how to ask" "$(jq -r '.[] | select(.name == "shop") | .reason' <<<"$out")" "its approvals are missing (deploys team ask shop)"
expect "approvals: no failed line in the journal" "$(grep -c '"failed"' "$DEPLOYS_JOURNAL")" 0
out="$(BREAK=p1 fake deploy-changed --yes --json 2>/dev/null)"; rc=$?
expect "a start that really fails still fails the run" "$rc $(jq -r '.[] | select(.name == "shop") | .action' <<<"$out")" "1 failed"

# --- the order of a group ---
: > "$CALLS"; echo '{"site":["zfake:shop","api"]}' > "$DEPLOYS_CONFIG/groups.json"
fake deploy-changed --yes >/dev/null 2>&1
expect "deploy-changed: a group starts in its order, the others first" "$(cut -d' ' -f2 "$CALLS" | paste -sd' ' -)" "p2 p1 p3"
expect "group list --graph" "$(fake group list --graph)" "site
  zfake:shop
     └─ api  (after zfake:shop is live)"

# --- plan --status ---
fake plan --status --json 2>"$tmp/err" >"$tmp/plan"
expect "plan --status: an incident is said and the plan stays" "$(jq -c '[.incidents, (.projects | length)]' "$tmp/plan"),$(grep -c 'github reports trouble now (major): Webhooks are late' "$tmp/err")" '[[{"provider":"github","indicator":"major","description":"Webhooks are late"}],3],1'
expect "plan without --status asks no page" "$(fake plan --json 2>/dev/null | jq 'has("incidents")')" false

# --- status --watch ---
expect "status --watch: written over, each line cleared to its end" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; screen_over "a
b"' | od -An -c | tr -d ' \n')" '033[Ha033[K\nb033[K\n033[J'

# --- a newer Claude model ---
expect "ai model: a newer id is taken and used, with a note" "$(fake ai model claude-next-9 2>&1 | grep -c 'does not know claude-next-9\|set to claude-next-9'),$(fake ai model --json | jq -r '[.model, .questions.ship] | join(" ")')" "2,claude-next-9 claude-next-9"
expect "ai model: anything else is refused" "$(for m in gpt-x 'claude-../x' claude- 'claude-a b'; do fake ai model "$m" >/dev/null 2>&1; printf '%s' "$?"; done)" 1111

echo
[ "$fails" = 0 ] && echo "All tests around one deploy passed." || { echo "$fails failed."; exit 1; }
