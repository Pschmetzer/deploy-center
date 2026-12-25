# shellcheck shell=bash
# lib/desktopsessions.sh — `deploys desktop-sessions [--json]`: the Code sessions of the Claude desktop app, for every
# account signed in on this Mac, and which of them are done but still open (not archived). It writes only its own
# claude-accounts.json (what it saw of each account's auto-archive settings); it never archives or ends anything. Archiving is the Claude app's own job: "Auto-archive sessions when their pull request
# closes" (Settings → Claude Code), once in each account. Bash 3.2.
#
# Sources (read-only, docs/LOCAL-SESSIONS.md):
#   ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_*.json
#       one file per desktop session: isArchived, title, cwd, branch, prs[] (state MERGED, CLOSED or OPEN),
#       lastActivityAt (ms), interruptedAwaitingPerson, postTurnSummary {status_category, needs_action}, cliSessionId.
#       Only local_*.json is read; other files there, IndexedDB, Local Storage and .key files never are.
#   ~/.claude/sessions/<pid>.json    the live Claude Code processes: hostSessionId (= the desktop file's name),
#                                    sessionId, status (busy, idle, waiting). A pid counts only while it is alive.
#   claude agents --json             the same processes as Claude Code sees them (status busy or idle).
#   claude auth status --json        only its orgId is read, to mark the account in use; nothing else of it is kept.
#
# Done, conservatively: at least one pull request and every one MERGED or CLOSED, not busy, nobody is asked
# (interruptedAwaitingPerson unset, no needs_action, not waiting), and the summary is not review_ready or blocked.
# A completed session without a pull request is only "idle N h".
#
# Stopped: a session that is not done, not running and nobody is asked, whose transcript
# (~/.claude/projects/*/<cliSessionId>.jsonl, last 80 lines) ends in a usage limit, an API error or a turn that was cut
# off (a tool result or prompt with no answer), idle for stoppedMin minutes (10). A turn the person stopped
# ("[Request interrupted by user") never counts. There is no clean way to resume a desktop session from outside the app
# (docs/LOCAL-SESSIONS.md), so a stopped session is shown with a link that opens it in the Claude app; `wake` (off until
# turned on) hands it a "weiter" through the session control inbox once its limit has reset (see below).
#
# Tests: DEPLOYS_DESKTOP_SESSIONS_BASE points at a made-up claude-code-sessions folder, DEPLOYS_LOCAL_SESSIONS_DIR at
# made-up live files, DEPLOYS_DESKTOP_SESSIONS_FIXTURE=<dir> reads <dir>/auth.json, <dir>/agents.json and <dir>/alive
# (live pids, one per line), <dir>/claude.json and <dir>/app_config.json instead of calling claude, kill -0 or reading
# ~/.claude.json and the Claude app's config.json;
# DEPLOYS_CLAUDE_PROJECTS points at made-up transcripts; DEPLOYS_DESKTOP_SESSIONS_NOW fixes the clock.

DSESS_CONF="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/desktop-sessions.json"
# close ends processes the way local-sessions stop does (lsess_end).
# shellcheck source=lib/localsessions.sh
declare -F lsess_end >/dev/null || . "${BASH_SOURCE[0]%/*}/localsessions.sh"

dsess_now() { if [ -n "${DEPLOYS_DESKTOP_SESSIONS_NOW:-}" ]; then echo "$DEPLOYS_DESKTOP_SESSIONS_NOW"; else date +%s; fi; }
dsess_base() { echo "${DEPLOYS_DESKTOP_SESSIONS_BASE:-$HOME/Library/Application Support/Claude/claude-code-sessions}"; }
dsess_live_dir() { echo "${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}"; }
dsess_projects() { echo "${DEPLOYS_CLAUDE_PROJECTS:-$HOME/.claude/projects}"; }

# Keep idle sessions going: ~/.config/deploys/nudge.json {"enabled", "from", "to", "everyMin", "lastRun"}, on, always
# (00:00-24:00) and every 30 minutes when missing. Deploy Center only keeps the settings; whatever nudges idle sessions
# (a scheduled Claude task of the user, outside this repo) asks `nudge due` first and does nothing unless it says due.
DSESS_NUDGE="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/nudge.json"
# dsess_nudge_set <jq filter>: changes nudge.json and keeps its other keys; an unreadable file is left alone (exit 1).
dsess_nudge_set() {
  local cur='{}' t
  if [ -f "$DSESS_NUDGE" ]; then cur="$(jq -c 'if type == "object" then . else error("not an object") end' "$DSESS_NUDGE" 2>/dev/null)" || return 1; fi
  mkdir -p "$(dirname "$DSESS_NUDGE")" || return 1
  t="$(mktemp "$DSESS_NUDGE.XXXXXX")" || return 1
  jq -c "$1" <<<"$cur" > "$t" && mv "$t" "$DSESS_NUDGE" || { rm -f "$t"; return 1; }
}
dsess_nudge_hm() { [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$|^24:00$ ]]; }
dsess_nudge_min() { echo $(( 10#${1%%:*} * 60 + 10#${1##*:} )); }
dsess_nudge_status() {
  jq -r 'if .enabled == false then "off" else "on" end + " · \(.from // "00:00")–\(.to // "24:00") · every \(.everyMin // 30) min"' "$DSESS_NUDGE" 2>/dev/null \
    || echo "on · 00:00–24:00 · every 30 min"
}
dsess_nudge() {
  case "${1:-status}" in
    on|off)
      local v=true; [ "$1" = off ] && v=false
      dsess_nudge_set ".enabled = $v" || { echo "Cannot write $DSESS_NUDGE" >&2; return 1; }
      echo "Keep idle sessions going: $1" ;;
    status)
      local v; v="$(jq -r 'if .enabled == false then "off" else "on" end' "$DSESS_NUDGE" 2>/dev/null || true)"
      echo "Keep idle sessions going: ${v:-on}"
      echo "  $(dsess_nudge_status)" ;;
    window)
      if [ "${2:-}" = always ]; then dsess_nudge_set '.from = "00:00" | .to = "24:00"' || return 1
      else
        dsess_nudge_hm "${2:-}" && dsess_nudge_hm "${3:-}" || { echo "Usage: deploys desktop-sessions nudge window HH:MM HH:MM|always" >&2; return 2; }
        dsess_nudge_set ".from = \"$2\" | .to = \"$3\"" || return 1
      fi
      echo "Keep idle sessions going: $(dsess_nudge_status)" ;;
    every)
      [[ "${2:-}" =~ ^[0-9]+$ ]] && [ "$2" -ge 10 ] && [ "$2" -le 1440 ] || { echo "Usage: deploys desktop-sessions nudge every <10-1440 minutes>" >&2; return 2; }
      dsess_nudge_set ".everyMin = $2" || return 1
      echo "Keep idle sessions going: $(dsess_nudge_status)" ;;
    due)
      # Exit 0 and "due" when a nudge run should go now (and remembers it), else exit 1 with the reason.
      local o; o="$(jq -c . "$DSESS_NUDGE" 2>/dev/null || true)"; [ -n "$o" ] || o='{}'
      if [ "$(jq -r '.enabled != false' <<<"$o")" != true ]; then echo "not due: off"; return 1; fi
      local from to now f t in=0
      from="$(jq -r '.from // "00:00"' <<<"$o")"; to="$(jq -r '.to // "24:00"' <<<"$o")"
      now="$(dsess_nudge_min "$(date +%H:%M)")"; f="$(dsess_nudge_min "$from")"; t="$(dsess_nudge_min "$to")"
      if [ "$f" -le "$t" ]; then [ "$now" -ge "$f" ] && [ "$now" -lt "$t" ] && in=1
      else { [ "$now" -ge "$f" ] || [ "$now" -lt "$t" ]; } && in=1; fi
      [ "$in" = 1 ] || { echo "not due: outside $from–$to"; return 1; }
      local every last nowsec; every="$(jq -r '.everyMin // 30' <<<"$o")"; last="$(jq -r '.lastRun // 0' <<<"$o")"; nowsec="$(date +%s)"
      # Two minutes of slack, so a run that fires a little early (scheduler jitter) is not skipped for a whole round.
      if [ $(( nowsec - last )) -lt $(( every * 60 - 120 )) ]; then echo "not due: next in $(( (last + every * 60 - nowsec + 59) / 60 )) min"; return 1; fi
      dsess_nudge_set ".lastRun = $nowsec" || return 1
      echo "due" ;;
    *) echo "Usage: deploys desktop-sessions nudge on|off|status|window HH:MM HH:MM|window always|every <min>|due" >&2; return 2 ;;
  esac
}

