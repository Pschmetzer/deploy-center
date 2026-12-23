#!/bin/bash
# Regression tests for bugs found by reading deploys and lib/*.sh: one block per bug, written to fail first.
# No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
export PATH="$PWD/tests/stubs:$PATH"   # never the real vercel: it opens a login page
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_LIB=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e

# --- journal: a last line that was cut off (no newline) must not swallow the next entry ---
export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
printf '%s\n%s' '{"at":"2026-01-01T00:00:00Z","name":"a"}' '{"at":"2026-01-02T00:00:00Z","na' > "$DEPLOYS_JOURNAL"
journal_add vercel demo started "after a torn line" 2>/dev/null
expect "journal_add: the new entry is a line of its own after a torn last line" \
  "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.name // "broken"' 2>/dev/null)" "demo"
expect "journal_add: the torn line stays one broken line (nothing is merged into it)" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "3"
unset DEPLOYS_JOURNAL

# --- journal: a lock file left by a killed run is taken over, not waited out for every line ---
export DEPLOYS_JOURNAL="$tmp/journal2.jsonl"
( exit 0 ) & dead=$!; wait "$dead"
echo "$dead" > "$DEPLOYS_JOURNAL.lock"; touch -t 202001010000 "$DEPLOYS_JOURNAL.lock"
t0=$SECONDS; said="$(journal_add vercel demo started "stale lock" 2>&1)"; dt=$((SECONDS - t0))
expect "journal_add: a stale lock file is taken over without a warning" "$said|$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')|$([ -e "$DEPLOYS_JOURNAL.lock" ] && echo locked)" "|1|"
[ "$dt" -le 3 ] && ok "journal_add: a stale lock costs no wait (${dt}s)" || fail "journal_add: a stale lock costs no wait" "${dt}s"
unset DEPLOYS_JOURNAL

