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

if [ "$fails" = 0 ]; then echo "all tests passed"; else echo "$fails failed"; exit 1; fi
