#!/bin/bash
# Audit findings batch: die_usage --json, DEPLOYS_KEEP_CLAUDE_CONFIG, env-check hook guard, break-glass acks, trusted policy file.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
SELF_CLI="$PWD/deploys"

# 1. die_usage with --json: exit 2 and the error line on stdout
out="$("$SELF_CLI" env-check --json 2>/dev/null)"; rc=$?
expect "die_usage --json: exit 2" "$rc" 2
expect "die_usage --json: {error:{code:usage}} on stdout" "$(jq -r '.error.code' <<<"$out" 2>/dev/null)" usage

# 2. DEPLOYS_KEEP_CLAUDE_CONFIG: only 1 keeps the environment's folder
mkdir -p "$DEPLOYS_CONFIG/claude-profiles/work"; echo '{"active":"work"}' > "$DEPLOYS_CONFIG/claude.json"
for v in "" 1 yes; do
  got="$( ( export DEPLOYS_LIB=1 CLAUDE_CONFIG_DIR=/mine DEPLOYS_KEEP_CLAUDE_CONFIG="$v"; . ./deploys; echo "$CLAUDE_CONFIG_DIR" ) )"
  if [ "$v" = 1 ]; then expect "keep=1 keeps CLAUDE_CONFIG_DIR" "$got" /mine; else expect "keep='$v' switches to the saved account" "$got" "$DEPLOYS_CONFIG/claude-profiles/work"; fi
done

# 3. env-check never treats the hook platform as listing variables
expect "env-check: guard for hook" "$(grep -c '\[ "\$PLAT" = hook \]' lib/x-env-check.sh)" 1

# 5. break-glass: an ack of `deploys team ack` (ref = at) closes the forced deploy like a followup
out="$( ( export DEPLOYS_LIB=1; . ./deploys
  e='[{"kind":"forced","at":1000,"project":"p1","by":"a"},{"kind":"forced","at":2000,"project":"p2","by":"a"},{"kind":"ack","ref":1000,"project":"p1","by":"b","at":1500,"note":"checked"}]'
  change_breakglass_from "$e" 100000 48 | jq -c '[.[] | [.project, .open]]' ) )"
expect "breakglass: acked forced deploy is not open" "$out" '[["p1",false],["p2",true]]'

# 7. the deploy gates read the shared files only, not ./deploy-center.json of the current folder
mkdir -p "$tmp/wd"; echo '{"requireTicket":true,"breakGlassTeams":["@x/y"],"requireSignedCommits":true}' > "$tmp/wd/deploy-center.json"
out="$( ( export DEPLOYS_LIB=1; . ./deploys; cd "$tmp/wd" || exit 1; identity_policy_files ) )"
expect "policy file: ./deploy-center.json is ignored" "$out" '[]'
out="$( ( export DEPLOYS_LIB=1; . ./deploys; cd "$tmp/wd" || exit 1; identity_file "" | jq -r .requireTicket ) )"
expect "identity_file keeps reading ./deploy-center.json for the identity commands" "$out" true

echo; [ "$fails" = 0 ] && echo "cli audit batch tests: all ok" || { echo "cli audit batch tests: $fails failed"; exit 1; }
