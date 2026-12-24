#!/bin/bash
# hook-log.sh — one line per hook decision for `deploys hook-stats`, and "this session waits for you" for
# `deploys approvals`. Two ways to use it; neither blocks, allows or changes anything.
#
# 1. In a hook of your own (perf-gate, stale-guard, ...): source it and call dc_hook_log when the hook decides.
#      . "$HOME/.claude/hooks/hook-log.sh"
#      dc_hook_log stale-guard blocked "branch is 40 commits behind origin/main" "$input"
#    <hook> a short name, <decision> blocked, held, waited, asked or passed, <reason> a short text (no command line, no
#    secret: it is written to a file), <input> the hook's JSON from stdin (for session_id and the folder; optional).
#
# 2. As a Claude Code hook by itself, for the sessions that wait for you (configure it in ~/.claude/settings.json for the
#    events Notification, UserPromptSubmit, PreToolUse and SessionEnd; `deploys hook-stats --setup` prints the entry):
#      Notification with "permission_prompt" or "idle_prompt"   the session waits for your answer: a line (decision
#                                                              asked) and a mark in <config>/hooks/waiting/<session>.json
#      any other of those events                               the session goes on: the mark is removed
#
# <config> is DEPLOYS_CONFIG, else ~/.config/deploys. The log is <config>/hook-events.jsonl: {at, hook, decision,
# session, folder (its last part only), reason}, cut to its last 5000 lines when it passes 2 MB. Every error of its own
# is ignored: the hook always exits 0 and prints nothing.

dc_hook_dir() { printf '%s' "${DEPLOYS_CONFIG:-$HOME/.config/deploys}"; }

# dc_hook_log <hook> <decision> [<reason>] [<hook input JSON>]
dc_hook_log() {
  command -v jq >/dev/null 2>&1 || return 0
  local d f line
  d="$(dc_hook_dir)"; f="$d/hook-events.jsonl"
  mkdir -p "$d" 2>/dev/null || return 0
  line="$(jq -cn --arg h "${1:-hook}" --arg dec "${2:-passed}" --arg r "${3:-}" --arg in "${4:-}" '
    ($in | try fromjson catch {}) as $i
    | {at: (now | floor | todate), hook: ($h | .[0:40]), decision: ($dec | .[0:20]),
       session: (($i.session_id // "") | tostring | gsub("[^A-Za-z0-9_-]"; "") | .[0:64]),
       folder: (($i.cwd // "") | tostring | split("/") | map(select(. != "")) | last // ""),
       reason: ($r | gsub("[[:cntrl:]]"; " ") | .[0:200])}' 2>/dev/null)" || return 0
  ( umask 077; printf '%s\n' "$line" >> "$f" ) 2>/dev/null || return 0
  # Keep it small: past 2 MB only the last 5000 lines stay.
  if [ "$(wc -c < "$f" 2>/dev/null || echo 0)" -gt 2097152 ]; then
    # its own name per process: two hooks trimming at once must not empty each other's copy
    tail -n 5000 "$f" > "$f.$$.tmp" 2>/dev/null && mv -f "$f.$$.tmp" "$f" 2>/dev/null || rm -f "$f.$$.tmp" 2>/dev/null
  fi
  return 0
}

# Run as a hook (not sourced): the waiting mark.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  input="$(cat 2>/dev/null)" || exit 0
  command -v jq >/dev/null 2>&1 || exit 0
  IFS=$'\037' read -r sid ev kind msg < <(jq -r '[(.session_id // "" | tostring | gsub("[^A-Za-z0-9_-]"; "")), (.hook_event_name // ""),
      (if .hook_event_name != "Notification" then ""
       elif (.notification_type // "") == "permission_prompt" or ((.message // "") | test("permission"; "i")) then "permission"
       elif (.notification_type // "") == "idle_prompt" or ((.message // "") | test("waiting for your input"; "i")) then "input"
       else "" end),
      ((.message // "") | gsub("[[:cntrl:]]"; " ") | .[0:160])] | map(tostring) | join("\u001f")' <<<"$input" 2>/dev/null) || exit 0
  [ -n "$sid" ] || exit 0
  w="$(dc_hook_dir)/hooks/waiting"
  if [ "$ev" = Notification ]; then
    [ -n "$kind" ] || exit 0
    mkdir -p "$w" 2>/dev/null || exit 0
    # The first notice of a wait keeps its time: a reminder of the same wait does not start it again.
    if [ ! -f "$w/$sid.json" ]; then
      jq -cn --arg s "$sid" --arg k "$kind" --arg m "$msg" --arg in "$input" '($in | try fromjson catch {}) as $i
        | {session: $s, kind: $k, since: (now | floor), message: $m,
           folder: (($i.cwd // "") | tostring | split("/") | map(select(. != "")) | last // "")}' > "$w/$sid.json.tmp" 2>/dev/null \
        && mv -f "$w/$sid.json.tmp" "$w/$sid.json" 2>/dev/null
      dc_hook_log claude-code asked "$kind" "$input"
    fi
  else
    rm -f "$w/$sid.json" 2>/dev/null
  fi
  exit 0
fi
