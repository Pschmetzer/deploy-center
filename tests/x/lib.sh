# Shared by tests/x/*.sh: a temp config and journal, ok/fail/expect, and `cli` to run deploys with them.
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
# More than three arguments means the shell split the call (bash 3.2 brace-expands {a,b} inside "$( )"): never a pass.
expect() { [ $# -eq 3 ] || { fail "$1" "$# arguments instead of 3"; return; }; [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
cli() { bash ./deploys "$@"; }
# fake_launchctl: a launchctl in front of the real one that knows per job whether it is loaded (`off` keeps a job file as long
# as launchd still has the job). Job files go to $tmp/agents.
fake_launchctl() {
  mkdir -p "$tmp/lc" "$tmp/agents"
  printf '%s\n' '#!/bin/bash' 'case "$1" in bootstrap) : > "$0.$(basename "$3" .plist)" ;; bootout) rm -f "$0.${2##*/}" ;; print) [ -f "$0.${2##*/}" ] ;; esac' > "$tmp/lc/launchctl"
  chmod +x "$tmp/lc/launchctl"; export PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents"
}
# away_from_midnight [seconds]: a test that takes "today" apart from the run waits until the day cannot change under it.
away_from_midnight() { local s; s=$((86400 - 10#$(date +%H) * 3600 - 10#$(date +%M) * 60 - 10#$(date +%S))); [ "$s" -gt "${1:-60}" ] || sleep "$((s + 1))"; }