# dsess_conf_set <key> <JSON value>: sets one key of desktop-sessions.json and keeps the others; an unreadable file is
# left alone (exit 1), so labels written by hand are never lost.
dsess_conf_set() {
  local f='{}'
  if [ -f "$DSESS_CONF" ]; then f="$(jq -c 'if type == "object" then . else error end' "$DSESS_CONF" 2>/dev/null)" || { echo "$DSESS_CONF is not a JSON object; left as it is." >&2; return 1; }; fi
  mkdir -p "$(dirname "$DSESS_CONF")" || return 1
  jq --arg k "$1" --argjson v "$2" '.[$k] = $v' <<<"$f" > "$DSESS_CONF.tmp.$$" && mv "$DSESS_CONF.tmp.$$" "$DSESS_CONF"
}

# Warn when auto-archive after a PR merge is off in a Claude account: warnAutoArchive in desktop-sessions.json, off
# until turned on. While on, every look at the sessions (the app's every five minutes, or this command) sends one
# notification per account whose remembered setting is off; it comes again only after the setting was on in between.
dsess_warn() {
  case "${1:-status}" in
    on|off)
      local v=true; [ "$1" = off ] && v=false
      dsess_conf_set warnAutoArchive "$v" || return 1
      echo "Warn when auto-archive after a PR merge is off in a Claude account: $1" ;;
    status)
      echo "Warn when auto-archive after a PR merge is off in a Claude account: $(dsess_conf | jq -r 'if .warnAutoArchive then "on" else "off" end')" ;;
    *) echo "Usage: deploys desktop-sessions warn on|off|status" >&2; return 2 ;;
  esac
}

# One notification: af_notify of deploys when it is there (Mac notification and DEPLOYS_NOTIFY_CMD), else the same two
# ways here (this file also runs on its own). Nothing goes to stdout.
dsess_notify() {
  if declare -F af_notify >/dev/null; then af_notify "$1" >/dev/null 2>&1; return 0; fi
  local m="${1//\"/}"; m="${m//\\/}"   # no quote or backslash can end the AppleScript string
  [ "${DEPLOYS_NOTIFY:-1}" = 1 ] && command -v osascript >/dev/null 2>&1 \
    && osascript -e "display notification \"$m\" with title \"Deploy Center\"" >/dev/null 2>&1
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ]; then printf '%s\n' "$1" | DEPLOYS_MESSAGE="$1" bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1; fi
  return 0
}

