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
rm -f "$tmp/bin/claude"
if [ "$fails" = 0 ]; then echo "all tests passed"; else echo "$fails failed"; exit 1; fi
