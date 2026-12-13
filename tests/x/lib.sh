# Shared by tests/x/*.sh: a temp config and journal, ok/fail/expect, and `cli` to run deploys with them.
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
cli() { bash ./deploys "$@"; }
# away_from_midnight [seconds]: a test that takes "today" apart from the run waits until the day cannot change under it.
away_from_midnight() { local s; s=$((86400 - 10#$(date +%H) * 3600 - 10#$(date +%M) * 60 - 10#$(date +%S))); [ "$s" -gt "${1:-60}" ] || sleep "$((s + 1))"; }
