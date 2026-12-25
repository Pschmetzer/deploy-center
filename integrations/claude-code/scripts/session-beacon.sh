#!/bin/bash
# session-beacon.sh — Claude Code hook (plugin deploy-center) for SessionStart, UserPromptSubmit, PreToolUse,
# PostToolUse, PostToolUseFailure, Notification, Stop and SessionEnd. Two jobs, both off unless the plugin option session_control
# (or DEPLOYS_SESSION_CONTROL=1) is on:
#
#  1. Heartbeat: one small JSON file per session in <config>/control/sessions/<session_id>.json with the folder, the
#     Claude Code process, the last event and, while a Bash call runs, its command and start time. `deploys control
#     list` reads these files to tell working, waiting and stuck sessions apart. A Notification that Claude Code waits
#     for a permission answer or for input is kept as `asking` until the next step: shown, never answered. Pure shell and jq: no `deploys` call,
#     no network, nothing started.
#  2. Inbox: a message the user wrote in Deploy Center (`deploys control send`) for this session is handed to Claude at
#     the next hook that can carry text: after a tool call or a prompt as added context, before a tool call when the
#     message asks Claude to stop (the call is denied with the message as the reason), or when Claude is about to end
#     its turn (the turn goes on with the message; never twice in a row, so it cannot loop).
#
# It only adds context or denies a tool call. It never allows anything on its own and never runs text from the inbox.
# Inbox files must belong to the user and must not be readable by others; anything else is moved aside as `.refused` and logged.
# Every error of its own is exit 0 without output: it never blocks work on its own fault.
#
# Input: the hook JSON on stdin (session_id, cwd, transcript_path, hook_event_name, tool_name, tool_input, ...).

input="$(cat 2>/dev/null)" || exit 0
on=0
for v in "${DEPLOYS_SESSION_CONTROL:-}" "${CLAUDE_PLUGIN_OPTION_SESSION_CONTROL:-}"; do
  case "$v" in 1|on|true|yes) on=1 ;; 0|off|false|no) on=0; break ;; esac
