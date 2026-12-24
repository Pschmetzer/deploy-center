#!/bin/bash
# Round 37 (docs/IDEEN-37.md, cli): numbers with a leading 0, test overrides, every page of alerts, exit codes. No network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":60,"detail":""}' > "$DEPLOYS_JOURNAL"
cli() { bash ./deploys "$@" >/dev/null 2>&1; echo $?; }
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys; '"$1"; }

# "08" and "09" are eight and nine, not bad octal numbers.
expect "flaky --within 08m: runs" "$(cli flaky --within 08m)" 0
expect "flaky --within 09h: runs" "$(cli flaky --within 09h)" 0
expect "pairs --within 08m: runs" "$(cli pairs --within 08m)" 0
expect "since --hours 08: runs" "$(cli since --hours 08)" 0
expect "control history --days 08: runs" "$(cli control history --days 08)" 0
expect "control history --last 09: runs" "$(cli control history --last 09)" 0

# Test overrides only in tests.
expect "tasks: DEPLOYS_TASKS_CLOCK outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_TASKS_CLOCK="2001-01-01 00:00 1" lib tasks_clock | grep -c '^2001')" 0
expect "tasks: and read in tests" "$(DEPLOYS_TASKS_CLOCK="2001-01-01 00:00 1" lib tasks_clock)" "2001-01-01 00:00 1"
expect "tasks: DEPLOYS_TASKS_LOGINS outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_TASKS_LOGINS='{"x":"fake"}' lib tasks_logins 2>/dev/null | grep -c fake)" 0
expect "claude browser: the folder override outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_CLAUDE_BROWSER_DIR=/made/up lib xclaude_dir)" "$DEPLOYS_CONFIG/claude-browser"
expect "worktree deps: the OS override outside tests is not read" \
  "$(DEPLOYS_TESTING="" DEPLOYS_WTDEPS_OS=Plan9 lib wtdeps_os)" "$(uname -s)"

# Every page of open alerts: a critical one on page 2 counts.
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case " $* " in
  *" --paginate "*dependabot*) echo '[{"security_advisory":{"severity":"low","summary":"a"},"security_vulnerability":{"package":{"name":"p1"}}}]'
                               echo '[{"security_advisory":{"severity":"critical","summary":"b"},"security_vulnerability":{"package":{"name":"p2"}}}]' ;;
  *dependabot*) echo '[{"security_advisory":{"severity":"low","summary":"a"},"security_vulnerability":{"package":{"name":"p1"}}}]' ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
expect "vulns: alerts from every page" "$(PATH="$tmp/bin:$PATH" lib 'vulns_alerts acme/shop' | jq -c 'map(.severity)')" '["low","critical"]'

# Bad values are usage errors (exit 2).
expect "tasks add --minute x: exit 2" "$(cli tasks add acme/web --blocks a --every hourly --minute x)" 2
expect "tasks add --days x: exit 2" "$(cli tasks add acme/web --blocks a --days mon)" 2
expect "checklist remove with no number: exit 2" "$(cli checklist remove shop x)" 2
expect "note with a bad project name: exit 2" "$(cli note 'a b' text)" 2
expect "codex schedule on 25:00: exit 2" "$(cli codex schedule on 25:00)" 2

# codex schedule status --json carries the time (null while nothing is scheduled).
expect "codex schedule status --json: at is a key" "$(bash ./deploys codex schedule status --json 2>/dev/null | jq -r 'has("at")')" true

echo
[ "$fails" = 0 ] && echo "All round 37 CLI tests passed." || { echo "$fails failed."; exit 1; }
