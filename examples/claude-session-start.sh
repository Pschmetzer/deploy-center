#!/bin/bash
# claude-session-start.sh — a Claude Code SessionStart hook: a few lines of state as context for the new session.
#
#   - the branch and how far it is behind origin/main (and ahead), from what git already knows
#   - how full the Mac is: the first lines of `deploys perf status`
#   - open merge conflicts of your pull requests: `deploys prs --json` (asks GitHub, so only with DEPLOYS_SESSION_CONFLICTS=1)
#
# Read-only. It changes no file, no git state and no setting of yours; it does not fetch (DEPLOYS_SESSION_FETCH=1 runs
# `git fetch origin main` first, with a time limit), and it starts no build or deploy. Whatever is missing (no git folder, no
# `deploys`, no answer in time) is left out; it always exits 0, so a session never fails to start because of it.
# What it prints goes to Claude as context (a SessionStart hook's stdout does).
#
# Install: nothing is installed for you. Copy this file to ~/.claude/hooks/session-start.sh (chmod +x) and add it to
# ~/.claude/settings.json yourself:
#
#   { "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "$HOME/.claude/hooks/session-start.sh", "timeout": 20 } ] } ] } }
#
# Env: DEPLOYS (the CLI, default `deploys` on PATH), DEPLOYS_SESSION_FETCH=1, DEPLOYS_SESSION_CONFLICTS=1,
#      DEPLOYS_SESSION_BASE (default origin/main), DEPLOYS_HOOK_TIMEOUT (seconds per call, default 8).
cat >/dev/null 2>&1 || true   # the hook's JSON on stdin is not needed; read it so Claude Code never writes into a closed pipe
lim="${DEPLOYS_HOOK_TIMEOUT:-8}"
case "$lim" in ''|*[!0-9]*) lim=8 ;; esac
run() { if command -v timeout >/dev/null 2>&1; then timeout "$lim" "$@"; elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$lim" "$@"; else "$@"; fi; }
cli="${DEPLOYS:-deploys}"
base="${DEPLOYS_SESSION_BASE:-origin/main}"
lines=()

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  [ "${DEPLOYS_SESSION_FETCH:-0}" != 1 ] || run git fetch --quiet origin "${base#origin/}" >/dev/null 2>&1 || true
  br="$(git symbolic-ref --short -q HEAD 2>/dev/null || echo "(detached $(git rev-parse --short HEAD 2>/dev/null))")"
  if git rev-parse --verify --quiet "$base" >/dev/null 2>&1; then
    # shellcheck disable=SC2046
    set -- $(git rev-list --left-right --count "$base...HEAD" 2>/dev/null)
    behind="${1:-0}"; ahead="${2:-0}"
    if [ "$behind" = 0 ]; then s="up to date with $base"; else s="$behind commit(s) behind $base"; fi
    [ "$ahead" = 0 ] || s="$s, $ahead ahead"
    lines+=("Git: branch $br, $s (as of the last fetch).")
    [ "$behind" = 0 ] || lines+=("  Update before you start: git fetch origin && git rebase $base (or merge it); do not force-push someone else's branch.")
  else
    lines+=("Git: branch $br ($base is not known here).")
  fi
  dirty="$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
  [ "${dirty:-0}" = 0 ] || lines+=("  $dirty changed or untracked file(s) in the working tree.")
fi

if command -v "$cli" >/dev/null 2>&1; then
  ps="$(run "$cli" perf status 2>/dev/null | head -n 3)" || ps=""
  [ -z "$ps" ] || lines+=("Mac (deploys perf status):" "$(printf '%s\n' "$ps" | sed 's/^/  /')")
  if [ "${DEPLOYS_SESSION_CONFLICTS:-0}" = 1 ] && command -v jq >/dev/null 2>&1; then
    n="$(run "$cli" prs --json 2>/dev/null | jq -r '.summary.conflicts // empty' 2>/dev/null)" || n=""
    case "$n" in ''|0) ;; *) lines+=("Open pull requests with merge conflicts: $n (deploys prs shows which).") ;; esac
  fi
fi

[ "${#lines[@]}" -eq 0 ] || printf '%s\n' "${lines[@]}"
exit 0
