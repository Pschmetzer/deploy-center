#!/bin/bash
# docs/IDEAS.md, command line: the journal chain after a crash, cron lines, checks before a start. No network, no real projects.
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
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export PATH="$tmp/bin:$PWD/tests/stubs:$PATH"
root="$PWD"
# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
cli() { bash "$root/deploys" "$@" $(yes_for "$@"); }

# --- a last line without its newline (a crash) still links to the next entry ---
printf '%s' '{"at":"2026-12-01T00:00:00Z","platform":"cli","name":"x","result":"ok","seconds":null,"detail":"d","prevHash":null}' > "$DEPLOYS_JOURNAL"
DEPLOYS_READONLY=1 cli deploy-changed --yes >/dev/null 2>&1   # refused in observer mode: written to the journal as skipped
expect "journal: two lines after a cut-off line" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" 2
cli journal verify >/dev/null 2>&1; expect "journal verify: the chain holds after a cut-off line" "$?" 0

# --- cron lines past 59 minutes are whole hours ---
command -v launchctl >/dev/null 2>&1 || {
  line="$(cli schedule every 2h 2>&1 | sed -n 2p)"
  case "$line" in "0 */2 * * * "*) ok "cron line for 2h" ;; *) fail "cron line for 2h" "$line" ;; esac
  line="$(cli schedule every 30m 2>&1 | sed -n 2p)"
  case "$line" in "*/30 * * * * "*) ok "cron line for 30m" ;; *) fail "cron line for 30m" "$line" ;; esac
  cli schedule every off >/dev/null 2>&1 || true
}

# --- deploy --timeout is checked before anything starts ---
out="$(cli deploy shop --wait --timeout 30x 2>&1)"; rc=$?
expect "deploy --timeout 30x: refused" "$rc" 2
case "$out" in *"Nothing was started"*) ok "deploy --timeout 30x: says nothing started" ;; *) fail "deploy --timeout 30x: message" "$out" ;; esac

# --- the help lists each command once ---
expect "help: report listed once" "$(grep -c '^#   deploys report ' deploys)" 1

# --- tmp_sweep also cleans the rescue's git index ---
grep -q "stranded-idx" deploys && ok "tmp_sweep knows stranded-idx" || fail "tmp_sweep knows stranded-idx" missing

echo; [ "$fails" = 0 ] && echo "ideas-cli: all passed" || echo "ideas-cli: $fails failed"
[ "$fails" = 0 ]
