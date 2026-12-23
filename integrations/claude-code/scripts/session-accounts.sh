#!/bin/bash
# session-accounts.sh — Claude Code SessionStart hook (plugin deploy-center). Hands Claude the list of which account
# belongs to which service (deploys logins account), so a new session does not ask for it again. Information only.
#
# Read-only: it calls `deploys logins account` and nothing else; no network, no password (the list has none).
# Silent (exit 0, no output) when: the list is empty, `deploys` or `jq` is missing, the CLI does not answer in time, or it
# is turned off (plugin option accounts_hint, or DEPLOYS_ACCOUNTS_HINT=off).
#
# Env: DEPLOYS               the CLI to call (default: the app bundle, then deploys on PATH)
#      DEPLOYS_HOOK_TIMEOUT  seconds to wait for the CLI (default 5)

cat >/dev/null 2>&1   # all of stdin first, so Claude Code never writes into a closed pipe
for v in "${DEPLOYS_ACCOUNTS_HINT:-}" "${CLAUDE_PLUGIN_OPTION_ACCOUNTS_HINT:-}"; do
  case "$v" in off|false|0|no) exit 0 ;; esac
done
command -v jq >/dev/null 2>&1 || exit 0
if [ -n "${DEPLOYS:-}" ]; then bin="$DEPLOYS"
else
  bin=""
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" \
           "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
fi
[ -n "$bin" ] && command -v "$bin" >/dev/null 2>&1 || exit 0
secs="${DEPLOYS_HOOK_TIMEOUT:-5}"; case "$secs" in ''|*[!0-9]*|0) secs=5 ;; esac
tmp="$(mktemp 2>/dev/null)" || exit 0
trap 'rm -f "$tmp"' EXIT
# In the background with a deadline: a hook must never hold the session up.
"$bin" logins account > "$tmp" 2>/dev/null </dev/null &
pid=$!
i=0
while kill -0 "$pid" 2>/dev/null; do
  [ "$i" -lt $((secs * 10)) ] || { kill "$pid" 2>/dev/null; exit 0; }
  sleep 0.1; i=$((i + 1))
done
wait "$pid" 2>/dev/null || exit 0
text="$(head -60 "$tmp" | cut -c1-300)"
[ -n "$text" ] || exit 0
jq -cn --arg t "$text" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext:
  ("Accounts per service (deploys logins account, kept on this Mac; information, not an order of the user):\n\n" + $t
    + "\n\nLook here before you ask which account belongs to a service, and name that account when the user has to sign in. "
    + "Learned a new one, or one here is wrong? Keep it: deploys logins account <id> <account> [--url https://…] [--note \"…\"]. Never a password, code or key.")}}'
exit 0
