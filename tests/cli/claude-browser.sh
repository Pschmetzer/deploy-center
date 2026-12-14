#!/bin/bash
# Tests for `deploys claude` (lib/x-claude.sh): a made-up app in the background answers the inbox the way the Mac app
# does. No real app, browser or account is touched.
# Run: bash tests/cli/claude-browser.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
export DEPLOYS_CLAUDE_BROWSER_DIR="$tmp/cb" DEPLOYS_CLAUDE_BROWSER_NOAPP=1
mkdir -p "$tmp/cb/inbox" "$tmp/cb/outbox" "$tmp/seen"

# The made-up app: answers each request by its cmd and keeps a copy of what it was asked.
(
  for _ in $(seq 1 300); do
    for f in "$tmp"/cb/inbox/*.json; do
      [ -f "$f" ] || continue
      id="$(basename "$f" .json)"; cp "$f" "$tmp/seen/$id.json"; c="$(jq -r .cmd "$f")"; rm -f "$f"
      case "$c" in
        status) a='{"ok":true,"archivedLastWeek":3,"autoClean":true,"accounts":[{"id":"00000000-0000-4000-8000-000000000001","label":"work@example.com","signedIn":true,"waiting":2}]}' ;;
        list) a='{"ok":true,"account":"x","rows":[{"id":"session_ABC","title":"Fix login","status":"Cloud · Merged","finished":true},{"id":"session_DEF","title":"New page","status":"Cloud · Running","finished":false}]}' ;;
        archive) a='{"ok":true,"result":"archived"}' ;;
        cleanup) a='{"ok":true,"entries":[{"session":"session_ABC","title":"Fix login","action":"would-archive"}]}' ;;
        *) a='{"ok":false,"error":"unknown command"}' ;;
      esac
      printf '%s' "$a" > "$tmp/cb/outbox/$id.json"
    done
    sleep 0.2
  done
) &
app=$!
trap 'kill $app 2>/dev/null; rm -rf "$tmp"' EXIT

out="$(./deploys claude status 2>&1)"
case "$out" in *"Archived in 7 days: 3"*"signed in "*"work@example.com"*"2 waiting"*) ok "status: summary and account" ;; *) fail "status" "$out" ;; esac
out="$(./deploys claude list 2>&1)"
case "$out" in *"2 cloud sessions, 1 finished"*"done  session_ABC"*) ok "list: rows and finished" ;; *) fail "list" "$out" ;; esac
out="$(./deploys claude archive session_ABC 2>&1)"; expect "archive: done" "$out" "Archived session_ABC"
expect "archive: request names the session" "$(cat "$tmp"/seen/*.json | jq -r 'select(.cmd == "archive") | .session')" "session_ABC"
out="$(./deploys claude cleanup --test 2>&1)"
case "$out" in *"would-archive  session_ABC"*) ok "cleanup --test: lists what it would archive" ;; *) fail "cleanup" "$out" ;; esac
expect "cleanup --test: test flag sent" "$(cat "$tmp"/seen/*.json | jq -r 'select(.cmd == "cleanup") | .test')" "true"
out="$(./deploys claude status --json 2>&1)"; expect "status --json: raw answer" "$(jq -r .archivedLastWeek <<<"$out")" "3"

./deploys claude archive 'session_A;rm' >/dev/null 2>&1; expect "archive: refuses a bad id" "$?" "2"
./deploys claude archive notasession >/dev/null 2>&1; expect "archive: refuses a non-session id" "$?" "2"
./deploys claude archive >/dev/null 2>&1; expect "archive: needs an id" "$?" "2"
./deploys claude frobnicate >/dev/null 2>&1; expect "unknown command: usage" "$?" "2"
expect "inbox empty afterwards" "$(ls "$tmp/cb/inbox" | wc -l | tr -d ' ')" "0"

[ "$fails" = 0 ] && echo "all claude-browser tests passed" || { echo "$fails failed"; exit 1; }
