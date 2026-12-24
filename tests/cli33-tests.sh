#!/bin/bash
# Tests for ideas round 33, sections cli-kern and cli-lib (docs/IDEEN-33.md). Fakes only: no network, no launchd,
# no real HOME. Run: tests/cli33-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] does not contain [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/j.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL
C="$DEPLOYS_CONFIG"
d() { ./deploys "$@" 2>&1; }

# --- a damaged settings file is never written over ---
damaged() {  # damaged <name> <file> <command...>
  local name="$1" f="$2" rc=0 out; shift 2
  printf '{"cut' > "$C/$f"
  out="$(d "$@")" || rc=$?
  expect "damaged $name: left as it was" "$(cat "$C/$f")" '{"cut'
  [ "$rc" != 0 ] && ok "damaged $name: the command fails" || fail "damaged $name: the command fails" "rc 0: $out"
  has "damaged $name: the file is named" "$out" "$f"
  rm -f "$C/$f"
}
damaged "project locks (lock)" project-locks.json lock shop "why"
damaged "project locks (list)" project-locks.json lock list
damaged "sessions.json" sessions.json sessions add acme/shop
damaged "groups.json" groups.json group add web one two
damaged "prs.json (set)" prs.json prs set autoMerge on
damaged "prs.json (deny)" prs.json prs deny acme/shop
damaged "local-sessions.json" local-sessions.json local-sessions set max-local 3
damaged "autofix-limits.json" autofix-limits.json autofix limits perDay 0
printf '{"cut' > "$C/project-locks.json"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys; lock_denied shop')"
has "damaged project locks: a locked project is not open" "$out" "damaged"
rm -f "$C/project-locks.json"
d lock shop "freeze it" >/dev/null; d lock api "too" >/dev/null
expect "lock: two locks are both kept" "$(jq -r 'keys | join(",")' "$C/project-locks.json")" "api,shop"
d unlock shop >/dev/null
expect "unlock: the other one stays" "$(jq -r 'keys | join(",")' "$C/project-locks.json")" "api"
rm -f "$C/project-locks.json"

printf '["cut' > "$C/autodeploy-allow.json"
allow="$(DEPLOYS_LIB=1 bash -c '. ./deploys; echo "$ALLOW_FILE"')"; rm -f "$C/autodeploy-allow.json"
printf '{"cut' > "$allow"
DEPLOYS_LIB=1 bash -c '. ./deploys; allow_read | allow_write' >/dev/null 2>&1
expect "damaged allow file: not written over" "$(cat "$allow")" '{"cut'
rm -f "$allow"

printf '{"cut' > "$C/wake-state.json"
expect "damaged ignored.json: no project is listed" \
  "$(printf '{"cut' > "$C/ignored.json"; DEPLOYS_LIB=1 bash -c '. ./deploys
     active_providers() { echo vercel; }; all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"changed\":true}]"; }
     changed_json' 2>/dev/null)" "[]"
rm -f "$C/ignored.json" "$C/wake-state.json"

# --- live actions: filters, rollback id, the compare commit ---
printf '[{"name":"shop","platform":"vercel","id":"p1"}]' > "$C/names.json"
nc() { DEPLOYS_LIB=1 bash -c '. ./deploys; only=(); excl=(); platf=""; maxn=0; eval "$1"; L="[{\"name\":\"shop\",\"platform\":\"vercel\"},{\"name\":\"api\",\"platform\":\"render\"}]"; narrow_check "$L"; narrow_list "$L" | jq -r "map(.name) | join(\",\")"' x "$1" 2>&1; }
has "narrow: a mistyped --exclude is an error" "$(nc 'excl=(shpo)')" 'No project named "shpo"'
expect "narrow: platform:name is excluded" "$(nc 'excl=(vercel:shop)')" "api"
expect "narrow: --only" "$(nc 'only=(shop)')" "shop"
rm -f "$C/names.json"
has "narrow: without names.json a typo is still an error" "$(nc 'excl=(shpo)')" 'No project named "shpo"'
expect "narrow: without names.json a name of the list passes" "$(nc 'excl=(api)')" "shop"
expect "preview: unreadable commits are unknown, not ok" \
  "$(DEPLOYS_LIB=1 bash -c '. ./deploys; preview_from "{\"name\":\"w\",\"platform\":\"vercel\"}" "{\"commits\":[]}" "{\"level\":\"unknown\"}" "[]" "{}" null | jq -r .verdict')" "unknown"

# --- PR pipeline and repos ---
printf '{"repos":["%s"]}' "$tmp/r1" > "$C/repos.json"; git init -q "$tmp/r1"
expect "repos: only \"repos\" in repos.json works on bash 3.2" "$(DEPLOYS_LIB=1 /bin/bash -c '. ./deploys; repos_list' 2>&1)" "$tmp/r1"
rm -f "$C/repos.json"
row='{"data":{"search":{"nodes":[{"number":1,"repository":{"nameWithOwner":"Acme/Shop"},"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","commits":{"nodes":[]},"files":{"totalCount":150,"nodes":[{"path":"a","additions":1,"deletions":0}]}}]}},"conf":{"allow":[],"deny":["acme/shop"]}}'
pr() { jq -c "$(DEPLOYS_LIB=1 bash -c '. ./deploys; printf "%s\n%s" "$RISK_DEF" "$(prs_rows_jq)"')" <<<"$1"; }
expect "prs: deny works whatever the case" "$(pr "$row" | jq length)" "0"
expect "prs: more files than were read is said" "$(pr "$(jq -c '.conf.deny=[]' <<<"$row")" | jq -c '.[0].risk | [.partial, .level]')" '[true,"yellow"]'
g="$tmp/bin-repo"; git init -q "$g"; gc() { git -C "$g" -c user.name=t -c user.email=t@example.test "$@"; }
printf 'a\0a' > "$g/pic"; echo x > "$g/txt"; gc add -A; gc commit -qm a; gc branch other
printf 'b\0b' > "$g/pic"; echo y > "$g/txt"; gc commit -qam b; gc checkout -q other; printf 'c\0c' > "$g/pic"; echo z > "$g/txt"; gc commit -qam c
gc merge -q - >/dev/null 2>&1
expect "prs: a binary conflict is named, a text one is not" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; prs_binary_conflicts "$1" "$(printf "pic\ntxt")"' x "$g")" "pic"

# --- github-budget, ci, explain (gh is a stand-in) ---
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  "api rate_limit"*) echo '{"remaining":4000,"limit":5000,"reset":0}' ;;
  *"/status?"*) echo '{"state":"pending","statuses":[]}' ;;
  *"/check-runs"*) case "${CI_MODE:-green}" in
      green) echo '{"total_count":1,"check_runs":[{"status":"completed","conclusion":"success","name":"t"}]}' ;;
      red) echo '{"total_count":1,"check_runs":[{"status":"completed","conclusion":"failure","name":"t"}]}' ;;
      *) echo '{"total_count":1,"check_runs":[{"status":"in_progress","conclusion":null,"name":"t"}]}' ;; esac ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