done
[ "$on" = 1 ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

IFS=$'\037' read -r sid ev tool cwd tpath stopact ask cmd < <(jq -r '[
  (.session_id // ""), (.hook_event_name // ""), (.tool_name // ""), (.cwd // ""), (.transcript_path // ""),
  ((.stop_hook_active // false) | tostring),
  # a Notification: what Claude Code waits for (notification_type, or older versions: the message)
  (if .hook_event_name != "Notification" then ""
   elif (.notification_type // "") == "permission_prompt" or ((.message // "") | test("permission"; "i")) then "permission"
   elif (.notification_type // "") == "idle_prompt" or ((.message // "") | test("waiting for your input"; "i")) then "input"
   else "" end),
  ((.tool_input.command // "") | gsub("[\t\n\r]"; " ") | .[0:240])
] | map(tostring) | join("\u001f")' <<<"$input" 2>/dev/null) || exit 0
sid="${sid//[^A-Za-z0-9_-]/}"
[ -n "$sid" ] && [ -n "$ev" ] || exit 0

base="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/control"
sdir="$base/sessions" idir="$base/inbox"
umask 077
mkdir -p "$sdir" "$idir" 2>/dev/null || exit 0
now="$(date +%s)"
hb="$sdir/$sid.json"

# The Claude Code process this hook belongs to: the nearest ancestor that is `claude` (found once, then kept).
pid=""
[ -f "$hb" ] && pid="$(jq -r '.pid // empty' "$hb" 2>/dev/null)"
if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
  pid="" p="$PPID" i=0
  while [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null && [ "$i" -lt 8 ]; do
    # The executable itself (comm), not its arguments: the sh -c that runs this hook names the plugin folder.
    c="$(ps -o comm= -p "$p" 2>/dev/null)"
    [ "${c##*/}" = claude ] && { pid="$p"; break; }
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"; i=$((i+1))
  done
  [ -n "$pid" ] || pid="$PPID"
fi

# --- heartbeat -----------------------------------------------------------------------------------------------------
state=working bash_cmd="" bash_since=0
case "$ev" in
  Stop) state=waiting ;;
  SessionEnd) state=ended ;;
esac
if [ "$ev" = PreToolUse ] && [ "$tool" = Bash ]; then bash_cmd="$cmd"; bash_since="$now"; fi
tmp="$hb.$$"
if jq -n --arg sid "$sid" --arg cwd "$cwd" --arg tp "$tpath" --argjson pid "${pid:-0}" --arg ev "$ev" --arg tool "$tool" \
     --arg st "$state" --arg bc "$bash_cmd" --arg cmd "$cmd" --argjson bs "$bash_since" --argjson now "$now" \
     --arg ask "$ask" --arg entry "${CLAUDE_CODE_ENTRYPOINT:-}" --slurpfile old <( [ -f "$hb" ] && cat "$hb" || echo '{}' ) '
  ($old[0] // {}) as $o
  | {session: $sid, cwd: (if $cwd == "" then ($o.cwd // "") else $cwd end),
     transcript: (if $tp == "" then ($o.transcript // "") else $tp end), pid: $pid, entrypoint: $entry,
     startedAt: ($o.startedAt // $now), lastAt: $now, lastEvent: $ev, lastTool: (if $tool == "" then $o.lastTool else $tool end),
     state: (if $ev == "Notification" then ($o.state // "working") else $st end),
     # when its turn ended: a later Notification (an idle reminder) does not move it
     waitingSince: (if $ev == "Stop" then $now elif $ev == "Notification" then $o.waitingSince else null end),
     asking: (if $ev == "Notification" then (if $ask == "" then $o.asking else {kind: $ask, since: $now} end)
              elif ($ev | test("^(PreToolUse|PostToolUse|PostToolUseFailure|UserPromptSubmit|SessionEnd)$")) then null
              else $o.asking end),
     tools: (($o.tools // 0) + (if $ev == "PreToolUse" then 1 else 0 end)),
     prompts: (($o.prompts // 0) + (if $ev == "UserPromptSubmit" then 1 else 0 end)),
     failures: (($o.failures // 0) + (if $ev == "PostToolUseFailure" then 1 else 0 end)),
     bash: (if $ev == "PreToolUse" and $bc != "" then {command: $bc, since: $bs}
            elif ($ev | test("^(Stop|SessionEnd|UserPromptSubmit)$")) then null
            # only the running command itself ends it: a Read or a subagent beside a hung test does not
            elif ($ev | test("^PostToolUse(Failure)?$")) and $tool == "Bash" and ($cmd == "" or $cmd == $o.bash.command) then null
            else $o.bash end)}' > "$tmp" 2>/dev/null; then
  mv -f "$tmp" "$hb" 2>/dev/null
else
  rm -f "$tmp" 2>/dev/null
fi

# --- go on at Stop (deploys control nudge --on-stop on) -------------------------------------------------------------
# A turn that ends right after announcing its next step ("Next I will …", "Als Nächstes …") and asks the user nothing
# is a turn that stopped without a reason: it goes on once. Never twice in a row (stop_hook_active), never when the
# last paragraph asks something, and never while a message waits in the inbox (that one is handed over below).
box="$idir/$sid.jsonl"
if [ "$ev" = Stop ] && [ "$stopact" != true ] && [ ! -f "$box" ] && [ -f "$tpath" ] && [ -O "$tpath" ] \
   && jq -e '.onStop == true' "$base/nudge.json" >/dev/null 2>&1; then
  if tail -n 60 "$tpath" 2>/dev/null | jq -Rse '
      split("\n") | map(fromjson? // empty | select(type == "object" and .type == "assistant" and (.message.content | type) == "array"))
      | (last // {}) as $m
      | ([$m.message.content[]? | select(.type == "tool_use") | .name] | length == 0)
        and ([$m.message.content[]? | select(.type == "text") | .text] | join("\n") | split("\n\n") | map(select(test("\\S"))) | last // ""
             | ascii_downcase
             | (test("\\?|soll ich|möchtest du|willst du|should i|shall i|do you want|would you like|want me to|let me know|please confirm|approve") | not)
               and test("(next,? i(.ll| will)|now i(.ll| will)|i(.ll| will) now|let me now|als nächstes|jetzt (baue|mache|schreibe|teste|kümmere)|ich (baue|mache|schreibe) (jetzt|nun|als nächstes))"))' >/dev/null 2>&1; then
    { printf '%s\t%s\t%s\n' "$now" "Stop" "go on: the turn ended after announcing its next step" >> "$base/delivered-$sid.log"; } 2>/dev/null
    jq -cn '{decision: "block", systemMessage: "Deploy Center: the turn went on (it ended after announcing a next step).",
      reason: "Deploy Center: you announced your next step and then ended your turn without asking the user anything. Do that step now. If you really need the user, ask one clear question instead."}'
    exit 0
  fi
fi

# --- inbox ---------------------------------------------------------------------------------------------------------
[ -f "$box" ] || exit 0
# Only a file of this user, not group- or world-writable or -readable; anything else is not ours to deliver.
if [ ! -O "$box" ] || [ -n "$(find "$box" -perm -004 -o -perm -040 -o -perm -020 -o -perm -002 2>/dev/null)" ]; then
  # Not ours to deliver: moved aside (not deleted), and said so in the delivery log.
  mv -f "$box" "$box.refused" 2>/dev/null || rm -f "$box"
  { printf '%s\t%s\t%s\n' "$now" "$ev" "inbox refused: the file is not private to this user, kept as $box.refused"; } >> "$base/delivered-$sid.log" 2>/dev/null
  exit 0
fi

# Too old to hand over: a message Deploy Center wrote by itself after an hour; a stop after an hour when it would go
# out with a new prompt (what it should stop is long over), and after a day in any case. What the user typed is kept
# and says how old it is. A message without "at" counts as new.
agedef='def age: if (.at | type) == "number" then $now - .at else 0 end;
  def stale: if .from == "auto" then age > 3600
    elif .kind == "stop" then age > 86400 or ($ev == "UserPromptSubmit" and age > 3600) else false end;
  def written: age as $a | if $a >= 172800 then "(written \($a / 86400 | floor) days ago) " elif $a >= 86400 then "(written 1 day ago) "
    elif $a >= 3600 then "(written \($a / 3600 | floor) h ago) " else "" end;'
# One line that does not parse (half written) must not take the others with it.
jqbox() { jq -Rc 'fromjson? | objects' "$2" 2>/dev/null | jq -sr --argjson now "$now" --arg ev "$ev" "$agedef $1" 2>/dev/null; }
stops="$(jqbox '[.[] | select(.kind == "stop" and (stale | not))] | length' "$box")" || stops=0
case "$ev" in
  PreToolUse) [ "${stops:-0}" -gt 0 ] || exit 0 ;;
  PostToolUse|PostToolUseFailure|UserPromptSubmit) ;;
  Stop) [ "$stopact" = true ] && exit 0 ;;
  *) exit 0 ;;
esac

# Claim the file first, so two hooks of one session never hand the same message over twice.
claim="$box.$$"
mv -f "$box" "$claim" 2>/dev/null || exit 0
bad="$(jq -Rr 'select(test("\\S") and ((try (fromjson | type) catch "") != "object"))' "$claim" 2>/dev/null)"
# A turn that ends on a stop takes the stop only: what else was typed waits for the next prompt.
only='true'
if [ "$ev" = Stop ] && [ "${stops:-0}" -gt 0 ]; then
  only='.kind == "stop"'
  jq -Rc 'fromjson? | objects | select(.kind != "stop")' "$claim" >> "$box" 2>/dev/null
fi
text="$(jqbox '[.[] | select((stale | not) and ('"$only"')) | written as $w | (.text // "") | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; " ") | .[0:2000]
  | select(length > 0) | $w + .] | join("\n- ")' "$claim")"
old="$(jqbox '[.[] | select(stale and ('"$only"')) | written + (.text // "")] | join("; ")' "$claim")"
rm -f "$claim"
if [ -n "$bad" ]; then
  { printf '%s\n' "$bad" >> "$box.refused"; printf '%s\t%s\t%s\n' "$now" "$ev" "unreadable inbox line(s), kept in $box.refused" >> "$base/delivered-$sid.log"; } 2>/dev/null
fi
[ -s "$box" ] || rm -f "$box"
[ -z "$old" ] || { printf '%s\t%s\t%s\n' "$now" "$ev" "$(printf 'dropped as too old: %s' "$old" | tr '\n\t' '  ' | cut -c1-300)" >> "$base/delivered-$sid.log"; } 2>/dev/null
[ -n "$text" ] || exit 0
{ printf '%s\t%s\t%s\n' "$now" "$ev" "$(printf '%s' "$text" | tr '\n\t' '  ' | cut -c1-300)" >> "$base/delivered-$sid.log"; } 2>/dev/null

if [ "${stops:-0}" -gt 0 ]; then
  msg="Deploy Center, from the user: stop what you are doing now. Do not start the next step; finish your turn with a short status of where you are and what is left. Their words:
- $text"
else
  msg="Deploy Center, from the user (typed in the Deploy Center app while you were working):
- $text"
fi

case "$ev" in
  PreToolUse)
    jq -cn --arg m "$msg" '{systemMessage: "Deploy Center: message delivered (stop).",
      hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $m}}' ;;
  Stop)
    # Already stopping: a stop message needs nothing more; anything else keeps the turn going with the message.
    if [ "${stops:-0}" -gt 0 ]; then jq -cn '{systemMessage: "Deploy Center: the session stopped as asked."}'
    else jq -cn --arg m "$msg" '{decision: "block", reason: $m, systemMessage: "Deploy Center: message delivered."}'; fi ;;
  *)
    jq -cn --arg ev "$ev" --arg m "$msg" '{systemMessage: "Deploy Center: message delivered.",
      hookSpecificOutput: {hookEventName: $ev, additionalContext: $m}}' ;;
esac
exit 0