# --- http_retry_after: a number too big for bash arithmetic is still "more than a minute" ---
printf 'HTTP/1.1 429\r\nRetry-After: 99999999999999999999999\r\n\r\n' > "$tmp/h-big"
w="$(http_retry_after "$tmp/h-big")"
expect "http_retry_after: a huge number is capped, so the caller's integer tests still work" \
  "$([ "${#w}" -le 10 ] && [ "$w" -gt 60 ] 2>/dev/null && echo capped)" "capped"
printf 'HTTP/1.1 429\r\nRetry-After: 08\r\n\r\n' > "$tmp/h-08"
expect "http_retry_after: 08 is eight seconds, not an octal error" "$(http_retry_after "$tmp/h-08"):$(( 1 + $(http_retry_after "$tmp/h-08") ))" "8:9"
printf 'HTTP/1.1 429\r\nRetry-After: Wed, 21 Oct 2099 07:28:00 GMT\r\n\r\n' > "$tmp/h-date"
w="$(http_retry_after "$tmp/h-date")"
expect "http_retry_after: an HTTP date in the future is a long wait" "$([ "$w" -gt 3600 ] 2>/dev/null && echo long)" "long"
printf 'HTTP/1.1 429\r\nRetry-After: Wed, 21 Oct 2015 07:28:00 GMT\r\n\r\n' > "$tmp/h-past"
expect "http_retry_after: an HTTP date in the past is 0" "$(http_retry_after "$tmp/h-past")" "0"
printf 'HTTP/1.1 429\r\nretry-after: 7\r\nRetry-After: 9\r\n\r\n' > "$tmp/h-two"
expect "http_retry_after: the last header counts, in any letter case" "$(http_retry_after "$tmp/h-two")" "9"
printf 'HTTP/1.1 429\r\nRetry-After: soon\r\n\r\n' > "$tmp/h-junk"
expect "http_retry_after: junk is no wait" "$(http_retry_after "$tmp/h-junk")" ""

# --- exit codes: docs/CLI.md says a wrong call (Usage:, an unknown option or command) is 2, an error is 1 ---
cli() { env -u DEPLOYS_LIB bash ./deploys "$@"; }
for c in "freeze add" "freeze remove" "freeze remove x" "journal" "journal bogus" "hooks" "scan log" "check show" "ai" "autofix --only" \
         "frobnicate" "ignore --bogus" "idle --bogus" "doctor --bogus" "deploy-changed --bogus" "journal export --bogus"; do
  read -ra cw <<<"$c"
  expect "exit code: a wrong call is 2: deploys $c" "$(cli "${cw[@]}" >/dev/null 2>&1; echo $?)" "2"
done
expect "exit code: an error that is no wrong call stays 1 (a date that is none)" "$(cli journal export --since x >/dev/null 2>&1; echo $?)" "1"

# --- ai_add_usage: a damaged ai-usage.json must not make the monthly cap count nothing for ever ---
printf '{"%s": 5' "$(ai_month)" > "$AI_USAGE"
ai_add_usage 100 2>/dev/null
expect "ai_add_usage: a damaged usage file starts again instead of dropping the count" "$(ai_used)" "100"
expect "ai_add_usage: no temp file is left behind" "$(find "$CONFIG_DIR" -maxdepth 1 -name '.ai-usage.*' | wc -l | tr -d ' ')" "0"
ai_add_usage 20 2>/dev/null
expect "ai_add_usage: and it keeps adding" "$(ai_used)" "120"

# --- ignore: a damaged ignored.json is named, nothing is changed, no lock or temp file stays ---
printf '["a"' > "$DEPLOYS_CONFIG/ignored.json"
out="$(cli ignore web 2>&1)"; rc=$?
expect "ignore: a damaged list is an error (1) that names the file" "$rc:$(grep -c 'ignored.json' <<<"$out")" "1:1"
expect "ignore: the damaged file is left as it is" "$(cat "$DEPLOYS_CONFIG/ignored.json")" '["a"'
expect "ignore: no lock and no temp file are left" "$(find "$DEPLOYS_CONFIG" -maxdepth 1 \( -name 'ignored.json.lock' -o -name '.ignore.*' \) | wc -l | tr -d ' ')" "0"
expect "ignore --list: a damaged list is named too" "$(cli ignore --list 2>&1 | grep -c 'ignored.json')" "1"
rm -f "$DEPLOYS_CONFIG/ignored.json"

# --- budget: no answer from `deploys costs` is "could not be read" (warn, or stop with --strict), not a jq crash ---
printf '#!/bin/bash\nexit 1\n' > "$tmp/nocosts"; chmod +x "$tmp/nocosts"
printf '#!/bin/bash\nexit 0\n' > "$tmp/emptycosts"; chmod +x "$tmp/emptycosts"
echo '{"monthlyUsd":8,"strict":false}' > "$DEPLOYS_CONFIG/budget.json"
load_savings
for stub in nocosts emptycosts; do
  b="$(SELF="$tmp/$stub" budget_json 0 2>&1)"; rc=$?
  expect "budget ($stub): the spending is unknown, not a crash" "$rc:$(jq -r '.spentUsd == null and (.why | length > 0)' <<<"$b" 2>/dev/null)" "0:true"
done
rm -f "$DEPLOYS_CONFIG/budget.json"
echo '{"monthlyUsd":"50"}' > "$DEPLOYS_CONFIG/budget.json"
b="$( (budget_json 0) 2>&1)"; rc=$?
expect "budget: a text amount is a message, not a jq error" "$rc:$(grep -c -E 'jq:|could not be read' <<<"$b")" "1:1"
rm -f "$DEPLOYS_CONFIG/budget.json"

# --- changed, deploy-changed, plan: a read that gave nothing at all is "could not tell" (exit 1), not a table or a jq crash ---
nc="$tmp/nocfg"; mkdir -p "$nc/c" "$nc/h" "$nc/bin"
# Stand-ins for the CLIs: the real vercel, started with an empty HOME, opens a login page in the browser.
for cli in vercel gh glab; do printf '#!/bin/sh\necho "Error: not logged in" >&2\nexit 1\n' > "$nc/bin/$cli"; chmod +x "$nc/bin/$cli"; done
for c in "changed" "deploy-changed" "deploy-changed --yes" "plan" "plan --json"; do
  read -ra cw <<<"$c"
  out="$(DEPLOYS_CONFIG="$nc/c" HOME="$nc/h" DEPLOYS_NO_GITHUB=1 DEPLOYS_VERCEL_NO_KEYCHAIN=1 PATH="$nc/bin:$PATH" env -u DEPLOYS_LIB bash ./deploys "${cw[@]}" 2>&1)"; rc=$?
  expect "deploys $c: nothing could be read is an error (1)" "$rc" "1"
  expect "deploys $c: no jq error, no missing command, no table or promise after the error" \
    "$(grep -c -E 'jq:|command not found|PLATFORM|Would deploy|Nothing to deploy' <<<"$out")" "0"
done

[ "$fails" = 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
