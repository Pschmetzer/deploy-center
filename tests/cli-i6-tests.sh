#!/bin/bash
# docs/IDEEN-6.md section 3, rounds of this list: autofix on every host with build logs, errors as JSON with
# --json, Linux notifications, the Vercel dashboard address, costs and github-budget for people. Fakes only.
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

# 345: a host with build logs counts with phase failed; one without logs (the hook) does not.
rule="$( (DEPLOYS_LIB=1 . ./deploys; af_rule; printf '%s' "$AUTOFIX_FAILED") )"
expect "autofix: a failed Railway build counts" "$(jq -n '{platform:"railway", phase:"failed"}' | jq "$rule")" true
expect "autofix: a Railway build that is ready does not" "$(jq -n '{platform:"railway", phase:"ready"}' | jq "$rule")" false
expect "autofix: a failed hook (no logs) does not" "$(jq -n '{platform:"hook", phase:"failed"}' | jq "$rule")" false
expect "autofix: Vercel ERROR still counts" "$(jq -n '{platform:"vercel", latestState:"ERROR"}' | jq "$rule")" true
expect "autofix --only takes railway" "$( (DEPLOYS_LIB=1 . ./deploys; af_platform_ok railway && echo yes) )" yes
expect "autofix --only refuses the hook" "$( (DEPLOYS_LIB=1 . ./deploys; af_platform_ok hook || echo no) )" no

# 303: --json errors are JSON on stdout too (the text stays on stderr).
out="$(bash deploys costs abc --json 2>/dev/null)"; rc=$?
expect "costs abc --json: usage error as JSON, exit 2" "$rc:$(printf '%s' "$out" | jq -r .error.code)" "2:usage"
expect "without --json: nothing on stdout" "$(bash deploys costs abc 2>/dev/null)" ""

# 305: piped, github-budget and costs stay JSON (for_people only talks to a terminal).
expect "for_people: a pipe gets the JSON" "$( (DEPLOYS_LIB=1 . ./deploys; echo '{"a":1}' | for_people '"text"') )" '{"a":1}'

# 377: notify-send on Linux when there is a display and no command of your own.
cat > "$tmp/bin/notify-send" <<'SH'
#!/bin/bash
printf '%s|' "$@" > "$NS_OUT"
SH
chmod +x "$tmp/bin/notify-send"
( export PATH="$tmp/bin:$PATH" NS_OUT="$tmp/ns" DISPLAY=:0; unset DEPLOYS_NOTIFY_CMD
  DEPLOYS_LIB=1 . ./deploys; command -v osascript >/dev/null 2>&1 || af_notify "web is live" >/dev/null )
if command -v osascript >/dev/null 2>&1; then ok "notify-send: skipped on macOS"
else expect "notify-send gets the message as an argument" "$(cat "$tmp/ns" 2>/dev/null)" "-a|Deploy Center|Deploy Center|web is live|"; fi

# 350: the dashboard slug is read once and kept with its team.
calls="$tmp/calls"
( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh
  vercel_team() { echo team_abc; }
  vercel_call() { echo "$1" >> "$calls"; echo '{"slug":"example-team"}'; }
  vercel_slug; vercel_slug ) > "$tmp/slug"
expect "vercel_slug: the team slug, twice" "$(tr '\n' ' ' < "$tmp/slug")" "example-team example-team "
expect "vercel_slug: asked once" "$(wc -l < "$calls" | tr -d ' ')" 1
( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh
  vercel_team() { echo team_other; }
  vercel_call() { echo '{"slug":"bad slug/"}'; }
  printf '[%s]' "$(vercel_slug)" ) > "$tmp/slug2"
expect "vercel_slug: another team asks again, an odd slug is dropped" "$(cat "$tmp/slug2")" "[]"

# 576 (round 2): the journal notes where a start came from (DEPLOYS_SOURCE), one short word or nothing.
jr() { ( DEPLOYS_LIB=1 . ./deploys; DEPLOYS_SOURCE="$1" journal_add vercel shop started "x" ) 2>/dev/null; tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.source // "none"'; }
expect "journal: source mcp" "$(jr mcp)" mcp
expect "journal: an odd source is left out" "$(jr 'Bad Word!')" none
expect "journal: no source, no field" "$(jr '')" none

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