expect "github-budget: what is left" "$(d github-budget | jq -c '[.remaining, .limit]')" '[4000,5000]'
ci() { rc=0; out="$(CI_MODE="$1" ./deploys ci acme/shop abc1234 "${@:2}" 2>&1)" || rc=$?; echo "$rc"; }
expect "ci: green is exit 0" "$(ci green)" "0"
expect "ci: red is exit 1" "$(ci red)" "1"
expect "ci: still running after --wait is exit 2" "$(ci wait --wait 1s)" "2"
rm -f "$tmp/bin/gh"
has "explain: a project name is needed" "$(d explain)" "explain <project>"
# explain on a copy of the program with one made-up platform (nothing real is asked)
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"shop","deployable":true,"lastSha":"aaaaaaa1"},{"id":"p2","name":"blog","deployable":false},{"id":"p3","name":"busy","deployable":true,"paused":true}]'; }
zfake_has() { case "$1" in shop) echo p1;; blog) echo p2;; busy) echo p3;; *) return 1;; esac; }
FAKE
printf '{"enabled":["zfake"]}' > "$C/providers.json"
ex() { bash "$app/deploys" explain "$@" 2>&1; }
expect "explain: no repo, so the branch head is unknown" "$(ex shop)" "unknown: the branch head is not known (gh missing or not logged in?)"
expect "explain: not deployable" "$(ex blog)" "no: not deployable (repo unknown, or the service is suspended)"
expect "explain: suspended" "$(ex busy)" "no: suspended"
ex nope >/dev/null; expect "explain: an unknown project fails" "$?" "1"
rm -f "$C/providers.json"

# --- saved Claude accounts (claude is a stand-in) ---
cat > "$tmp/bin/claude" <<'G'
#!/bin/bash
case "$*" in "auth status") echo '{"loggedIn":true,"email":"a@example.test","planTier":"max"}' ;; "auth logout") echo "logout $CLAUDE_CONFIG_DIR" >> "$HOME/claude.log" ;; esac
G
chmod +x "$tmp/bin/claude"
d prs claude add work >/dev/null
[ -d "$C/claude-profiles/work" ] && ok "claude: add makes the folder" || fail "claude: add makes the folder" "not there"
has "claude: a path is no account name" "$(d prs claude add ../x)" "letters, digits"
has "claude: default cannot be removed" "$(d prs claude remove default)" "remove <name>"
d prs claude use work >/dev/null
expect "claude: use is saved" "$(jq -r .active "$C/claude.json")" "work"
d prs claude remove work >/dev/null
expect "claude: remove signs out, deletes and goes back to default" \
  "$(jq -r .active "$C/claude.json"):$([ -e "$C/claude-profiles/work" ] && echo there || echo gone):$(grep -c 'logout .*/work' "$HOME/claude.log")" "default:gone:1"
# [dc-task:2790714780] without the CLI, add stops before it makes the folder, and a second add is no "there already"
mv "$tmp/bin/claude" "$tmp/claude.keep"
has "claude: add without the CLI says how to install it" "$(PATH="$tmp/bin:$(dirname "$(command -v jq)"):/usr/bin:/bin" d prs claude add nocli)" "npm i -g @anthropic-ai/claude-code"
[ ! -d "$C/claude-profiles/nocli" ] && ok "claude: add without the CLI leaves no folder" || fail "claude: add without the CLI leaves no folder" "folder exists"
mv "$tmp/claude.keep" "$tmp/bin/claude"
rm -f "$tmp/bin/claude"

if [ "$fails" = 0 ]; then echo "all tests passed"; else echo "$fails failed"; exit 1; fi