# --idle-hours N, at least 1: "00" would make every session ready to end at once.
dsess_hours() {
  local v="$1"
  case "$v" in ""|*[!0-9]*|???????*) v=0 ;; esac
  v=$((10#$v))
  [ "$v" -ge 1 ] || { echo "--idle-hours needs a whole number of at least 1" >&2; return 2; }
  DSESS_IDLE_OVERRIDE="$v"
}

# Labels per account: {"labels": {"<account folder id>": "Work"}} in ~/.config/deploys/desktop-sessions.json.
dsess_conf() {
  local f='{}'
  [ -f "$DSESS_CONF" ] && f="$(jq -c 'if type == "object" then . else {} end' "$DSESS_CONF" 2>/dev/null || echo '{}')"
  jq -nc --argjson f "$f" --arg o "${DSESS_IDLE_OVERRIDE:-}" '{labels: {}, idleHours: 4, stoppedMin: 10, warnAutoArchive: false, wakeAfterMin: 30} + $f
    | .stoppedMin |= (if type == "number" and . >= 1 then floor else 10 end)
    | .wakeAfterMin |= (if type == "number" and . >= 1 then floor else 30 end)
    | .warnAutoArchive |= (. == true)
    | .labels |= (if type == "object" then with_entries(select(.value | type == "string")) else {} end)
    | .idleHours |= (if type == "number" and . >= 1 then floor else 4 end)
    | if ($o | length) > 0 then .idleHours = ($o | tonumber) else . end'
}

# Run on its own (bash lib/desktopsessions.sh) there is no tmp_base of deploys.
declare -F tmp_base >/dev/null || tmp_base() { printf '%s' "${TMPDIR:-/tmp}"; }

# The fields one desktop file contributes. The account and org come from the path, never from the file.
IFS= read -r -d '' DSESS_PICK <<'JQ' || true  # read, not $(cat): no process at every start
select(type == "object" and .isArchived != true)
  | (input_filename | split("/")) as $p
  | {id: ($p[-1] | rtrimstr(".json")), account: $p[-3], org: $p[-2],
     title: (.title // "" | tostring), cwd: (.cwd // "" | tostring), branch: (.branch // "" | tostring),
     prs: [(.prs // [] | if type == "array" then .[] else empty end) | select(type == "object")
           | {state: (.state // "" | tostring | ascii_upcase), number: .prNumber, repo: (.repo // null), url: (.url // null)}],
     lastActivity: (if (.lastActivityAt | type) == "number" then (.lastActivityAt / 1000 | floor) else null end),
     scheduled: ((.scheduledTaskId // null) != null),
     parent: (.spawnedFrom | if type == "object" then (.sessionId // null) else null end),
     pinned: (.isPinned == true or .pinned == true or (.pinnedAt // null) != null),
     awaiting: (.interruptedAwaitingPerson as $a | $a != null and $a != false and $a != ""),
     status: (.postTurnSummary.status_category // null),
     needsAction: ((.postTurnSummary.needs_action // "") | if type == "string" then length > 0 else . == true end),
     cli: [.cliSessionId, .lastAssistantCliSessionId | select(type == "string" and length > 0)]}
JQ
# Reads the files given to it; a batch that jq stops at a broken file is read again one by one.
IFS= read -r -d '' DSESS_READ <<'SH' || true  # read, not $(cat): no process at every start
[ $# -gt 0 ] || exit 0
jq -c "$F" "$@" 2>/dev/null || for f in "$@"; do jq -c "$F" "$f" 2>/dev/null; done
SH

# The desktop files as one JSON array. jq stops a batch at the first broken file, so a failed batch is read again
# file by file; the duplicates that leaves are dropped by id.
dsess_files() {
  local base; base="$(dsess_base)"
  [ -d "$base" ] || { echo '[]'; return 0; }
  find "$base" -mindepth 3 -maxdepth 3 -type f -name 'local_*.json' -print0 2>/dev/null \
    | F="$DSESS_PICK" xargs -0 sh -c "$DSESS_READ" _ \
    | jq -sc 'unique_by(.id)'
}

dsess_alive() {  # dsess_alive <pid>
  if [ -n "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then grep -qx "$1" "$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/alive" 2>/dev/null
  else kill -0 "$1" 2>/dev/null; fi
}

# The live processes with a pid that is still there: [{pid, host, sessionId, status}].
dsess_live() {
  local d f line pid rows found=(); d="$(dsess_live_dir)"
  local q='select(type == "object" and (.pid | type) == "number" and .pid > 0)
    | {pid, host: (.hostSessionId // "" | tostring), sessionId: (.sessionId // "" | tostring), status: (.status // "" | tostring)}'
  for f in "$d"/*.json; do [ ! -f "$f" ] || found+=("$f"); done
  # One jq for all of them; file by file only when one of them does not parse.
  if [ "${#found[@]}" = 0 ]; then rows=""
  elif ! rows="$(jq -c "$q" "${found[@]}" 2>/dev/null)"; then
    rows="$(for f in "${found[@]}"; do jq -c "$q" "$f" 2>/dev/null; done)"
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    pid="${line#\{\"pid\":}"; pid="${pid%%,*}"
    dsess_alive "$pid" && echo "$line"
  done <<<"$rows" | jq -sc '.'
}

# `claude` and its answers. In the app the PATH is short, so the usual install places are tried too.
dsess_claude() {
  local c
  for c in "${DEPLOYS_CLAUDE_BIN:-}" "$(command -v claude 2>/dev/null)" "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
    [ -n "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }
  done
  return 1
}

# Runs claude with a 10 s limit (macOS has no timeout). Prints its stdout, nothing on failure.
dsess_run_claude() {
  local c out pid w; c="$(dsess_claude)" || return 1
  out="$(mktemp "$(tmp_base)/dsess.XXXXXX")" || return 1
  "$c" "$@" >"$out" 2>/dev/null </dev/null & pid=$!
  # The watchdog keeps no pipe open (else $(...) waits for its sleep) and takes its sleep along when it is stopped.
  ( s=""; trap "kill \$s 2>/dev/null; exit 0" TERM; sleep 10 & s=$!; wait "$s"; kill "$pid" 2>/dev/null ) >/dev/null 2>&1 </dev/null & w=$!
  wait "$pid" 2>/dev/null; kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  cat "$out"; rm -f "$out"
}

# [{sessionId, status}] from claude agents --json.
dsess_agents() {
  local raw
  if [ -n "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then raw="$(cat "$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/agents.json" 2>/dev/null)"
  else raw="$(dsess_run_claude agents --json)"; fi
  jq -c '[if type == "array" then .[] else empty end | select(type == "object")
          | {sessionId: (.sessionId // "" | tostring), status: (.status // "" | tostring)}]' <<<"${raw:-[]}" 2>/dev/null || echo '[]'
}

# Only the orgId of the signed-in account; email and names in that answer are dropped right here.
dsess_active_org() {
  local raw
  if [ -n "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then raw="$(cat "$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/auth.json" 2>/dev/null)"
  else raw="$(dsess_run_claude auth status --json)"; fi
  jq -r 'if type == "object" and (.orgId | type) == "string" then .orgId else "" end' <<<"${raw:-null}" 2>/dev/null
}

# The account the CLI is signed in to: only oauthAccount.accountUuid of ~/.claude.json (it names the account folder).
dsess_active_account() {
  local f="$HOME/.claude.json"
  [ -z "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ] || f="$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/claude.json"
  [ -f "$f" ] || return 0
  jq -r '.oauthAccount.accountUuid // "" | if type == "string" then . else "" end' "$f" 2>/dev/null
}

# The account the Claude desktop app is signed in to: only lastKnownAccountUuid of its config.json. This is the
# account whose sessions the app can open and archive; the CLI (~/.claude.json) may be signed in to another one.
dsess_app_account() {
  local f="$HOME/Library/Application Support/Claude/config.json"
  [ -z "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ] || f="$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/app_config.json"
  [ -f "$f" ] || return 0
  jq -r '.lastKnownAccountUuid // "" | if type == "string" and test("^[0-9a-fA-F-]{8,}$") then . else "" end' "$f" 2>/dev/null
}
# The app's account, else the CLI's.
dsess_signed_in_account() { local a; a="$(dsess_app_account)"; [ -n "$a" ] || a="$(dsess_active_account)"; printf '%s\n' "$a"; }

# How each transcript ends, from its last 80 lines: JSON {cliSessionId: {end, key, note, mtime}}. end is finished,
# limit, error, cut (a tool result or prompt without an answer; a background task's notice does not count), tool (a tool call without its result: maybe a
# permission prompt, left alone), user-stopped or unknown. key is the uuid of that last entry (the stop point).
# Nothing of the conversation leaves this function except a limit's "resets ..." note.
IFS= read -r -d '' DSESS_TAIL <<'JQ' || true  # read, not $(cat): no process at every start
split("\n") | map(fromjson? // empty | select(type == "object"))
| map(select(.type == "assistant" or .type == "user" or (.type == "system" and (.subtype == "api_error" or .subtype == "stop_hook_summary"))))
# a notice of a background task that arrived after the turn is no sign of a stop: it is skipped
| map(select((.type == "user" and ((.message.content // "") | type == "string" and startswith("<task-notification>"))) | not))
# at: when the last real work was. A message another program put there (a nudge from another session, a notice of a
# session or task) and a reply to it that changed nothing are no activity; a reply that edits, commits, pushes, opens a
# pull request or starts an agent or session is.
| def epoch: (.timestamp // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
  def parts: (.message.content // []) | if type == "array" then . else [{type: "text", text: tostring}] end;
  def injected: (.origin.kind // "") == "peer" or (.origin == null and
    ([parts[] | .text? // empty] | join("") | ltrimstr("\n") | test("^(Another Claude session sent|<(system-reminder|task-notification|side-sessions-event|cross-session-message)[ >])")));
  def changes: any(parts[]; .type == "tool_use" and ((.name | IN("Edit", "Write", "NotebookEdit", "Agent", "Task", "mcp__ccd_session__start_session"))
    or (.name == "Bash" and ((.input.command // "") | tostring | test("git (commit|push|merge|rebase)|gh pr (create|merge)")))));
  (reduce (.[] | select((.type == "user" or .type == "assistant") and epoch != null)) as $m ({skip: false, at: null, first: null};
    ($m | epoch) as $t | .first //= $t
    | if $m.type == "user" and ([$m | parts[] | .type] | index("tool_result") | not) then
        (.skip = ($m | injected)) | if .skip then . else .at = $t end
      elif .skip and ($m | changes | not) then . else .skip = false | .at = $t end)) as $work
| (last // null) as $e
| ($e.message.content // "") as $c
| ([$c | if type == "array" then .[] else {type: "text", text: .} end]) as $parts
| ([$parts[] | (.text // (.content | if type == "array" then map(.text? // empty) | join(" ") else tostring end) // "") | tostring] | join(" ")) as $text
| {key: ($e.uuid // ""),
   at: ($work.at // $work.first),
   end: (if $e == null then "unknown"
         elif $e.type == "system" then (if $e.subtype == "stop_hook_summary" then "finished" else "error" end)
         elif $text | contains("[Request interrupted by user") then "user-stopped"
         elif $e.type == "assistant" and $e.isApiErrorMessage == true then (if $e.error == "rate_limit" then "limit" else "error" end)
         elif $e.type == "assistant" then (if any($parts[]; .type == "tool_use") then "tool" else "finished" end)
         else "cut" end),
   note: (if $e.type == "assistant" and $e.error == "rate_limit" then ($text | capture("(?<r>resets [^·\n]+)").r // null | if . then rtrimstr(" ") else . end) else null end)}
JQ

dsess_tails() {  # stdin: cli session ids, one per line
  local pj id f m out first=1; pj="$(dsess_projects)"
  printf '{'
  while IFS= read -r id; do
    case "$id" in ""|*[!0-9A-Za-z-]*) continue ;; esac
    for f in "$pj"/*/"$id.jsonl"; do [ -f "$f" ] && break; done
    [ -f "$f" ] || continue
    m="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null)"; [ -n "$m" ] || continue
    out="$(tail -n 80 "$f" 2>/dev/null | jq -Rsc --argjson m "$m" "$DSESS_TAIL + {mtime: \$m}" 2>/dev/null)" || continue
    [ -n "$out" ] || continue
    [ "$first" = 1 ] || printf ','; first=0
    printf '"%s":%s' "$id" "$out"
  done
  printf '}\n'
}

# The whole picture as JSON. Pure jq over the inputs, so the tests can feed it directly.
dsess_judge() {  # dsess_judge <files> <live> <agents> <activeOrg> <conf> <now> [tails] [activeAccount]
  # The lists go in as files (--slurpfile), not as arguments: one argument list holds about 1 MB on macOS, and a
  # thousand open sessions are more than that ("Argument list too long").
  jq -nc --slurpfile files <(printf '%s' "$1") --slurpfile live <(printf '%s' "$2") --slurpfile agents <(printf '%s' "$3") \
    --arg org "$4" --argjson conf "$5" --argjson now "$6" --slurpfile tails <(printf '%s' "${7:-null}") --arg acct "${8:-}" '
    $files[0] as $files | $live[0] as $live | $agents[0] as $agents | $tails[0] as $tails
    | ($files | map(.account) | unique) as $ids
    | ($agents | map({key: .sessionId, value: .status}) | from_entries) as $ag
    | [ $files[] | . as $s
        | ([$live[] | select(.host == $s.id or (.sessionId as $x | $s.cli | index([$x]) != null))]) as $procs
        | ([$procs[].status] + [$procs[].sessionId as $x | $ag[$x] // empty] + [$s.cli[] as $x | $ag[$x] // empty]) as $st
        | ($st | index("busy") != null) as $busy
        # A run of a scheduled task that has ended and left a note (needs_action) asks nobody any more: the next run has
        # come since. It is idle, never stopped (so no nudge) and never closable (so the note is not archived unread).
        | ($s.scheduled and $s.needsAction and ($s.awaiting | not) and ($procs | length) == 0) as $note
        | (($s.awaiting or $s.needsAction or ($st | index("waiting") != null)) and ($note | not)) as $asks
        | (($s.prs | length) > 0 and ($s.prs | all(.state == "MERGED" or .state == "CLOSED"))) as $prsDone
        | (if $s.lastActivity then ([($now - $s.lastActivity) / 3600 | floor, 0] | max) else null end) as $idleH
        | (($tails // {}) as $tails | [$s.cli[] as $x | $tails[$x] // empty | . + {cli: $x}] | max_by(.mtime) // null) as $t
        # The last real work in the transcript counts (DSESS_TAIL); the desktop file and the mtime move with every nudge.
        | (if $t.at then $t.at else ([$s.lastActivity // 0, ($t.mtime // 0)] | max) end) as $last
        | (if $last > 0 then ([($now - $last) / 60 | floor, 0] | max) else null end) as $idleM
        | (if $busy then "running"
           elif $asks then "waiting"
           elif $note then "idle"
           elif $prsDone and ($s.status != "review_ready" and $s.status != "blocked") then "done"
           elif $s.status == "review_ready" then "review"
           elif $s.status == "blocked" then "blocked"
           elif ($s.prs | length) == 0 and $s.status == "completed" then "idle"
           else "open" end) as $base
        | ($t.end // "") as $end
        | ($base != "running" and $base != "waiting" and $base != "done" and ($note | not)
           and ($end == "limit" or $end == "error" or $end == "cut")
           and $idleM != null and $idleM >= $conf.stoppedMin) as $stopped
        | ($procs | map(.pid) | unique) as $pids
        | (($base == "done" or ($base != "running" and $base != "waiting" and ($s.prs | length) == 0 and ($pids | length) == 0))
           and ($s.pinned | not) and ($note | not) and ($stopped | not) and ($end != "tool") and ($s.prs | any(.state == "OPEN") | not)
           and $idleM != null and $idleM >= ($conf.idleHours * 60)) as $closable
        | $s + {live: ($procs | length > 0), pids: $pids, closable: $closable, busy: $busy, waiting: ($asks or $note), note: $note, idleHours: $idleH, idleMin: $idleM,
                folder: ($s.cwd | split("/") | map(select(. != "")) | last // ""),
                state: (if $stopped then "stopped" else $base end),
                stopReason: (if $stopped then $t.end else null end),
                stopKey: (if $stopped then $t.key else null end),
                stopNote: (if $stopped then $t.note else null end),
                stopCli: (if $stopped then $t.cli else null end),
                stopAt: (if $stopped then $t.mtime else null end),
                userStopped: (($t.end // "") == "user-stopped"),
                openUrl: "claude://claude.ai/epitaxy/\($s.id)"} ]
    | sort_by(-(.lastActivity // 0)) as $all
    | ([$ids | to_entries[] | select(.value as $a | $all | any(.account == $a and .org == $org))] | length) as $nActive
    | [ $ids | to_entries[] | .key as $i | .value as $a
        | ($all | map(select(.account == $a))) as $mine
        | {id: $a, short: ($a | gsub("[^0-9a-fA-F]"; "") | .[0:8]),
           label: ($conf.labels[$a] // "Account \($i + 1) (\($a | gsub("[^0-9a-fA-F]"; "") | .[0:8]))"),
           active: (if $acct != "" then $a == $acct else ($org != "" and ($mine | any(.org == $org))) end),
           open: ($mine | length),
           done: ($mine | map(select(.state == "done")) | length),
           waiting: ($mine | map(select(.state == "waiting")) | length),
           running: ($mine | map(select(.state == "running")) | length),
           stopped: ($mine | map(select(.state == "stopped")) | length),
           idle: ($mine | map(select(.state == "idle" and (.idleHours // 0) >= $conf.idleHours)) | length),
           sessions: $mine} ] as $accounts
    | {time: $now, idleHours: $conf.idleHours,
       activeAmbiguous: ($acct == "" and $nActive > 1),
       candidates: [$accounts[] | .label as $l | .sessions[] | select(.closable)
                    | {account: $l, id, title, folder, prs: [.prs[] | "#\(.number // "?") \(.state | ascii_downcase)"],
                       lastActivity, idleMin, pid: (.pids[0] // null), pids, live, state}],
       totals: {accounts: ($accounts | length), open: ($all | length),
                done: ($all | map(select(.state == "done")) | length),
                waiting: ($all | map(select(.state == "waiting")) | length),
                running: ($all | map(select(.state == "running")) | length),
                stopped: ($all | map(select(.state == "stopped")) | length),
                scheduledNotes: ($all | map(select(.note)) | length),
                closable: ($all | map(select(.closable)) | length),
                accountsWithDone: ($accounts | map(select(.done > 0)) | length)},
       accounts: $accounts,
       hint: (if ($accounts | any(.done > 0)) then "Turn on \"Auto-archive sessions when their pull request closes\" (Claude app, Settings → Claude Code) in every account that has done sessions." else null end)}'
}

# Claude accounts and their auto-archive settings. The desktop app keeps ccAutoArchiveOnPrClose and
# ccAutoArchiveInactiveDays (claude_desktop_config.json, preferences) for the account signed in now only, so Deploy
# Center remembers what it saw for each account in claude-accounts.json (config folder): the signed-in account is the
# one whose session files changed last (within 30 min). Accounts come from the session folders and the per-account keys
# of the desktop config, so one that was connected before stays listed. Read: these settings, Remote Control, keep awake,
# scheduled tasks (signed-in account only) and the per-account bypass opt-in; nothing else.
DSESS_ACCTS="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/claude-accounts.json"
dsess_desktop_conf() {
  if [ -n "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then cat "$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/desktop_config.json" 2>/dev/null || echo '{}'
  else cat "$HOME/Library/Application Support/Claude/claude_desktop_config.json" 2>/dev/null || echo '{}'; fi
}
dsess_desktop_account() {  # the Claude app's account; else the account folder with the newest session file (30 min)
  local base f; f="$(dsess_app_account)"; [ -z "$f" ] || { echo "$f"; return 0; }
  base="$(dsess_base)"; [ -d "$base" ] || return 0
  f="$(find "$base" -mindepth 3 -maxdepth 3 -name 'local_*.json' -mmin -30 -print 2>/dev/null | while IFS= read -r x; do printf '%s\t%s\n' "$(mtime "$x" 2>/dev/null || echo 0)" "$x"; done | sort -rn | head -1 | cut -f2)"
  [ -n "$f" ] || return 0
  f="${f#"$base"/}"; echo "${f%%/*}"
}
dsess_accounts() {  # dsess_accounts <snapshot>: the snapshot with .claudeAccounts added; remembers what it saw
  local snap="$1" conf acct now mem
  conf="$(dsess_desktop_conf)"; acct="$(dsess_desktop_account)"; now="$(dsess_now)"
  mem="$(cat "$DSESS_ACCTS" 2>/dev/null || echo '{}')"; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$mem" || mem='{}'
  mem="$(jq -c --argjson c "$conf" --slurpfile s <(printf '%s' "$snap") --arg a "$acct" --argjson now "$now" '
    $s[0] as $s
    | (([$s.accounts[]?.id] + ([$c.preferences // {} | to_entries[] | select(.key | endswith("ByAccount")) | .value | objects | keys[]]))
      | map(select(type == "string" and test("^[0-9a-fA-F-]{8,}$"))) | unique) as $ids
    | (.accounts // {}) as $old
    | {accounts: (reduce $ids[] as $i ($old; .[$i] = ((.[$i] // {firstSeen: $now}) + {lastSeen: $now})))}
    | if $a != "" and (.accounts[$a] != null) then
        .accounts[$a].autoArchive = {onPrClose: ($c.preferences.ccAutoArchiveOnPrClose // false),
                                     inactiveDays: ($c.preferences.ccAutoArchiveInactiveDays // 0), seenAt: $now}
        | .accounts[$a].settings = {remoteControl: ($c.preferences.ccRemoteControlDefaultEnabled // false),
                                    keepAwake: ($c.preferences.keepAwakeEnabled // false),
                                    scheduledTasks: ($c.preferences.ccdScheduledTasksEnabled // false), seenAt: $now}
      else . end
    | reduce ($ids[]) as $i (.; .accounts[$i].bypassAllowed = ($c.preferences.bypassPermissionsOptInByAccount[$i] // null))' <<<"$mem" 2>/dev/null)" || mem='{"accounts":{}}'
  # The auto-archive warning: due for each account whose setting is off and that was not warned about since it last
  # changed; warnedOff is cleared once the setting is seen on, so the next change to off is told again. Read-only
  # runs mark nothing and tell nothing (else they would tell the same again and again).
  local warn due='[]'
  warn="$(dsess_conf | jq -r '.warnAutoArchive')"
  mem="$(jq -c '.accounts |= with_entries(if .value.autoArchive.onPrClose == true then .value |= del(.warnedOff) else . end)' <<<"$mem")"
  if [ "$warn" = true ] && [ -z "${DEPLOYS_READONLY:-}" ]; then
    due="$(jq -c '[.accounts | to_entries[] | select(.value.autoArchive.onPrClose == false and .value.warnedOff != true) | .key]' <<<"$mem")"
    mem="$(jq -c --argjson d "$due" 'reduce $d[] as $i (.; .accounts[$i].warnedOff = true)' <<<"$mem")"
  fi
  [ -n "${DEPLOYS_READONLY:-}" ] || { mkdir -p "$(dirname "$DSESS_ACCTS")"; printf '%s\n' "$mem" > "$DSESS_ACCTS.tmp.$$" && mv "$DSESS_ACCTS.tmp.$$" "$DSESS_ACCTS"; }
  local out line
  out="$(jq -c --argjson m "$mem" --arg a "$acct" --argjson due "$due" --argjson warn "$warn" '
    ([.accounts[]? | {key: .id, value: .label}] | from_entries) as $labels
    | .claudeAccounts = [$m.accounts | to_entries[] | .key as $k | .value as $v
        | {id: $k, short: ($k | gsub("[^0-9a-fA-F]"; "") | .[0:8]),
           label: ($labels[$k] // "Account (\($k | gsub("[^0-9a-fA-F]"; "") | .[0:8]))"),
           active: ($k == $a), lastSeen: $v.lastSeen, autoArchive: ($v.autoArchive // null),
           settings: ($v.settings // null), bypassAllowed: ($v.bypassAllowed // null)}]
      | .claudeAccounts |= sort_by(.label)
      | .warnAutoArchive = $warn
      | .archiveWarnings = [.claudeAccounts[] | select(.id as $i | $due | index($i) != null) | {id, label}]' <<<"$snap")" || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    dsess_notify "Claude account $line: auto-archive after a PR merge is off. Turn it on there: Claude → Settings → Claude Code → \"Auto-archive sessions when their pull request closes\"."
  done < <(jq -r '.archiveWarnings[].label' <<<"$out")
  printf '%s\n' "$out"
}

dsess_snapshot() {
  local now files live agents org tails
  now="$(dsess_now)"
  files="$(dsess_files)"; [ -n "$files" ] || files='[]'
  live="$(dsess_live)"; [ -n "$live" ] || live='[]'
  # Both ask the CLI, up to 10 s each: asked at the same time.
  local ot op; ot="$(mktemp "$(tmp_base)/dsess.XXXXXX")" || return 1
  dsess_active_org > "$ot" & op=$!
  agents="$(dsess_agents)"; [ -n "$agents" ] || agents='[]'
  wait "$op" 2>/dev/null || true
  org="$(cat "$ot")"; rm -f "${ot:?}"
  tails="$(jq -r '.[] | select((.prs | length) == 0 or (.prs | any(.state == "OPEN"))) | .cli[]' <<<"$files" | dsess_tails)"
  [ -n "$tails" ] || tails='{}'
  dsess_cloud_maybe_refresh
  dsess_accounts "$(dsess_judge "$files" "$live" "$agents" "$org" "$(dsess_conf)" "$now" "$tails" "$(dsess_signed_in_account)")" \
    | jq -c --slurpfile c <(dsess_cloud_view) '. + {cloud: $c[0]}'
}

dsess_print() {
  jq -r '
    def age: if . == null then "?" elif . < 48 then "\(.) h" else "\(. / 24 | floor) d" end;
    def name: if .title == "" then (if .folder == "" then .id else .folder end) else .title end;
    def prs: .prs | map("#\(.number // "?") \(.state | ascii_downcase)") | join(", ");
    .idleHours as $ih |
    "Claude desktop sessions: \(.totals.open) open across \(.totals.accounts) accounts · done, still open: \(.totals.done) · waiting on you: \(.totals.waiting) · stopped: \(.totals.stopped)\(if .totals.scheduledNotes > 0 then " · scheduled runs that left a note: \(.totals.scheduledNotes)" else "" end)",
    (if .totals.accounts == 0 then "  no desktop sessions found on this Mac" else empty end),
    (.accounts[] |
      "",
      "\(.label)\(if .active then "  (signed in now)" else "" end): \(.open) open, \(.done) done but open, \(.waiting) waiting on you, \(.stopped) stopped, \(.running) running",
      (.sessions[] | select(.state == "done") | "  done     \(name) — \(.folder) — \(prs) — \(.idleHours | age) ago"),
      (.sessions[] | select(.state == "waiting") | "  waiting  \(name) — \(.folder)"),
      (.sessions[] | select(.state == "stopped") | "  stopped  \(name) — \(.folder) — \(.stopReason)\(if .stopNote then " (\(.stopNote))" else "" end) — open: \(.openUrl)"),
      (.sessions[] | select(.state == "idle" and (.idleHours // 0) >= $ih) | "  idle \(.idleHours | age)  \(name) — \(.folder) (no pull request)"),
      (if .done > 0 then "  Archiving is the Claude app'"'"'s job: turn on \"Auto-archive sessions when their pull request closes\" (Settings → Claude Code) in this account." else empty end)),
    (if (.claudeAccounts // []) | length > 0 then "", "Settings per Claude account (Claude → Settings → Claude Code; known once the account was signed in):",
      (.claudeAccounts[] | "  \(.label)\(if .active then "  (signed in now)" else "" end): " +
        (if .autoArchive == null then "unknown (sign in to this account once in Claude)"
         else "after PR merge \(if .autoArchive.onPrClose then "ON" else "OFF" end) · inactive \(if .autoArchive.inactiveDays > 0 then "\(.autoArchive.inactiveDays) d" else "never" end)" end)
        + (if .settings then " · Remote Control \(if .settings.remoteControl then "on" else "off" end) · keep awake \(if .settings.keepAwake then "on" else "off" end) · scheduled tasks \(if .settings.scheduledTasks then "on" else "off" end)" else "" end)
        + (if .bypassAllowed == null then "" else " · bypass mode \(if .bypassAllowed then "allowed" else "off" end)" end)) else empty end),
    (if (.archiveWarnings // []) | length > 0 then "", "Warned now (auto-archive after a PR merge is off): \(.archiveWarnings | map(.label) | join(", "))" else empty end),
    (if .activeAmbiguous then "", "Note: the signed-in org appears in several accounts; \"signed in now\" may mark more than one." else empty end),
    (if .totals.closable > 0 then "", "Ready to end (idle \(.idleHours) h or more, done or no pull request, nothing asked): \(.totals.closable). deploys desktop-sessions close  (asks first)" else empty end),
    "",
    "Listing is read-only. Archiving stays with the Claude app (sidebar); close only ends a session'"'"'s process."'
}

# dsess_same <pid> <session id> <start>: the pid is still that desktop session's live process.
dsess_same() { dsess_live | jq -e --argjson p "$1" --arg h "$2" 'any(.[]; .pid == $p and .host == $h)' >/dev/null 2>&1 && lsess_same_start "$1" "$3"; }

# deploys desktop-sessions close [--idle-hours N] [--yes]: ends the process of every candidate (done or no pull request,
# idle at least N hours, not pinned, no open PR, nobody asked) that still runs. Without --yes it only lists. It never
# touches the app's JSON and never archives: the sidebar stays the Claude app's job. A session whose process is already
# gone is only listed ("archive it in the app").
# One journal line per ended session: what came out of it (its pull requests, the last commit in its folder).
dsess_note() {  # dsess_note <snapshot> <session id>
  local row cwd title what
  row="$(jq -c --arg i "$2" '[.candidates[] | select(.id == $i)][0] // empty' <<<"$1")" || return 0
  [ -n "$row" ] || return 0
  title="$(jq -r 'if (.title // "") == "" then .folder else .title end | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80]' <<<"$row")"
  what="$(jq -r '[.prs[]? | .state] as $s | if ($s | length) == 0 then "no pull request" else "pull requests: \($s | map(select(. == "MERGED")) | length) merged, \($s | map(select(. != "MERGED")) | length) closed" end' <<<"$row")"
  cwd="$(jq -r '.cwd // ""' <<<"$row")"
  [ ! -d "$cwd" ] || what="$what; last commit: $(git -c core.hooksPath=/dev/null -C "$cwd" log -1 --format=%s 2>/dev/null | head -c 100)"
  journal_add claude "$title" ended "Session ended, $what" 2>/dev/null || true
}

dsess_close() {
  local yes=0 snap n pid sid out=0 failed=0 line
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --idle-hours) dsess_hours "${2:-}" || return 2; shift ;;
      *) echo "Usage: deploys desktop-sessions close [--idle-hours N] [--yes]" >&2; return 2 ;;
    esac
    shift
  done
  snap="$(dsess_snapshot)" || return 1
  n="$(jq '.candidates | length' <<<"$snap")"
  [ "$n" -gt 0 ] || { echo "Nothing to end: no finished session has been idle for $(jq -r .idleHours <<<"$snap") h or more."; return 0; }
  jq -r '.candidates[] | "  \(.account): \(if .title == "" then .folder else .title end) — \(.folder) — idle \((.idleMin // 0) / 60 | floor) h — \(if .live then "running, pid \(.pids | join(","))" else "process gone (archive it in the Claude app)" end)"' <<<"$snap"
  if [ "$yes" != 1 ]; then echo "Would end $(jq '[.candidates[] | select(.live)] | length' <<<"$snap") of $n. Add --yes. Archiving stays with the Claude app."; return 0; fi
  while IFS= read -r line; do
    pid="${line%% *}"; sid="${line#* }"
    # Checked again right before the signal: the pid must still be that desktop session's own live process.
    if ! dsess_alive "$pid" || ! dsess_live | jq -e --argjson p "$pid" --arg h "$sid" 'any(.[]; .pid == $p and .host == $h)' >/dev/null 2>&1; then
      echo "pid $pid is gone or belongs to another session now; skipped." >&2; failed=1; continue
    fi
    if [ -n "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then echo "Ended pid $pid (fixture: nothing sent)."; out=$((out + 1)); continue; fi
    if lsess_end "$pid" dsess_same "$pid" "$sid" "$(lsess_start "$pid")"; then echo "Ended pid $pid."; out=$((out + 1)); dsess_note "$snap" "$sid"; else echo "Could not end pid $pid: it still runs." >&2; failed=1; fi
  done < <(jq -r '.candidates[] | select(.live) | .id as $i | .pids[] | "\(.) \($i)"' <<<"$snap")
  echo "Ended $out. Archiving stays with the Claude app (sidebar)."
  [ "$failed" = 0 ]
}

# --- The archive queue -----------------------------------------------------------------------------------------------
# Deploy Center never touches the Claude app's files. `archive` only writes a queue (archive-queue.json in the config
# folder); the archiving itself is done inside the Claude app by a session that calls its own tool
# (mcp__ccd_session_mgmt__archive_session), which the app confirms. `archive --prompt` is that session's prompt.
dsess_queue_file() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/archive-queue.json"; }
dsess_queue_read() { local f; f="$(dsess_queue_file)"; if [ -f "$f" ]; then jq -c 'if type == "object" and (.queue | type) == "array" then .queue else [] end' "$f" 2>/dev/null || echo '[]'; else echo '[]'; fi; }
dsess_queue_write() {  # stdin: the queue as a JSON array
  local f tmp; f="$(dsess_queue_file)"; mkdir -p "$(dirname "$f")"; tmp="$f.tmp.$$"
  jq '{queue: .}' > "$tmp" && mv "$tmp" "$f"
}
# The queue with the state of each entry: pending, archived (the session's own file says isArchived), gone (no file), and
# whether its account is the signed-in one (only that account's sessions can be archived from the running Claude app).
dsess_archive_status() {  # dsess_archive_status <snapshot>
  local q base ids='[]' archived='[]' id f
  q="$(dsess_queue_read)"; base="$(dsess_base)"
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    f="$(find "$base" -mindepth 3 -maxdepth 3 -type f -name "$id.json" 2>/dev/null | head -1)"
    if [ -z "$f" ]; then ids="$(jq -c --arg i "$id" '. + [$i]' <<<"$ids")"
    elif jq -e '.isArchived == true' "$f" >/dev/null 2>&1; then archived="$(jq -c --arg i "$id" '. + [$i]' <<<"$archived")"; fi
  done < <(jq -r '.[].id' <<<"$q")
  jq -nc --slurpfile q <(printf '%s' "$q") --slurpfile snap <(printf '%s' "$1") --slurpfile gone <(printf '%s' "$ids") \
    --slurpfile arch <(printf '%s' "$archived") '
    $q[0] as $q | $snap[0] as $snap | $gone[0] as $gone | $arch[0] as $arch
    | [$snap.accounts[] | {key: .id, value: .active}] | from_entries as $act
    | [$snap.accounts[].sessions[] | select(.state == "done") | .id] as $done
    | [$snap.accounts[].sessions[] | select(.busy or .waiting or (.pids | length) > 0) | .id] as $busy
    | [$q[] | . as $e
        | $e + {account_active: ($act[$e.accountId] // false),
                state: (if ($arch | index($e.id)) != null then "archived" elif ($gone | index($e.id)) != null then "gone"
                        elif ($done | index($e.id)) != null or ($e.why == "idle" and ($busy | index($e.id)) == null) then "pending" else "not-finished" end)}]'
}
dsess_archive() {
  local snap ids=() all=0 mode=queue id n added=0 q st now
  while [ $# -gt 0 ]; do
    case "$1" in
      --finished) all=1 ;;
      --status) mode=status ;;
      --prompt) mode=prompt ;;
      local_*) case "${1#local_}" in *[!0-9a-f-]*|"") echo "not a session id: $1" >&2; return 2 ;; esac; ids+=("$1") ;;
      *) echo "Usage: deploys desktop-sessions archive <local_id…>|--finished | --status | --prompt" >&2; return 2 ;;
    esac
    shift
  done
  snap="$(dsess_snapshot)" || return 1
  q="$(dsess_queue_read)"; now="$(dsess_now)"
  case "$mode" in
    status) dsess_archive_status "$snap"; return 0 ;;
    prompt)
      st="$(dsess_archive_status "$snap")"
      n="$(jq '[.[] | select(.state == "pending" and .account_active)] | .[0:20] | length' <<<"$st")"
      [ "$n" -gt 0 ] || { echo "Nothing queued for the signed-in account." >&2; return 1; }
      printf '%s\n' "First show me, in one message, the full list of these Claude Code sessions of this account that can be archived (title and why it is finished), and the ones you will skip (running, waiting for me, pinned or with an open pull request) with the reason. Ask me once: archive all of them? Only after my yes, archive every listed session with mcp__ccd_session_mgmt__archive_session (session_id = the id; reason = \"finished, or waiting for a long time\"), without asking again for each one. Do nothing else. Afterwards archive this session with session_id \"self\"." \
        "Session ids:" "$(jq -r '[.[] | select(.state == "pending" and .account_active)] | .[0:20][] | "- " + .id' <<<"$st")"
      return 0 ;;
  esac
  # queue: the finished ones only (done: every pull request merged or closed; never running, waiting, pinned, stopped or with an open one)
  local want
  if [ "$all" = 1 ]; then want="$(jq -r '[.accounts[].sessions[] | select(.state == "done" and (.pinned | not))] | .[].id' <<<"$snap")"
  else want="$(printf '%s\n' ${ids[@]+"${ids[@]}"})"; fi
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if ! jq -e --arg i "$id" 'any(.accounts[].sessions[]; .id == $i and .state == "done" and (.pinned | not))' <<<"$snap" >/dev/null; then
      echo "Not queued: $id is not a finished, unpinned session." >&2; continue
    fi
    jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$q" >/dev/null && continue
    q="$(jq -c --arg i "$id" --argjson now "$now" --slurpfile snap <(printf '%s' "$snap") '
        . + [($snap[0].accounts[] | . as $a | .sessions[] | select(.id == $i) | {id: $i, title: .title, account: $a.label, accountId: $a.id, queuedAt: $now})]' <<<"$q")"
    added=$((added + 1))
    declare -F journal_add >/dev/null && journal_add cli desktop-sessions live "Queued session $id for archiving" 2>/dev/null || true
  done <<<"$want"
  printf '%s\n' "$q" | dsess_queue_write
  # What is archived or gone leaves the queue: it would be looked up on every status for ever. What was archived goes
  # into the journal first, so the result of a queued session is still there afterwards.
  local st; st="$(dsess_archive_status "$snap")" || st=""
  if declare -F journal_add >/dev/null; then
    while IFS= read -r id; do
      [ -z "$id" ] || journal_add cli desktop-sessions live "Session $id is archived" 2>/dev/null || true
    done <<<"$(jq -r '.[]? | select(.state == "archived") | .id' <<<"$st")"
  fi
  q="$(jq -c 'map(select(.state != "archived" and .state != "gone") | del(.state, .account_active))' <<<"$st")" \
    && [ -n "$q" ] && printf '%s\n' "$q" | dsess_queue_write
  echo "Queued $added. The Claude app archives them when a session runs the prompt of: deploys desktop-sessions archive --prompt"
}

# --- Waking stopped sessions -------------------------------------------------------------------------------------------
# A stopped session (usage limit, API error, a turn cut off; never one the person stopped) gets one "weiter" through
# the session control inbox (`deploys control send`, lib/x-control.sh), which the deploy-center plugin hands to the
# session at its next hook. A stopped session runs no hook: the words do not start it, so nothing is counted as woken.
# Nothing of the Claude app is written. Due: a usage limit once its reset time has passed
# (from the "resets 3pm (Area/City)" note; without one, 5 hours after the stop), an API error or a cut-off turn after
# wakeAfterMin minutes (30, desktop-sessions.json). Each stop point (stopKey) is woken once (wake-state.json). The
# switch is a launchd job (app.deploycenter.wake, every 10 minutes: `desktop-sessions wake run --yes`), off until on.
DSESS_WAKE_LABEL="app.deploycenter.wake"
DSESS_WAKE_STATE="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/wake-state.json"

# dsess_hms <epoch> [zone]: "HH MM SS" of that moment in the zone (else the Mac's). date -r on macOS, -d on Linux.
dsess_hms() {
  if [ -n "${2:-}" ]; then TZ="$2" date -r "$1" "+%H %M %S" 2>/dev/null || TZ="$2" date -d "@$1" "+%H %M %S" 2>/dev/null
  else date -r "$1" "+%H %M %S" 2>/dev/null || date -d "@$1" "+%H %M %S" 2>/dev/null; fi
}

# dsess_reset_at <stop epoch> <note>: the epoch the limit resets, from "resets 3pm", "resets 11:30am (Area/City)" or
# "resets Dec 1 at 11am": the first such time of day after the stop, in the note's zone (else the Mac's). Empty when
# the note names no time.
dsess_reset_at() {
  local at="$1" note="$2" h m ap tz="" mid
  [[ "$note" =~ ([0-9]{1,2})(:([0-9]{2}))?[[:space:]]*([AaPp][Mm]) ]] || return 0
  h=$((10#${BASH_REMATCH[1]})); m=$((10#${BASH_REMATCH[3]:-0})); ap="${BASH_REMATCH[4]}"
  [ "$h" -ge 1 ] && [ "$h" -le 12 ] && [ "$m" -le 59 ] || return 0
  case "$ap" in [Pp]*) [ "$h" = 12 ] || h=$((h + 12)) ;; *) [ "$h" != 12 ] || h=0 ;; esac
  [[ "$note" =~ \(([A-Za-z_]+/[A-Za-z_/+-]+)\) ]] && tz="${BASH_REMATCH[1]}"
  local hh mm ss
  read -r hh mm ss <<<"$(dsess_hms "$at" "$tz")"
  [ -n "$ss" ] || return 0
  mid=$((at - 10#$hh * 3600 - 10#$mm * 60 - 10#$ss))
  if [[ "$note" =~ (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.?[[:space:]]+([0-9]{1,2}) ]]; then
    # The first such day from the stop on: local noon of each day has the same date in UTC.
    local noon; noon="$(jq -rn --argjson t "$((mid + 43200))" --arg md "${BASH_REMATCH[1]} $((10#${BASH_REMATCH[2]}))" '
      first(range(0; 400) | $t + . * 86400 | select((strftime("%b ") + (strftime("%d") | tonumber | tostring)) == $md))' 2>/dev/null)" || noon=""
    if [ -n "$noon" ]; then
      local dm=$((noon - 43200 + h * 3600 + m * 60)); [ "$dm" -gt "$at" ] || dm=$((dm + 365 * 86400))
      # A limit resets within weeks: a date further off is a wrong reading, and the time of day alone counts.
      [ $((dm - at)) -gt 3456000 ] || { echo "$dm"; return 0; }
    fi
  fi
  m=$((mid + h * 3600 + m * 60)); [ "$m" -gt "$at" ] || m=$((m + 86400))
  echo "$m"
}

# dsess_wake_due <snapshot>: [{id, title, folder, account, cli, stopKey, reason, dueAt, due}] of the stopped sessions,
# without those already woken at this stop point.
dsess_wake_due() {
  local snap="$1" now after rows line out="" id at note reason due state
  now="$(dsess_now)"; after="$(dsess_conf | jq -r .wakeAfterMin)"
  state='{}'; [ -s "$DSESS_WAKE_STATE" ] && state="$(jq -c 'if type == "object" then . else {} end' "$DSESS_WAKE_STATE" 2>/dev/null || echo '{}')"
  rows="$(jq -c --argjson st "$state" '.accounts[] | .label as $a | .sessions[]
      | select(.state == "stopped" and (.userStopped | not) and (.stopCli // "") != "" and (.stopKey // "") != "" and $st[.id] != .stopKey)
      | {id, title, folder, account: $a, cli: .stopCli, stopKey, reason: .stopReason, note: (.stopNote // ""), at: (.stopAt // 0)}' <<<"$snap")"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    at="$(jq -r .at <<<"$line")"; note="$(jq -r .note <<<"$line")"; reason="$(jq -r .reason <<<"$line")"
    if [ "$reason" = limit ]; then due="$(dsess_reset_at "$at" "$note")"; [ -n "$due" ] && due=$((due + 120)) || due=$((at + 5 * 3600))
    else due=$((at + after * 60)); fi
    out="$out$(jq -c --argjson d "$due" --argjson now "$now" 'del(.note, .at) + {dueAt: $d, due: ($now >= $d)}' <<<"$line")"$'\n'
  done <<<"$rows"
  printf '%s' "$out" | jq -sc 'sort_by(.dueAt)'
}

# The words handed to a woken session: plain text, read by Claude at its next step.
DSESS_WAKE_TEXT="weiter: continue the task where you stopped (Deploy Center: the usage limit has reset or the error is some time ago). If the task is finished, say so in one line and stop."

# dsess_wake_damaged <snapshot> <yes>: who was woken before is unknown, so this run wakes nobody. With --yes the file
# is set aside and every session stopped now counts as woken (else the next run would wake them again).
dsess_wake_damaged() {
  echo "$DSESS_WAKE_STATE cannot be read: nobody is woken in this run." >&2
  if [ "$2" = 1 ]; then
    jq -c '[.accounts[].sessions[] | select(.state == "stopped" and (.stopKey // "") != "") | {(.id): .stopKey}] | add // {}' <<<"$1" > "$DSESS_WAKE_STATE.tmp.$$" \
      && mv "$DSESS_WAKE_STATE" "$DSESS_WAKE_STATE.damaged.$(dsess_now)" && mv "$DSESS_WAKE_STATE.tmp.$$" "$DSESS_WAKE_STATE" || return 1
    echo "Kept as $DSESS_WAKE_STATE.damaged.*; the sessions stopped now count as already woken, later stops are woken again." >&2
    [ "${json:-0}" != 1 ] || echo '{"woken":0,"queued":0,"due":[],"later":[]}'
  else
    [ "${json:-0}" != 1 ] || echo '[]'
  fi
}

dsess_wake_run() {
  local yes=0 snap list n line id key cli sent=0
  while [ $# -gt 0 ]; do case "$1" in --yes) yes=1 ;; *) echo "Usage: deploys desktop-sessions wake run [--yes] [--json]" >&2; return 2 ;; esac; shift; done
  snap="$(dsess_snapshot)" || return 1
  if [ -s "$DSESS_WAKE_STATE" ] && ! jq -e 'type == "object"' "$DSESS_WAKE_STATE" >/dev/null 2>&1; then
    dsess_wake_damaged "$snap" "$yes"; return
  fi
  list="$(dsess_wake_due "$snap")"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then echo "$list"; return 0; fi
    n="$(jq length <<<"$list")"
    [ "$n" -gt 0 ] || { echo "No stopped session to wake."; return 0; }
    jq -r '.[] | "  \(if .due then "due now" else "at \(.dueAt | strflocaltime("%H:%M"))" end)  \(if .title == "" then .folder else .title end) — \(.account) — \(.reason)"' <<<"$list"
    echo "Would leave \"weiter\" for $(jq '[.[] | select(.due)] | length' <<<"$list") now. Add --yes (the job does). It is read at the session's next step only: a stopped session does not start by itself. A session you stopped yourself gets none."
    return 0
  fi
  if ! declare -F control_send >/dev/null; then
    declare -F die >/dev/null || die() { echo "$*" >&2; exit 1; }
    declare -F die_usage >/dev/null || die_usage() { echo "$*" >&2; exit 2; }
    # shellcheck source=lib/x-control.sh
    . "$(dirname "${BASH_SOURCE[0]}")/x-control.sh"
  fi
  while IFS=$'\t' read -r id key cli; do
    [ -n "$id" ] || continue
    case "$cli" in *[!0-9A-Za-z-]*) continue ;; esac
    ( control_send "$cli" note "$DSESS_WAKE_TEXT" auto ) || { echo "Could not hand the message to $id." >&2; continue; }
    sent=$((sent + 1))
    mkdir -p "$(dirname "$DSESS_WAKE_STATE")"
    { [ -s "$DSESS_WAKE_STATE" ] && cat "$DSESS_WAKE_STATE" || echo '{}'; } \
      | jq -c --arg i "$id" --arg k "$key" '.[$i] = $k' > "$DSESS_WAKE_STATE.tmp.$$"
    mv "$DSESS_WAKE_STATE.tmp.$$" "$DSESS_WAKE_STATE"
    declare -F journal_add >/dev/null && journal_add cli desktop-sessions other "Left \"weiter\" for stopped session $id (not started: it reads it at its next step)" 2>/dev/null || true
  done < <(jq -r '.[] | select(.due) | [.id, .stopKey, .cli] | @tsv' <<<"$list")
  if [ "${json:-0}" = 1 ]; then jq -c --argjson n "$sent" '{woken: 0, queued: $n, due: map(select(.due)), later: map(select(.due | not))}' <<<"$list"
  else echo "Left \"weiter\" for $sent. No session was started: it is read at a session's next step, so send a stopped one a message yourself."; fi
}

dsess_wake() {
  local sub="${1:-status}"; [ $# -eq 0 ] || shift
  case "$sub" in
    run) dsess_wake_run "$@" ;;
    on)
      declare -F job_on >/dev/null || { echo "Run it through deploys: deploys desktop-sessions wake on" >&2; return 2; }
      require_write "desktop-sessions wake"
      job_on "$DSESS_WAKE_LABEL" 600 DeployCenter-wake desktop-sessions wake run --yes
      echo "\"weiter\" is left for stopped sessions every 10 minutes once their limit reset or the wait is over; it does not start them, they read it at their next step (wakeAfterMin: $(dsess_conf | jq -r .wakeAfterMin) min)." ;;
    off)
      declare -F job_off >/dev/null || { echo "Run it through deploys: deploys desktop-sessions wake off" >&2; return 2; }
      job_off "$DSESS_WAKE_LABEL"; echo "No more \"weiter\" is left for stopped sessions." ;;
    status)
      local on=false p="${DEPLOYS_LAUNCH_DIR:-$HOME/Library/LaunchAgents}/$DSESS_WAKE_LABEL.plist"
      [ -f "$p" ] && { ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$DSESS_WAKE_LABEL" >/dev/null 2>&1; } && on=true
      if [ "${json:-0}" = 1 ]; then dsess_conf | jq -c --argjson on "$on" '{enabled: $on, wakeAfterMin}'
      else echo "Wake stopped sessions: $([ "$on" = true ] && echo on || echo off)"; fi ;;
    *) echo "Usage: deploys desktop-sessions wake on|off|status | run [--yes]" >&2; return 2 ;;
  esac
}

# What Claude sessions finished today (local midnight on), archived ones included: one row each with the time, title,
# folder, the app's own one-line summary of the last turn and the pull requests. Finished = the app's summary says
# completed or review_ready, or the session is archived, or one of its pull requests is merged. Newest first.
# Only sessions of the desktop app on this Mac: cloud sessions keep no file here (their merged PRs show in `merges`).
IFS= read -r -d '' DSESS_TODAY_PICK <<'JQ' || true
select(type == "object")
  | (input_filename | split("/")) as $p
  | (if (.lastActivityAt | type) == "number" then (.lastActivityAt / 1000 | floor) else 0 end) as $t
  | select($t >= $mid)
  | [(.prs // [] | if type == "array" then .[] else empty end) | select(type == "object")
     | {state: (.state // "" | tostring | ascii_upcase), number: .prNumber, repo: (.repo // null), url: (.url // null)}] as $prs
  | (.postTurnSummary.status_category // null) as $cat
  | select(.isArchived == true or $cat == "completed" or $cat == "review_ready" or any($prs[]; .state == "MERGED"))
  | {id: ($p[-1] | rtrimstr(".json")), account: $p[-3], time: $t,
     title: (.title // "" | tostring),
     folder: ((.cwd // "" | tostring | split("/") | last // "") as $f
              | if ($f | startswith("scratch-")) or $f == "" then ([$prs[] | .repo // empty | split("/") | last] | first // "") else $f end),
     summary: ((.postTurnSummary.status_detail // "") | if type == "string" then . else "" end),
     status: $cat, archived: (.isArchived == true), prs: $prs,
     openUrl: "claude://claude.ai/epitaxy/\($p[-1] | rtrimstr(".json"))"}
JQ

dsess_today() {
  local base mid rows; base="$(dsess_base)"
  mid="${DEPLOYS_DESKTOP_SESSIONS_MIDNIGHT:-$(date -j -v0H -v0M -v0S +%s 2>/dev/null || date -d 'today 00:00' +%s)}"
  if [ -d "$base" ]; then
    rows="$(find "$base" -mindepth 3 -maxdepth 3 -type f -name 'local_*.json' -print0 2>/dev/null \
      | M="$mid" F="$DSESS_TODAY_PICK" xargs -0 sh -c 'jq -c --argjson mid "$M" "$F" "$@" 2>/dev/null || for f in "$@"; do jq -c --argjson mid "$M" "$F" "$f" 2>/dev/null; done' _ \
      | jq -sc 'unique_by(.id) | sort_by(-.time)')" || rows='[]'
  else rows='[]'; fi
  [ -n "$rows" ] || rows='[]'
  if [ "$json" = 1 ]; then jq -c --argjson mid "$mid" '{since: $mid, count: length, sessions: .}' <<<"$rows"; return 0; fi
  jq -r 'if length == 0 then "No Claude session finished today yet." else
    "\(length) Claude \(if length == 1 then "session" else "sessions" end) finished today:",
    (.[] | "  \(.time | strflocaltime("%H:%M"))  \(if .title == "" then "(untitled)" else .title end) — \(.folder)"
      + (if (.prs | length) > 0 then " — " + ([.prs[] | "#\(.number) \(.state | ascii_downcase)"] | join(", ")) else "" end)
      + (if .summary != "" then "\n         \(.summary)" else "" end)) end' <<<"$rows"
}

desktopsessions_main() {
  local sub="list" rest=(); json="${json:-0}"
  DSESS_IDLE_OVERRIDE="${DSESS_IDLE_OVERRIDE:-}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --idle-hours) dsess_hours "${2:-}" || return 2; shift ;;
      *) rest+=("$1") ;;
    esac
    shift
  done
  if [ "${#rest[@]}" -gt 0 ]; then sub="${rest[0]}"; fi
  case "$sub" in
    list|status)
      local snap; snap="$(dsess_snapshot)" || return 1
      if [ "$json" = 1 ]; then echo "$snap"; else dsess_print <<<"$snap"; fi ;;
    today) dsess_today ;;
    config) dsess_conf ;;
    nudge) dsess_nudge ${rest[@]+"${rest[@]:1}"} ;;
    warn) dsess_warn "${rest[1]:-status}" ;;
    wake) dsess_wake ${rest[@]+"${rest[@]:1}"} ;;
    close) dsess_close ${rest[@]+"${rest[@]:1}"} ;;
    archive) dsess_archive ${rest[@]+"${rest[@]:1}"} ;;
    cloud) if [ "$json" = 1 ]; then dsess_cloud ${rest[@]+"${rest[@]:1}"} --json; else dsess_cloud ${rest[@]+"${rest[@]:1}"}; fi ;;
    *) echo "Usage: deploys desktop-sessions [--json] [--idle-hours N] | today [--json] | close [--idle-hours N] [--yes] | archive <id…>|--finished|--status|--prompt | cloud [refresh|hide <id>|unhide <id>] | config | nudge on|off|status|every <min>|window HH:MM HH:MM|due | warn on|off|status | wake on|off|status|run [--yes]" >&2; return 2 ;;
  esac
}

# The cloud sessions part (deploys desktop-sessions cloud) lives in lib/dsesscloud.sh (line ceiling).
# shellcheck source=lib/dsesscloud.sh
. "${BASH_SOURCE[0]%/*}/dsesscloud.sh"

# Run on its own: `bash lib/desktopsessions.sh --json`.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then desktopsessions_main "$@"; exit $?; fi
