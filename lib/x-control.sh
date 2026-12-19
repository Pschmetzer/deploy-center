# shellcheck shell=bash
# lib/x-control.sh — `deploys control`: watch the Claude Code sessions on this Mac and hand them a word from you.
#
# The Claude Code plugin deploy-center (integrations/claude-code, option session_control) writes one heartbeat file per
# session to <config>/control/sessions/<id>.json (scripts/session-beacon.sh). This command reads them:
#
#   deploys control list [--json] [--stuck-min N] [--stuck] [--waiting] [--failed] [--folder name]
#                                                   every session: folder, state, last activity, the Bash call that runs
#                                                   and for how long; `stuck` with a reason when it hangs; `waitingS`:
#                                                   how long a session that ended its turn waits for you; `asking`:
#                                                   it waits for your answer to a permission question (never answered here);
#                                                   `cpu` and `mb`: the session and what runs under it (as local-sessions);
#                                                   --stuck: only stuck ones, exit 1 when there is one; --waiting: only
#                                                   those that wait for you (turn ended or a permission question), exit 1
#                                                   when one does; --folder: one folder
#   deploys control count [--stuck-min N]          only the numbers (live, working, waiting, asking, stuck, pending) as
#                                                   one short line or JSON: for a status bar, tmux or a widget
#   deploys control show <session>                  everything about one session: folder, state and since when, steps,
#                                                   the Bash calls with pid and age, its limit, unread messages, the last
#                                                   handover; read only
#   deploys control send <session> <text…> [--stop] [--stdin] [--] a message to one session, handed over at its next step; --stop asks
#                                                   it to stop and report instead of going on
#   deploys control abort <session> [--yes] [--min-age S] [--pid N ...] [--note text]
#                                                   end the Bash calls of that session that run longer than S seconds
#                                                   (default 60: a hung test, a watcher, a prompt nobody answers) and tell
#                                                   the session why; without --yes it only shows what would end
#   deploys control clean [--days N]                remove heartbeats of sessions that ended over N days ago (default 1);
#                                                   each leaves one line in <config>/control/history.jsonl (last 500)
#   deploys control history [--last N] [--days N] [--folder name] [--summary] [--csv]
#                                                   the sessions that ended and were cleaned: folder, start, how long,
#                                                   tool calls and prompts (the last N, default 20); --summary: per
#                                                   folder sessions, time, tool calls and failures, and a total; --days: only what
#                                                   ended in the last N days; --csv: a table; read only
#   deploys control watch [--every S] [--count N] [--stuck-min N] [--stuck] [--waiting] [--folder name] [--notify] [--nudge]
#                                                   the list again every S seconds (default 5) until Ctrl-C, or N times,
#                                                   with the filters of list; --notify runs `alert` each round
#   deploys control alert [--stuck-min N] [--asking-min N] [--waiting-min N] [--budget-min N]
#                                                   one desktop notification per stuck session, with its folder (the
#                                                   usual way: macOS, DEPLOYS_NOTIFY_CMD); the same hang only once; none during
#                                                   DEPLOYS_CONTROL_QUIET hours ("22-7"), told after them; also once per
#                                                   permission question open over N min (default 10), never answered;
#                                                   --waiting-min (or DEPLOYS_CONTROL_WAITING_MIN): once per finished turn;
#                                                   --budget-min: once per working session started over N min ago (only told)
#   deploys control nudge [--yes] [--idle-min N] [--loop N] [--dead-min N]
#                                                   act on sessions that hang on their own: a session whose turn ended
#                                                   N min ago (default 10, DEPLOYS_CONTROL_NUDGE_IDLE_MIN) without a
#                                                   question to you gets "go on"; one that makes the same call N times in
#                                                   a row (default 4, or two calls taking turns) gets "stop repeating";
#                                                   a Bash call over its limit is ended and the session told why; one
#                                                   still without a step N min after its nudge (default 30) goes to the
#                                                   journal (claude/<folder>, "stalled") and as a notification. Never a
#                                                   session that waits for a permission answer or whose last message asks
#                                                   you something. Each cause once. Without --yes it only shows;
#                                                   watch --nudge does it each round. --on-stop on: the plugin hook lets a
#                                                   turn that ends right after announcing its next step (and asks
#                                                   nothing) go on once, the moment it ends
#   deploys control loops [--n 3] [--min 10] [--json]
#                                                   sessions that turn in circles: the same error text or the same tool
#                                                   call N times (DEPLOYS_CONTROL_LOOP_N, 3) within the last M minutes
#                                                   (DEPLOYS_CONTROL_LOOP_MIN, 10), read from the transcripts of every
#                                                   session (with or without the plugin); `list` marks them with ↻ and
#                                                   `alert` tells each once. Only shown and told; nothing is stopped
#   deploys control log <session> [--last N]       what Deploy Center handed that session, when and at which step
#                                                   (the last N, default 20); read only
#   deploys control unsend <session>                withdraw the messages that session has not read yet
#   deploys control limit [<word> <min>|<word> --unset]
#                                                   how long a Bash call whose command contains <word> may run before it
#                                                   counts as stuck (built in: xcodebuild 45, docker build 30, ...);
#                                                   without arguments the rules in force
#
# <session> is a session id, the start of one (at least 4 characters), or a folder name when only one session works in
# it. Nothing here approves anything for a session, changes its permissions or runs text from a message: a message is
# plain text the session reads; ending a call is a signal to its processes, only with --yes.
# Sourced by deploys; uses die, die_usage, json, CONFIG_DIR.
# x-command: control | watch the Claude Code sessions on this Mac, send them a message, end a hung test, nudge one that hangs | deploys control list|count|show|watch|alert|loops|send|abort|nudge|clean|history|limit [--json]

CONTROL_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/control"

# The built-in stuck thresholds by command word (minutes): builds that take long on purpose. <config>/control/stuck.json
# ({"<word>": <min>}) adds rules and overrides these; `deploys control limit` writes it.
CONTROL_STUCK_BUILTIN='{"xcodebuild":45,"docker build":30,"docker compose build":30,"swift build":30,"cargo build":30,"gradle":30,"pod install":20,"brew install":20}'

# control_limits: the rules in force as one JSON object {word: minutes}.
control_limits() {
  local f="$CONTROL_DIR/stuck.json" own='{}'
  if [ -s "$f" ] && jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    own="$(jq -c 'with_entries(select((.value | type) == "number" and .value >= 0))' "$f")"
  fi
  jq -nc --argjson b "$CONTROL_STUCK_BUILTIN" --argjson o "$own" '$b + $o'
}

# control_ps: "pid<TAB>ppid<TAB>elapsed seconds<TAB>args" for every process of this user.
control_ps() {
  # Arguments can hold newlines (Claude Code's Bash shells do): a line that does not start a new process continues the last.
  ps -U "$(id -u)" -o pid=,ppid=,etime=,args= 2>/dev/null | awk '
    function secs(e,   d, n, t, s, i) { d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
      n = split(e, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
    function flush() { if (pid != "") printf "%s\t%s\t%d\t%s\n", pid, ppid, age, a; pid = "" }
    /^ *[0-9]+ +[0-9]+ +([0-9]+-)?[0-9]+(:[0-9]+)+ / { flush(); line = $0; sub(/^ +/, "", line); split(line, f, " ")
      pid = f[1]; ppid = f[2]; age = secs(f[3]); a = line; sub(/^[0-9]+ +[0-9]+ +[^ ]+ +/, "", a); next }
    { gsub(/\t/, " "); a = a " " $0 }
    END { flush() }'
}

# control_calls <claude pid> [<ps rows>]: JSON [{pid, ageS, command, procs}] — the shells Claude Code started for Bash
# calls (direct children running `sh|bash|zsh -c …`), with the number of processes under each. MCP servers and other
# helpers of the session are not calls and are never listed.
control_calls() {
  local rows="${2:-$(control_ps)}"
  printf '%s\n' "$rows" | awk -F'\t' -v root="$1" '
    { P[$1] = $2; AGE[$1] = $3; A[$1] = $4; kids[$2] = kids[$2] " " $1; order[++n] = $1 }
    function count(p,   k, m, i, c) { c = 1; m = split(kids[p], k, " "); for (i = 1; i <= m; i++) c += count(k[i]); return c }
    function esc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, " ", s); return s }
    END { printf "["; sep = ""
      for (j = 1; j <= n; j++) { p = order[j]; if (P[p] != root) continue
        a = A[p]; if (a !~ /(^|\/)(ba|z|da)?sh +(-[a-zA-Z]+ +)*-c( |$)|shell-snapshots/) continue
        if (a !~ /shell-snapshots/ && a ~ /mcp|modelcontextprotocol/) continue
        cmd = a; if (match(cmd, /eval .*/)) cmd = substr(cmd, RSTART + 5); cmd = substr(cmd, 1, 200)
        printf "%s{\"pid\":%d,\"ageS\":%d,\"procs\":%d,\"command\":\"%s\"}", sep, p, AGE[p], count(p), esc(cmd); sep = "," }
      print "]" }'
}

# control_rows [<stuck minutes>]: JSON of all heartbeats, newest first, with alive, ageS, bashS, calls, stuck, reason.
control_rows() {
  local min="${1:-${DEPLOYS_CONTROL_STUCK_MIN:-20}}" now rows f pid out="" limits running
  now="$(date +%s)"
  limits="$(control_limits)"
  [ -d "$CONTROL_DIR/sessions" ] || { echo '[]'; return 0; }
  rows="$(control_ps)"
  running=" $(printf '%s\n' "$rows" | awk -F'\t' '{ printf "%s ", $1 }')"   # the live pids, read once
  # One jq reads every record (one at a time only when a record is damaged, which is then left out); the live pids,
  # their Bash calls and the first unread message of each inbox are gathered first, without a jq per file.
  local files recs live='[]' callmap='{}' inbox='{}' b at tsv=""
  files="$(ls -1 "$CONTROL_DIR"/sessions/*.json 2>/dev/null)"
  [ -n "$files" ] || { echo '[]'; return 0; }
  # shellcheck disable=SC2086  # the record files: session ids, no spaces
  recs="$(jq -c '. + {_f: input_filename}' $files 2>/dev/null)" || recs="$(for f in $files; do jq -c '. + {_f: input_filename}' "$f" 2>/dev/null; done)"
  recs="$(printf '%s\n' "$recs" | jq -sc 'map(select(type == "object"))')"
  # pid<TAB>calls JSON of each live session, made into one map by one jq
  for pid in $(jq -r '.[] | .pid // 0 | select(. > 1)' <<<"$recs"); do
    case "$running" in *" $pid "*) tsv="$tsv$pid"$'\t'"$(control_calls "$pid" "$rows")"$'\n' ;; esac
  done
  if [ -n "$tsv" ]; then
    callmap="$(printf '%s' "$tsv" | jq -Rnc '[inputs | split("\t") | {key: .[0], value: (.[1] | fromjson? // [])}] | from_entries')"
    live="$(jq -c 'keys' <<<"$callmap")"
  fi
  # the first unread message of each inbox: its "at", read with sed
  tsv=""
  for b in "$CONTROL_DIR"/inbox/*.jsonl; do
    at="$(head -n 1 "$b" 2>/dev/null)"; [ -n "$at" ] || continue
    at="$(printf '%s' "$at" | sed -n 's/.*"at": *\([0-9][0-9]*\).*/\1/p')"
    tsv="$tsv$(basename "$b" .jsonl)"$'\t'"${at:-0}"$'\n'
  done
  [ -z "$tsv" ] || inbox="$(printf '%s' "$tsv" | jq -Rnc '[inputs | split("\t") | {key: .[0], value: .[1]}] | from_entries')"
  out="$(jq -c --argjson now "$now" --argjson alive "$live" --argjson calls "$callmap" --argjson min "$min" --argjson lim "$limits" \
    --argjson inbox "$inbox" '.[] | try (
      (.pid // 0 | tostring) as $pk | ($alive | index($pk) != null) as $alive
      | ($inbox[._f | split("/") | last | sub("\\.json$"; "")] // "") as $inbox
      | . + {alive: $alive, calls: ($calls[$pk] // []), idleS: ($now - (.lastAt // $now)),
           folder: (.cwd // "" | split("/") | map(select(. != "")) | last // ""),
           bashS: (if .bash then $now - .bash.since else null end), pending: ($inbox != ""),
           pendingS: (if $inbox == "" then null else ($inbox | tonumber? // 0) as $a | (if $a > 0 then $now - $a else null end) end)}
      # a Bash call whose command names a long build may run longer: the largest matching rule, else the default
      | .stuckAfterMin = ((.bash.command // "") as $c
          | ([$lim | to_entries[] | select(.key as $k | $c | contains($k)) | .value] | max) // $min)
      | .state = (if .state == "ended" then "ended" elif ($alive | not) then "gone" else .state end)
      # how long it waits for you: since its turn ended (the Stop hook), while nothing else happened
      | .waitingS = (if .state == "waiting" then $now - (.waitingSince // .lastAt // $now) else null end)
      | .askingS = (if .asking and (.state == "working" or .state == "waiting") then $now - .asking.since else null end)
      | .reason = (
          if .state != "working" then null
          # a permission question waits for the user, it is no hang; but no hook tells when it was approved, so past
          # the limit an approved call that hangs counts again
          elif .asking.kind == "permission" and .askingS < .stuckAfterMin * 60 then null
          elif .asking.kind == "permission" then
            "no answer to a permission question for \(.askingS / 60 | floor) min, or the approved call hangs (its limit is \(.stuckAfterMin))"
          elif .bashS != null and .bashS >= .stuckAfterMin * 60 then
            "a Bash call runs for \(.bashS / 60 | floor) min, its limit is \(.stuckAfterMin) (a hung test, a watcher, or an approval nobody gave)"
          elif .bashS == null and .idleS >= $min * 60 then "no step for \(.idleS / 60 | floor) min"
          else null end)
      | .stuck = (.reason != null) | del(._f)) catch empty' <<<"$recs" 2>/dev/null)"
  out="$(printf '%s' "$out" | jq -sc 'sort_by(-(.lastAt // 0))')"
  # CPU (percent) and memory (MB) of each live session: its Claude Code process and everything under it, measured
  # the way `deploys local-sessions` does (lsess_procs); null when that file is not there.
  local pids procs='{}'
  pids="$(jq -r '[.[] | select(.alive) | .pid] | join(" ")' <<<"$out")"
  if [ -n "$pids" ] && declare -F lsess_procs >/dev/null; then procs="$(lsess_procs "$pids" "$now" 2>/dev/null)"; fi
  [ -n "$procs" ] || procs='{}'
  jq -c --argjson p "$procs" 'map((.alive and .state != "ended") as $on | . + {cpu: (if $on then $p[(.pid | tostring)].cpu else null end),
    mb: (if $on then $p[(.pid | tostring)].mb else null end)})' <<<"$out" 2>/dev/null || printf '%s\n' "$out"
}

# control_counts <rows>: {live, working, waiting, asking, stuck, pending} over the live sessions of control_rows. The
# same rules as the summary line of `list`: a permission question counts as asking, not as waiting.
control_counts() {
  jq -c 'map(select(.state != "ended" and .state != "gone")) as $l
    | ($l | map(select(.askingS != null and .asking.kind == "permission"))) as $ask
    | {live: ($l | length), working: ($l | map(select(.state == "working")) | length),
       waiting: ($l | map(select(.waitingS != null and (.askingS == null or .asking.kind != "permission"))) | length),
       asking: ($ask | length), stuck: ($l | map(select(.stuck)) | length), pending: ($l | map(select(.pending)) | length)}' <<<"$1"
}

# control_resolve <word> [rows]: the session id it names (an id, its start, or a folder name with one live session), or
# dies. Rows: control_rows already read by the caller, so a command reads them once.
control_resolve() {
  local w="$1" ids
  [ -n "$w" ] || die_usage "Name a session: its id, the start of it, or its folder. List: deploys control list"
  case "$w" in *[!A-Za-z0-9._/-]*) die_usage "\"$w\" is no session id or folder name." ;; esac
  ids="$( { if [ -n "${2:-}" ]; then printf '%s\n' "$2"; else control_rows; fi; } | jq -r --arg w "$w" '
    [ .[] | select(.session == $w) ] as $exact
    | if ($exact | length) > 0 then $exact
      else [ .[] | select(($w | length) >= 4 and (.session | startswith($w))) ] as $pre
      | if ($pre | length) > 0 then $pre
        else [ .[] | select(.alive and ((.cwd | split("/") | last) == ($w | split("/") | last) or .cwd == $w)) ] end end
    | .[].session')"
  case "$(printf '%s\n' "$ids" | grep -c .)" in
    0) die "No session \"$w\". List: deploys control list" ;;
    1) printf '%s\n' "$ids" ;;
    *) die "\"$w\" names $(printf '%s\n' "$ids" | grep -c .) sessions; give more of the id. List: deploys control list" ;;
  esac
}

# control_send <id> <kind note|stop> <text>: append one message to the session's inbox (only this user can read it).
control_send() {
  local id="$1" kind="$2" text="$3" box
  [ -n "$text" ] || die_usage "The message is empty."
  # Characters, not bytes: ${#text} counts bytes in the C locale the app starts bash in (an umlaut is two).
  [ "$(jq -rn --arg t "$text" '$t | length')" -le 2000 ] || die_usage "The message is longer than 2000 characters."
  ( umask 077; mkdir -p "$CONTROL_DIR/inbox" ) || die "Cannot write $CONTROL_DIR/inbox"
  box="$CONTROL_DIR/inbox/$id.jsonl"
  # The same lock as unsend: a message written while the box is claimed would go with it.
  local locked="" wrote=1
  ! declare -F file_lock >/dev/null || { file_lock "$box" && locked=1; }
  ( umask 077; jq -cn --arg k "$kind" --arg t "$text" --argjson at "$(date +%s)" '{at: $at, from: "deploy-center", kind: $k, text: $t}' >> "$box" ) || wrote=0
  [ -z "$locked" ] || file_unlock "$box"
  [ "$wrote" = 1 ] || die "Cannot write $box"
  chmod 600 "$box" 2>/dev/null || true
}

# control_alert [<stuck minutes>] [<asking minutes>] [<waiting minutes>] [<budget minutes>]: notify each stuck live session once per hang
# (the session and the start of the hung call, or of its silence, is the key in <config>/control/alerted.json), each
# permission question open longer than <asking minutes> (default 10) once per question: only told, never answered;
# and, only when <waiting minutes> (or DEPLOYS_CONTROL_WAITING_MIN) is set, each session whose turn ended that long ago
# once per turn; with <budget minutes>, each session older than that once. Prints what it told.
control_alert() {
  local rows seen ev msgs line key failed="" am="${2:-10}" wm="${3:-${DEPLOYS_CONTROL_WAITING_MIN:-}}" f="$CONTROL_DIR/alerted.json"
  case "$am" in ''|*[!0-9]*) am=10 ;; esac
  case "$wm" in ''|*[!0-9]*) wm=-1 ;; esac   # off unless set: a finished session is told only when asked for
  local bm="${4:-}"; case "$bm" in ''|*[!0-9]*) bm=-1 ;; esac
  # quiet hours: nothing is told and nothing marked as told, so a hang that lasts is told once they are over
  control_quiet && return 0
  rows="$(control_rows "${1:-}")"
  local loops; loops="$(control_loops)"
  seen='{}'; [ -s "$f" ] && jq -e 'type == "object"' "$f" >/dev/null 2>&1 && seen="$(cat "$f")"
  # what to tell now: [{key, value, title, msg}]; one that is over drops out of the file, so a new one is told again
  ev="$(jq -c --argjson am "$am" --argjson wm "$wm" --argjson bm "$bm" --argjson now "$(date +%s)" --argjson loops "$loops" --argjson lm "$(control_loop_min)" '[($loops[]
       | {key: "loop:\(.session)", value: "\(.kind):\(.what | gsub("[0-9]+"; "#"))", title: "Claude Code session turns in circles in",
          msg: "\(if .folder == "" then "?" else .folder end): \(if .kind == "error" then "the same error" else "the same call" end) \(.count)x in \($lm) min: \(.what)"}),
    (.[] | (.cwd | split("/") | map(select(. != "")) | last // "?") as $dir
    | (select(.stuck and .state == "working")
       | {key: .session, value: "\(.session):\(.bash.since // ("idle" + ((.lastAt // 0) | tostring)))",
          title: "Claude Code session stuck in", msg: "\($dir): \(.reason)"}),
      (select((.stuck | not) and .askingS != null and .asking.kind == "permission" and .askingS >= $am * 60)
       | {key: "ask:\(.session)", value: "\(.session):ask\(.asking.since)", title: "Claude Code session waits in",
          msg: "\($dir): a permission question is open for \(.askingS / 60 | floor) min (answer it in the session)"}),
      (select($wm >= 0 and .waitingS != null and (.askingS == null or .asking.kind != "permission") and .waitingS >= $wm * 60)
       | {key: "wait:\(.session)", value: "\(.session):wait\(.waitingSince // .lastAt // 0)", title: "Claude Code session done in",
          msg: "\($dir): done, waits for you for \(.waitingS / 60 | floor) min"}),
      (select($bm >= 0 and .startedAt != null and .state == "working" and ($now - .startedAt) >= $bm * 60)
       | {key: "budget:\(.session)", value: "\(.session):\(.startedAt)", title: "Claude Code session over its time budget in",
          msg: "\($dir): runs for \(($now - .startedAt) / 60 | floor) min, the budget is \($bm)"}))]' <<<"$rows")"
  msgs="$(jq -r --argjson seen "$seen" '.[] | select($seen[.key] != .value) | "\(.key)\t\(.title)\t\(.msg)"' <<<"$ev")"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key="${line%%$'\t'*}" line="${line#*$'\t'}"
    if af_notify "${line%%$'\t'*} ${line#*$'\t'}" >/dev/null; then printf '%s\n' "${line#*$'\t'}"
    else failed="$failed$key"$'\n'; fi
  done <<<"$msgs"
  # marked as told only now: one whose notification failed (or a run that broke off) is told again next time
  ( umask 077; mkdir -p "$CONTROL_DIR" && jq -c --arg failed "$failed" '($failed | split("\n")) as $no
      | map(select(.key as $k | $no | index($k) | not)) | map({key, value}) | from_entries' <<<"$ev" > "$f.$$" && mv -f "$f.$$" "$f" ) 2>/dev/null || true
}

# control_remember <row>: one line for `history` before a record goes: the folder, when it ran, how long, how much.
# The file keeps the last 500 lines and only this user can read it.
control_remember() {
  local f="$CONTROL_DIR/history.jsonl"
  [ -n "$1" ] || return 0
  ( umask 077
    jq -c '{session, cwd: (.cwd // ""), startedAt: (.startedAt // null), endedAt: (.lastAt // null),
      runS: (if .startedAt and .lastAt then .lastAt - .startedAt else null end), tools: (.tools // 0), prompts: (.prompts // null),
      failures: (.failures // null),
      how: .state, entrypoint: (.entrypoint // "")}' <<<"$1" >> "$f" || exit 0
    if [ "$(wc -l < "$f" | tr -d ' ')" -gt 500 ]; then tail -n 500 "$f" > "$f.$$" && mv -f "$f.$$" "$f"; fi
  ) 2>/dev/null || true
}

# control_quiet: true during DEPLOYS_CONTROL_QUIET ("22-7": from 22:00 to 6:59, across midnight; "13-14": one hour).
# Anything else, or no value, is never quiet.
control_quiet() {
  local q="${DEPLOYS_CONTROL_QUIET:-}" a b h
  case "$q" in [0-9]-[0-9]|[0-9]-[0-9][0-9]|[0-9][0-9]-[0-9]|[0-9][0-9]-[0-9][0-9]) ;; *) return 1 ;; esac
  a=$((10#${q%-*})); b=$((10#${q#*-})); h=$((10#$(date +%H)))
  [ "$a" -le 23 ] && [ "$b" -le 23 ] && [ "$a" != "$b" ] || return 1
  if [ "$a" -lt "$b" ]; then [ "$h" -ge "$a" ] && [ "$h" -lt "$b" ]; else [ "$h" -ge "$a" ] || [ "$h" -lt "$b" ]; fi
}

# control_doctor: `deploys doctor --text` lines for session control, only once a session has reported (else silence:
# not everyone uses Claude Code). "ok" with the newest heartbeat; "NOTE" when none came for 7 days (the plugin option
# session_control may be off); "FIX" when others can read or write heartbeats or messages (they hold folders and text).
control_doctor() {
  local d="$CONTROL_DIR" newest n open
  [ -d "$d/sessions" ] || return 0
  open="$(find "$d" \( -perm -004 -o -perm -040 -o -perm -002 -o -perm -020 \) \( -path "$d/sessions*" -o -path "$d/inbox*" -o -name 'delivered-*' -o -name 'history.jsonl' \) 2>/dev/null | grep -c . || true)"
  if [ "${open:-0}" -gt 0 ]; then printf 'FIX  %s session control file(s) others can read   -> chmod -R go-rwx %s\n' "$open" "$d"; fi
  command -v jq >/dev/null 2>&1 || return 0
  n=0 newest=0
  for f in "$d"/sessions/*.json; do
    [ -f "$f" ] || continue
    n=$((n + 1)); f="$(jq -r '.lastAt // 0 | floor' "$f" 2>/dev/null)" || continue
    [ "${f:-0}" -gt "$newest" ] 2>/dev/null && newest="$f"
  done
  if [ "$n" = 0 ] || [ "$newest" = 0 ]; then echo "NOTE session control: no Claude Code session reports (plugin deploy-center, option session_control)"; return 0; fi
  n=$(( $(date +%s) - newest ))
  if [ "$n" -gt $((7 * 86400)) ]; then
    printf 'NOTE session control: no Claude Code session reported for %s days; is the plugin option session_control still on? (/plugin)\n' "$((n / 86400))"
  elif [ "$n" -ge 3600 ]; then printf 'ok   session control (the newest heartbeat %s h ago)\n' "$((n / 3600))"
  else printf 'ok   session control (the newest heartbeat %s min ago)\n' "$((n / 60))"; fi
}

# control_end_tree <pid>: TERM to the call and everything under it, KILL after 3 s for what is left. A pid can be given
# to another process in those 3 s, so KILL only goes to one that still is the same: same start time and command line.
# (Not found again by walking the tree: once the shell is gone, its children that ignore TERM have another parent.)
control_end_tree() {
  local root="$1" pids before after t0 t1 p
  t0="$(date +%s)"; before="$(control_ps)"
  pids="$(printf '%s\n' "$before" | awk -F'\t' -v r="$root" '{ here[$1] = 1; kids[$2] = kids[$2] " " $1 }
    function walk(p,   k, m, i) { print p; m = split(kids[p], k, " "); for (i = 1; i <= m; i++) walk(k[i]) }
    END { if (r in here) walk(r) }')"
  [ -n "$pids" ] || return 0
  for p in $pids; do kill -TERM "$p" 2>/dev/null || true; done
  sleep 3
  t1="$(date +%s)"; after="$(control_ps)"
  for p in $(awk -F'\t' -v want=" $(printf '%s ' $pids)" -v t0="$t0" -v t1="$t1" '
      FNR == NR { if (index(want, " " $1 " ")) { born[$1] = t0 - $3; args[$1] = $4 } next }
      ($1 in born) && args[$1] == $4 { d = t1 - $3 - born[$1]; if (d >= -2 && d <= 2) print $1 }' \
      <(printf '%s\n' "$before") <(printf '%s\n' "$after")); do
    kill -KILL "$p" 2>/dev/null || true
  done
}

# --- nudge: sessions that wait without a reason, turn in circles, or hang ------------------------------------------
# The words that mark a question to the user at the end of a turn (English and German). Better one session too many
# left alone than one nudged that waits for a real answer: a match means "leave it".
CONTROL_ASKS_RE='(\?|soll ich|möchtest du|willst du|magst du|bitte bestätig|bitte entscheide|deine entscheidung|should i|shall i|do you want|would you like|want me to|let me know|please confirm|which (one|option)|your call|your decision|need your|waiting for your|approve)'

# control_transcript_facts <transcript> [<loop n>]: what the end of a session's transcript (Claude Code JSONL) says:
# {asksUser, loop, loopCall, lastText}. asksUser: the last assistant message asks the user something (a question at
# its end, or AskUserQuestion / ExitPlanMode); loop: the last <loop n> tool calls (default 4) are one and the same call,
# or two calls taking turns. Only the last 400 lines are read; an unreadable file says nothing ({}).
control_transcript_facts() {
  local p="$1" n="${2:-4}"
  case "$n" in ''|*[!0-9]*) n=4 ;; esac
  [ -n "$p" ] && [ -f "$p" ] && [ -O "$p" ] || { echo '{}'; return 0; }
  tail -n 400 "$p" 2>/dev/null | jq -Rsc --argjson n "$n" --arg re "$CONTROL_ASKS_RE" '
    split("\n") | map(fromjson? // empty | select(type == "object" and .type == "assistant" and (.message.content | type) == "array"))
    | (map(.message.content[] | select(.type == "tool_use") | {name, input}) | map(tojson)) as $calls
    | (last // {}) as $m
    | ([$m.message.content[]? | select(.type == "text") | .text] | join("\n")) as $t
    | ($t | split("\n\n") | map(select(test("\\S"))) | last // "") as $para
    | ([$m.message.content[]? | select(.type == "tool_use") | .name] | any(. == "AskUserQuestion" or . == "ExitPlanMode")) as $askTool
    | ($calls[-($n):]) as $tail | ($calls[-(2 * $n):]) as $tail2
    | (($n >= 2 and ($tail | length) == $n and ($tail | unique | length) == 1)
       or ($n >= 2 and ($tail2 | length) == 2 * $n and ([$tail2[range(0; 2 * $n; 2)]] | unique | length) == 1
           and ([$tail2[range(1; 2 * $n; 2)]] | unique | length) == 1)) as $loop
    | {asksUser: ($askTool or ($para | ascii_downcase | test($re))),
       loop: $loop, loopCall: (if $loop then ($calls[-1] | fromjson | "\(.name) \(.input | tojson | .[0:120])") else null end),
       lastText: ($t[-300:] // "")}' 2>/dev/null || echo '{}'
}

# --- loops: the same error or the same call again and again within a few minutes -------------------------------------
# Tools that read or keep notes are left out of the same-call count: reading a file three times is no loop.
CONTROL_LOOP_SKIP='["Read","Glob","Grep","LS","TodoWrite","TaskCreate","TaskUpdate","TaskList","TaskGet","ToolSearch"]'

control_loop_n() { local n="${DEPLOYS_CONTROL_LOOP_N:-3}"; case "$n" in ''|*[!0-9]*|0|1) n=3 ;; esac; echo "$n"; }
control_loop_min() { local m="${DEPLOYS_CONTROL_LOOP_MIN:-10}"; case "$m" in ''|*[!0-9]*|0) m=10 ;; esac; echo "$m"; }
control_loop_now() { if [ -n "${DEPLOYS_CONTROL_LOOP_NOW:-}" ]; then echo "$DEPLOYS_CONTROL_LOOP_NOW"; else date +%s; fi; }

# control_loop_facts <transcript> [<n>] [<minutes>]: {session, folder, kind, count, what, since} when, within the last
# <minutes> of the transcript, one error text (kind "error": numbers and spaces do not count) or one tool call with the
# same input (kind "call") came <n> times or more; else null. The most repeated wins, an error before a call. Only the
# last 600 lines are read; `what` is cut to 100 characters with keys masked.
control_loop_facts() {
  local p="$1" n="${2:-$(control_loop_n)}" m="${3:-$(control_loop_min)}" out
  case "$n" in ''|*[!0-9]*) n=3 ;; esac; case "$m" in ''|*[!0-9]*) m=10 ;; esac
  [ -n "$p" ] && [ -f "$p" ] && [ -O "$p" ] || { echo null; return 0; }
  out="$(tail -n 600 "$p" 2>/dev/null | jq -Rsc --argjson n "$n" --argjson since "$(( $(control_loop_now) - m * 60 ))" \
      --argjson skip "$CONTROL_LOOP_SKIP" --arg f "$p" '
    def txt: if type == "string" then . elif type == "array" then ([.[] | objects | select(.type == "text") | .text] | join(" ")) else "" end;
    def short: gsub("\\s+"; " ") | ltrimstr(" ") | .[0:100];
    [split("\n")[] | fromjson? | objects] as $all
    | [$all[] | . + {t: ((.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null))} | select(.t != null and .t >= $since)] as $l
    | ([$l[] | select(.type == "assistant") | .t as $t | .message.content[]? | objects | select(.type == "tool_use")
        | select(.name as $x | $skip | index($x) | not)
        | {id, t: $t, k: ({name, input} | tojson),
           what: (.name + " " + ((.input.command // .input.file_path // .input.url // .input.pattern // (.input | tojson)) | tostring | short))}]
       | unique_by(.id)) as $calls
    | [$l[] | select(.type == "user") | .t as $t | .message.content[]? | objects | select(.type == "tool_result" and .is_error == true)
        | (.content | txt) as $x | select($x != "")
        | {t: $t, k: ($x | gsub("[0-9]+"; "#") | gsub("\\s+"; " ") | .[0:200]), what: ($x | short)}] as $errs
    | ([$errs | group_by(.k)[] | select(length >= $n) | {kind: "error", count: length, what: .[-1].what, since: (map(.t) | min)}]
       + [$calls | group_by(.k)[] | select(length >= $n) | {kind: "call", count: length, what: .[-1].what, since: (map(.t) | min)}])
    | sort_by(-.count, (if .kind == "error" then 0 else 1 end)) | .[0] // null
    | if . == null then null else
        {session: ([$all[] | .sessionId // empty][0] // ($f | split("/") | last | sub("\\.jsonl$"; ""))),
         folder: ([$all[] | .cwd // empty] | last // "" | sub("/+$"; "") | split("/") | last // "")} + . end' 2>/dev/null)" || out=null
  [ -n "$out" ] || out=null
  if declare -F af_mask >/dev/null; then printf '%s\n' "$out" | af_mask; else printf '%s\n' "$out"; fi
}

# control_loops [<n>] [<minutes>]: JSON [{session, folder, kind, count, what, since}] over every main transcript
# (DEPLOYS_CLAUDE_PROJECTS) written in the last <minutes>: sessions with or without the plugin.
control_loops() {
  local root="${DEPLOYS_CLAUDE_PROJECTS:-$HOME/.claude/projects}" m="${2:-$(control_loop_min)}" f
  [ -d "$root" ] || { echo '[]'; return 0; }
  # -mmin: only what changed in the window (+1 for the clock); a test clock (DEPLOYS_CONTROL_LOOP_NOW) reads all
  { if [ -n "${DEPLOYS_CONTROL_LOOP_NOW:-}" ]; then find "$root" -name '*.jsonl' -type f ! -path '*/subagents/*' 2>/dev/null
    else find "$root" -name '*.jsonl' -type f -mmin "-$((m + 1))" ! -path '*/subagents/*' 2>/dev/null; fi; } \
    | while IFS= read -r f; do control_loop_facts "$f" "${1:-}" "$m"; done | jq -sc 'map(select(. != null)) | sort_by(-.count)'
}

# control_with_loops <rows>: control_rows with .loop ({kind, count, what, since} or null) on each live session.
control_with_loops() {
  local rows="$1" out='{}' line id tr l
  while IFS=$'\t' read -r id tr; do
    [ -n "$id" ] && [ -n "$tr" ] || continue
    l="$(control_loop_facts "$tr")"; [ "$l" != null ] || continue
    out="$(jq -c --arg k "$id" --argjson v "$l" '.[$k] = ($v | del(.session, .folder))' <<<"$out")"
  done < <(jq -r '.[] | select(.state != "ended" and .state != "gone") | [.session, (.transcript // "")] | @tsv' <<<"$rows")
  jq -c --argjson l "$out" 'map(. + {loop: ($l[.session] // null)})' <<<"$rows"
}

# control_nudge_plan <rows> <idle min> <loop n> <dead min> <nudged state>: JSON [{session, folder, action, key, why}].
# action: "abort" (a Bash call over its limit: end it and tell the session), "note" (a message: go on, or break the
# circle), "standstill" (nudged before and still no step: journal and notify). Left out, always: a session waiting
# for an answer to a permission question, or whose last message asks the user something; ended and gone ones.
control_nudge_plan() {
  local rows="$1" idle="$2" loopn="$3" dead="$4" st="$5" now out='[]' r facts tr id
  now="$(date +%s)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    id="$(jq -r .session <<<"$r")"; tr="$(jq -r '.transcript // ""' <<<"$r")"
    facts="$(control_transcript_facts "$tr" "$loopn")"
    out="$(jq -c --argjson r "$r" --argjson f "$facts" --argjson st "$st" --argjson now "$now" \
      --argjson idle "$idle" --argjson dead "$dead" '
      ($r.folder // "?") as $dir | ($st[$r.session] // {}) as $o
      | (if ($r.askingS != null and $r.asking.kind == "permission") or ($f.asksUser // false) then null
         # nudged before, and not one step since: stuck for good; told once per standstill
         elif ($o.at // 0) > 0 and ($o.lastAt // -1) == ($r.lastAt // 0) and ($now - $o.at) >= $dead * 60 and ($o.standstill // false | not)
           then {action: "standstill", key: $o.key, why: "no step for \(($now - ($r.lastAt // $now)) / 60 | floor) min although nudged \(($now - $o.at) / 60 | floor) min ago"}
         elif $r.state == "working" and $r.stuck and $r.bashS != null and ($r.calls | length) > 0
           then {action: "abort", key: "bash:\($r.bash.since)", why: $r.reason}
         elif $r.state == "working" and ($f.loop // false)
           then {action: "note", key: "loop:\($f.loopCall):\($r.tools // 0)", why: "the same call again and again: \($f.loopCall)",
                 text: "Deploy Center sees you repeat the same step without progress (\($f.loopCall)). Stop repeating it: read the last output again, find out why it does not change, try a different approach or skip that part, then go on with the task."}
         elif $r.state == "working" and $r.stuck
           then {action: "note", key: "idle:\($r.lastAt)", why: $r.reason,
                 text: "Deploy Center: no step from you for \($r.idleS / 60 | floor) min. If something hangs, end it; then go on with the task, or end your turn with a short status of what is left."}
         elif $r.waitingS != null and $r.waitingS >= $idle * 60
           then {action: "note", key: "wait:\($r.waitingSince // $r.lastAt)", why: "ended its turn \($r.waitingS / 60 | floor) min ago without a question to you",
                 text: "Deploy Center: your turn ended without a question to the user. If the task is not done, go on with the next step now; if it is done, end with one line saying so."}
         else null end) as $a
      | if $a == null or ($a.action != "standstill" and $o.key == $a.key) then . else . + [$a + {session: $r.session, folder: $dir}] end' <<<"$out")"
  done < <(jq -c '.[] | select(.state != "ended" and .state != "gone" and .alive)' <<<"$rows")
  printf '%s\n' "$out"
}

# control_nudge <yes 0|1> <idle min> <loop n> <dead min> [<stuck min>]: the plan, done with yes = 1. Each nudge once
# per cause (<config>/control/nudged.json); a standstill goes to the journal (platform "claude") and as a notification.
control_nudge() {
  local yes="$1" idle="$2" loopn="$3" dead="$4" rows st='{}' plan f="$CONTROL_DIR/nudged.json" a id act key why text calls
  rows="$(control_rows "${5:-}")"
  [ -s "$f" ] && jq -e 'type == "object"' "$f" >/dev/null 2>&1 && st="$(cat "$f")"
  plan="$(control_nudge_plan "$rows" "$idle" "$loopn" "$dead" "$st")"
  if [ "$yes" != 1 ]; then printf '%s\n' "$plan"; return 0; fi
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    id="$(jq -r .session <<<"$a")" act="$(jq -r .action <<<"$a")" key="$(jq -r '.key // ""' <<<"$a")" why="$(jq -r .why <<<"$a")"
    case "$act" in
      abort)
        calls="$(jq -c --arg s "$id" '[.[] | select(.session == $s) | .calls[] | select(.ageS >= 60)]' <<<"$rows")"
        for n in $(jq -r '.[].pid' <<<"$calls"); do control_end_tree "$n"; done
        control_send "$id" note "Deploy Center ended a command of yours because it hung ($(jq -r 'map(.command[0:80]) | join("; ")' <<<"$calls")): $why. Do not run it again unchanged: find out why it did not finish (watch mode, a prompt waiting for input, a server that never exits, a missing timeout), fix that, then go on." ;;
      note) control_send "$id" note "$(jq -r .text <<<"$a")" ;;
      standstill)
        if declare -F journal_add >/dev/null; then journal_add claude "$(jq -r .folder <<<"$a")" stalled "Claude Code session ${id:0:8} stands still: $why" 2>/dev/null || true; fi
        if declare -F af_notify >/dev/null && ! control_quiet; then af_notify "Claude Code session stands still in $(jq -r .folder <<<"$a"): $why" >/dev/null; fi ;;
    esac
    st="$(jq -c --arg s "$id" --arg k "$key" --arg act "$act" --argjson now "$(date +%s)" --argjson r "$(jq -c --arg s "$id" '[.[] | select(.session == $s)][0] // {}' <<<"$rows")" '
      if $act == "standstill" then .[$s].standstill = true
      else .[$s] = {key: $k, at: $now, lastAt: ($r.lastAt // 0), action: $act, n: ((.[$s].n // 0) + 1)} end' <<<"$st")"
  done < <(jq -c '.[]' <<<"$plan")
  # sessions that are no longer there drop out of the file
  st="$(jq -c --argjson rows "$rows" '($rows | map(.session)) as $l | with_entries(select(.key as $k | $l | index($k)))' <<<"$st")"
  ( umask 077; mkdir -p "$CONTROL_DIR" && printf '%s\n' "$st" > "$f.$$" && mv -f "$f.$$" "$f" ) 2>/dev/null || true
  printf '%s\n' "$plan"
}

x_control_main() {
  local csv=0 since="" sub="${1:-list}" min="" yes=0 minage=60 note="" stop=0 days=1 id="" row="" calls="" text="" n="" only="" all=""
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    list|ls)
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --stuck-min) min="${2:-}"; shift ;;
          --stuck) stop=1 ;;
          --waiting) yes=1 ;;
          --failed) only=failed ;;
          --loops) only=loops ;;
          --folder) note="${2:-}"; [ -n "$note" ] || die_usage "--folder needs a folder name."; shift ;;
          *) die_usage "Usage: deploys control list [--json] [--stuck-min N] [--stuck] [--waiting] [--failed] [--loops] [--folder name]" ;;
        esac; shift
      done
      case "$min" in ''|*[!0-9]*) min="" ;; esac
      row="$(control_with_loops "$(control_rows "$min")")"
      local all; all="$(jq length <<<"$row")"
      if [ "$stop" = 1 ] || [ "$yes" = 1 ] || [ -n "$note" ]; then
        row="$(jq -c --argjson s "$stop" --argjson w "$yes" --arg f "$note" 'map(select(($s == 0 or (.stuck and .state == "working"))
          and ($w == 0 or (.state != "ended" and .state != "gone" and (.waitingS != null or (.askingS != null and .asking.kind == "permission"))))
          and ($f == "" or (.cwd | split("/") | map(select(. != "")) | last // "") == ($f | split("/") | map(select(. != "")) | last // ""))))' <<<"$row")"
      fi
      if [ "$only" = failed ]; then row="$(jq -c 'map(select(.state != "ended" and .state != "gone" and (.failures // 0) > 0))' <<<"$row")"; fi
      if [ "$only" = loops ]; then row="$(jq -c 'map(select(.loop != null))' <<<"$row")"; fi
      # --stuck / --waiting / --loops in a script: exit 1 while a session hangs, waits for you or turns in circles
      if { [ "$stop" = 1 ] || [ "$yes" = 1 ] || [ "$only" = loops ]; } && [ "$(jq length <<<"$row")" -gt 0 ]; then n=1; else n=0; fi
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$row"; return "$n"; fi
      if [ "$all" -gt 0 ] && [ "$(jq length <<<"$row")" = 0 ]; then
        if [ "$stop" = 1 ]; then echo "No stuck session${note:+ in $note}."
        elif [ "$yes" = 1 ]; then echo "No session waits for you${note:+ in $note}."
        elif [ "$only" = failed ]; then echo "No session with a failed tool call${note:+ in $note}."
        elif [ "$only" = loops ]; then echo "No session turns in circles${note:+ in $note}."
        else echo "No session in $note."; fi
        return 0
      fi
      [ "$(jq length <<<"$row")" -gt 0 ] || {
        echo "No session has reported yet. Turn on session_control in the Claude Code plugin deploy-center (/plugin), then start a session."
        return 0; }
      jq -r 'map(select(.state != "ended" and .state != "gone")) as $live
        | "\($live | length) live, \($live | map(select(.stuck)) | length) stuck"
            + ($live | map(select(.loop != null)) | length | if . > 0 then ", \(.) in circles" else "" end)
            + ($live | map(select(.askingS != null and .asking.kind == "permission")) | length | if . > 0 then ", \(.) wait for your answer" else "" end)
            + ($live | map(select(.waitingS != null and (.askingS == null or .asking.kind != "permission"))) | length | if . > 0 then ", \(.) wait\(if . == 1 then "s" else "" end) for you" else "" end),
          (.[] | select(.state != "ended" and .state != "gone")
           | "  \(if .stuck then "!" elif .askingS != null and .asking.kind == "permission" then "?" elif .loop != null then "↻" else " " end) \(.session[0:8])  \(.state | .[0:8] | . + (" " * (8 - length)))  \(.cwd | split("/") | last)"
             + (if .cpu != null then "  · \(.cpu)% CPU, \(.mb) MB" else "" end)
             + (if .bash and .asking.kind != "permission" then "  · Bash \(.bashS / 60 | floor) min: \(.bash.command[0:60])"
                elif .askingS != null and .asking.kind == "permission" then "  · waits for your answer to a permission question \(.askingS / 60 | floor) min (answer it in the session)"
                elif .waitingS != null then "  · waits for you \(.waitingS / 60 | floor) min"
                else "  · last step \(.idleS / 60 | floor) min ago" end)
             + (if .pending then "  · message waiting\(if .pendingS != null then " \(.pendingS / 60 | floor) min" else "" end)" else "" end)
             + (if .stuck then "\n       \(.reason)" else "" end)
             + (if .loop != null then "\n       in circles: \(if .loop.kind == "error" then "the same error" else "the same call" end) \(.loop.count)x: \(.loop.what)" else "" end))' <<<"$row"
      return "$n"
      ;;
    count)
      while [ "$#" -gt 0 ]; do case "$1" in --stuck-min) min="${2:-}"; shift ;; *) die_usage "Usage: deploys control count [--json] [--stuck-min N]" ;; esac; shift; done
      case "$min" in ''|*[!0-9]*) min="" ;; esac
      row="$(control_counts "$(control_rows "$min")")"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$row"; return 0; fi
      # short for a status bar: what is not zero, live always
      jq -r '["\(.live) live"] + ([["stuck", .stuck], ["asking", .asking], ["waiting", .waiting], ["unread", .pending]]
        | map(select(.[1] > 0) | "\(.[1]) \(.[0])")) | join(" · ")' <<<"$row"
      ;;
    show)
      [ "$#" -le 1 ] || die_usage "Usage: deploys control show <session> [--json]"
      # a session whose record was cleaned: its line in the history, if it has one
      all="$(control_rows)"
      if ! id="$(control_resolve "${1:-}" "$all" 2>/dev/null)" && [ -n "${1:-}" ] && [ -f "$CONTROL_DIR/history.jsonl" ]; then
        row="$(jq -c --arg w "$1" 'select(type == "object" and (.session == $w or (($w | length) >= 4 and (.session // "" | startswith($w)))))' \
          "$CONTROL_DIR/history.jsonl" 2>/dev/null | tail -n 1)"
        if [ -n "$row" ]; then
          if [ "${json:-0}" = 1 ]; then jq -c '. + {cleaned: true}' <<<"$row"; return 0; fi
          jq -r 'def m: . / 60 | floor | tostring + " min";
            "\(.session)  \(.cwd | split("/") | map(select(. != "")) | last // "?")  (\(.cwd))",
            "  ended      \(if .endedAt then (.endedAt | strflocaltime("%Y-%m-%d %H:%M")) else "?" end)\(if .how == "gone" then " (without a goodbye)" else "" end), ran \(if .runS != null then (.runS | m) else "?" end)",
            "  steps      \(.tools // 0) tool calls\(if (.failures // 0) > 0 then " (\(.failures) failed)" else "" end)\(if .prompts != null then ", \(.prompts) prompts" else "" end)",
            "  (from the history: its record was cleaned)"' <<<"$row"
          return 0
        fi
      fi
      id="$(control_resolve "${1:-}" "$all")"; shift || true
      text="$CONTROL_DIR/inbox/$id.jsonl"; n=0; [ -f "$text" ] && n="$(grep -c . "$text" || true)"
      calls="$CONTROL_DIR/delivered-$id.log"
      row="$(jq -c --arg s "$id" --argjson n "${n:-0}" --arg last "$(if [ -f "$calls" ]; then tail -n 1 "$calls"; fi)" --argjson now "$(date +%s)" '
        .[] | select(.session == $s) | . + {unread: $n, runS: ($now - (.startedAt // $now)),
          lastHandover: ($last | if . == "" then null else split("\t") | {at: (.[0] | tonumber? // null), event: (.[1] // ""), text: (.[2:] | join(" "))} end)}' <<<"$all")"
      [ -n "$row" ] || die "No session \"$id\". List: deploys control list"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$row"; return 0; fi
      jq -r 'def m: . / 60 | floor | tostring + " min";
        "\(.session)  \(.cwd | split("/") | map(select(. != "")) | last // "?")  (\(.cwd))",
        "  state      \(.state)\(if .stuck then " (stuck)" else "" end), started \(.runS | m) ago, last step \(.idleS | m) ago (\(.lastEvent // "?")\(if .lastTool then ", " + .lastTool else "" end))",
        "  steps      \(.tools // 0) tool calls\(if (.failures // 0) > 0 then " (\(.failures) failed)" else "" end)\(if .prompts then ", \(.prompts) prompts" else "" end)",
        (if .cpu != null then "  load       \(.cpu)% CPU, \(.mb) MB" else empty end),
        (if .bash then "  Bash       runs \(.bashS | m) (limit \(.stuckAfterMin)): \(.bash.command[0:100])" else empty end),
        (.calls[]? | "  call       pid \(.pid)  \(.ageS | m)  \(.procs) processes  \(.command[0:80])"),
        (if .askingS != null and .asking.kind == "permission" then "  asking     a permission question for \(.askingS | m) (answer it in the session)" else empty end),
        (if .waitingS != null then "  waiting    for you \(.waitingS | m)" else empty end),
        (if .stuck then "  reason     \(.reason)" else empty end),
        (if .unread > 0 then "  unread     \(.unread) message(s)\(if .pendingS != null then ", the first for \(.pendingS | m)" else "" end)" else empty end),
        (if .lastHandover then "  handed     \(if .lastHandover.at then (.lastHandover.at | strflocaltime("%Y-%m-%d %H:%M")) else "?" end)  \(.lastHandover.event)  \(.lastHandover.text[0:90])" else "  handed     nothing yet" end)' <<<"$row"
      ;;
    send)
      id="$(control_resolve "${1:-}")"; shift || true
      # `--` ends the options (the main parser sets endopts): a message that is just "--stop" is then text. --stdin or a
      # lone "-" reads the text from stdin, so it is not in the process list (ps shows every argument).
      local flags=1 fromin=0
      [ "${endopts:-}" != 1 ] || flags=0
      while [ "$#" -gt 0 ]; do
        if [ "$flags" = 1 ]; then
          case "$1" in
            --) flags=0; shift; continue ;;
            --stop) stop=1; shift; continue ;;
            --stdin) fromin=1; shift; continue ;;
            -) fromin=1; shift; continue ;;
          esac
        fi
        text="${text:+$text }$1"; shift
      done
      if [ "$fromin" = 1 ]; then
        [ -z "$text" ] || die_usage "deploys control send <session> --stdin takes the text from stdin, not from the arguments"
        text="$(cat)"; [ -n "$text" ] || die_usage "No text on stdin."
      fi
      [ "$stop" = 1 ] && [ -z "$text" ] && text="Please stop here."
      control_send "$id" "$([ "$stop" = 1 ] && echo stop || echo note)" "$text"
      if [ "${json:-0}" = 1 ]; then jq -cn --arg s "$id" --argjson stop "$([ "$stop" = 1 ] && echo true || echo false)" '{session: $s, queued: true, stop: $stop}'
      else echo "Queued for ${id:0:8}: the session reads it at its next step (after a tool call, before the next one when it is a stop, or when it ends its turn)."; fi
      ;;
    abort)
      all="$(control_rows)"
      id="$(control_resolve "${1:-}" "$all")"; shift || true
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --yes|-y) yes=1 ;;
          --min-age) minage="${2:-}"; shift ;;
          --note) note="${2:-}"; shift ;;
          # only these calls (the ones a confirmation listed): a call that started meanwhile is left alone
          --pid) case "${2:-}" in ''|*[!0-9]*) die_usage "--pid takes a process id." ;; esac; only="$only $2"; shift ;;
          *) die_usage "Usage: deploys control abort <session> [--yes] [--min-age S] [--pid N ...] [--note text]" ;;
        esac; shift
      done
      case "$minage" in ''|*[!0-9]*) die_usage "--min-age takes seconds." ;; esac
      calls="$(jq -c --arg s "$id" --argjson m "$minage" --arg only "$only" '($only | split(" ") | map(select(. != ""))) as $o
        | [.[] | select(.session == $s) | .calls[] | select(.ageS >= $m) | select(($o | length) == 0 or ((.pid | tostring) as $p | $o | index($p)))]' <<<"$all")"
      n="$(jq length <<<"$calls")"
      if [ "$n" = 0 ]; then
        if [ "${json:-0}" = 1 ]; then jq -cn --arg s "$id" '{session: $s, ended: [], note: "no Bash call runs that long"}'
        else echo "${id:0:8}: no Bash call runs longer than $minage s. Nothing ended."; fi
        return 0
      fi
      if [ "$yes" != 1 ]; then
        if [ "${json:-0}" = 1 ]; then jq -c --arg s "$id" '{session: $s, wouldEnd: ., confirm: "run again with --yes"}' <<<"$calls"
        else
          echo "Would end in ${id:0:8}:"; jq -r '.[] | "  pid \(.pid)  \(.ageS / 60 | floor) min  \(.procs) processes  \(.command[0:90])"' <<<"$calls"
          echo "Run again with --yes to end them. The session is told why."
        fi
        return 0
      fi
      for n in $(jq -r '.[].pid' <<<"$calls"); do control_end_tree "$n"; done
      text="The command you were running was ended by the user from Deploy Center because it hung ($(jq -r 'map(.command[0:80]) | join("; ")' <<<"$calls")). Do not run it again unchanged: find out why it did not finish (watch mode, a prompt waiting for input, a server that never exits, a missing timeout), fix that, then go on.${note:+ The user adds: $note}"
      control_send "$id" note "$text"
      if [ "${json:-0}" = 1 ]; then jq -c --arg s "$id" '{session: $s, ended: ., told: true}' <<<"$calls"
      else echo "Ended $(jq length <<<"$calls") call(s) in ${id:0:8}; the session is told why at its next step."; fi
      ;;
    clean)
      while [ "$#" -gt 0 ]; do case "$1" in --days) days="${2:-}"; shift ;; *) die_usage "Usage: deploys control clean [--days N]" ;; esac; shift; done
      case "$days" in ''|*[!0-9]*) die_usage "--days takes a number." ;; esac
      n=0 row="$(control_rows)"
      for id in $(jq -r --argjson d "$days" '.[] | select((.state == "ended" or .state == "gone") and .idleS >= $d * 86400) | .session' <<<"$row"); do
        control_remember "$(jq -c --arg s "$id" '.[] | select(.session == $s)' <<<"$row")"
        rm -f "$CONTROL_DIR/sessions/$id.json" "$CONTROL_DIR/inbox/$id.jsonl" "$CONTROL_DIR/delivered-$id.log"; n=$((n+1))
      done
      if [ "${json:-0}" = 1 ]; then jq -cn --argjson n "$n" '{removed: $n}'; else echo "Removed $n ended session(s)."; fi
      ;;
    history)
      n="" since="" csv=0
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --last) n="${2:-}"; shift ;;
          --folder) note="${2:-}"; [ -n "$note" ] || die_usage "--folder needs a folder name."; shift ;;
          --summary) yes=1 ;;
          --days) since="${2:-}"; case "$since" in ''|*[!0-9]*|0) die_usage "--days takes a number (1 or more)." ;; esac; since=$((10#$since)); shift ;;
          --csv) csv=1 ;;
          *) die_usage "Usage: deploys control history [--last N] [--days N] [--folder name] [--summary] [--csv]" ;;
        esac; shift
      done
      # --days alone means all of those days; else the last 20
      if [ -z "$n" ]; then if [ -n "$since" ]; then n=500; else n=20; fi; fi
      case "$n" in *[!0-9]*|0) die_usage "--last takes a number (1 or more)." ;; esac
      n=$((10#$n))
      row="$CONTROL_DIR/history.jsonl"
      text="$( { if [ -f "$row" ]; then cat "$row"; fi; } | jq -sc --arg f "$note" --argjson n "$n" --argjson since "$(( ${since:-0} * 86400 ))" '
        map(select(type == "object" and ($since == 0 or (.endedAt // 0) >= now - $since) and ($f == "" or (.cwd // "" | split("/") | map(select(. != "")) | last // "") == ($f | split("/") | map(select(. != "")) | last // ""))))
        | .[-$n:]' 2>/dev/null)"
      [ -n "$text" ] || text='[]'
      # --summary: per folder, the most time first
      if [ "$yes" = 1 ]; then
        text="$(jq -c 'group_by(.cwd // "" | split("/") | map(select(. != "")) | last // "?")
          | map({folder: (.[0].cwd // "" | split("/") | map(select(. != "")) | last // "?"), sessions: length,
                 runS: (map(.runS // 0) | add), tools: (map(.tools // 0) | add), failures: (map(.failures // 0) | add)})
          | sort_by(-.runS)' <<<"$text")"
        if [ "${json:-0}" = 1 ]; then printf '%s\n' "$text"; return 0; fi
        if [ "$csv" = 1 ]; then
          jq -r '(["folder","sessions","seconds","toolCalls","failures"] | @csv), (.[] | [.folder, .sessions, .runS, .tools, .failures] | @csv)' <<<"$text"
          return 0
        fi
        if [ "$(jq length <<<"$text")" = 0 ]; then echo "No ended session${note:+ in $note} in the history yet."; return 0; fi
        echo "Per folder (the last $n ended sessions at most):"
        jq -r '.[] | "  \(.folder | . + (" " * ([16 - length, 1] | max)))\(.sessions) session\(if .sessions == 1 then "" else "s" end), "
          + "\(if .runS >= 3600 then "\(.runS / 3600 | floor) h \(.runS % 3600 / 60 | floor) min" else "\(.runS / 60 | floor) min" end), "
          + "\(.tools) tool calls\(if .failures > 0 then " (\(.failures) failed)" else "" end)"' <<<"$text"
        jq -r '(map(.sessions) | add) as $s | (map(.runS) | add) as $r | (map(.tools) | add) as $t | (map(.failures) | add) as $f
          | "  total           \($s) session\(if $s == 1 then "" else "s" end), "
            + "\(if $r >= 3600 then "\($r / 3600 | floor) h \($r % 3600 / 60 | floor) min" else "\($r / 60 | floor) min" end), "
            + "\($t) tool calls\(if $f > 0 then " (\($f) failed)" else "" end)"' <<<"$text"
        return 0
      fi
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$text"; return 0; fi
      if [ "$csv" = 1 ]; then
        jq -r '(["session","folder","startedAt","seconds","toolCalls","failures","prompts","how"] | @csv),
          (.[] | [.session, (.cwd // "" | split("/") | map(select(. != "")) | last // "?"),
                  (if .startedAt then (.startedAt | floor | todate) else "" end), .runS, .tools, .failures, .prompts, .how] | @csv)' <<<"$text"
        return 0
      fi
      if [ "$(jq length <<<"$text")" = 0 ]; then echo "No ended session${note:+ in $note} in the history yet (deploys control clean, also nightly, writes it)."; return 0; fi
      echo "Ended Claude Code sessions (newest last):"
      jq -r '.[] | "  \(if .startedAt then (.startedAt | strflocaltime("%Y-%m-%d %H:%M")) else "?               " end)  \(.session[0:8])  \((.cwd | split("/") | map(select(. != "")) | last // "?") | . + (" " * ([16 - length, 1] | max)))"
        + "\(if .runS != null then (if .runS >= 3600 then "\(.runS / 3600 | floor) h \(.runS % 3600 / 60 | floor) min" else "\(.runS / 60 | floor) min" end) else "?" end)"
        + ", \(.tools) tool calls\(if (.failures // 0) > 0 then " (\(.failures) failed)" else "" end)\(if .prompts != null then ", \(.prompts) prompts" else "" end)\(if .how == "gone" then " (ended without a goodbye)" else "" end)"' <<<"$text"
      ;;
    watch)
      local every=5 count=0 round=0 pass=()
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --every) every="${2:-}"; shift ;;
          --count) count="${2:-}"; shift ;;
          --stuck-min) pass+=(--stuck-min "${2:-}"); min="${2:-}"; shift ;;
          --stuck|--waiting) pass+=("$1") ;;
          --folder) pass+=(--folder "${2:-}"); shift ;;
          --notify) yes=1 ;;
          --nudge) only=nudge ;;
          *) die_usage "Usage: deploys control watch [--every S] [--count N] [--stuck-min N] [--stuck] [--waiting] [--folder name] [--notify] [--nudge]" ;;
        esac; shift
      done
      case "$every" in ''|*[!0-9]*) every=0 ;; esac
      every=$((10#$every)); [ "$every" -ge 1 ] || die_usage "--every takes seconds (1 or more)."
      case "$count" in ''|*[!0-9]*) die_usage "--count takes a number." ;; esac
      while :; do
        round=$((round + 1))
        if [ "${json:-0}" != 1 ]; then
          if [ -t 1 ]; then clear 2>/dev/null || true; fi   # a pipe or file gets no control characters
          echo "$(date '+%H:%M:%S')  every ${every}s, Ctrl-C ends"
        fi
        x_control_main list ${pass[@]+"${pass[@]}"} || true   # --stuck/--waiting exit 1 when they find one: no reason to stop
        if [ "$yes" = 1 ]; then n="$(control_alert "$min" | grep -c .)"; [ "$n" = 0 ] || [ "${json:-0}" = 1 ] || echo "Notified about $n session(s)."; fi
        if [ "$only" = nudge ]; then n="$(control_nudge 1 "${DEPLOYS_CONTROL_NUDGE_IDLE_MIN:-10}" 4 30 "$min" | jq length)"; [ "$n" = 0 ] || [ "${json:-0}" = 1 ] || echo "Nudged $n session(s)."; fi
        [ "$count" -gt 0 ] && [ "$round" -ge "$count" ] && break
        [ "${json:-0}" = 1 ] || echo
        sleep "$every"
      done
      ;;
    alert)
      n=10
      local budget=""
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --stuck-min) min="${2:-}"; shift ;;
          --asking-min) n="${2:-}"; shift ;;
          --waiting-min) note="${2:-}"; case "$note" in ''|*[!0-9]*) die_usage "--waiting-min takes minutes." ;; esac; shift ;;
          --budget-min) budget="${2:-}"; case "$budget" in ''|*[!0-9]*) die_usage "--budget-min takes minutes." ;; esac; shift ;;
          *) die_usage "Usage: deploys control alert [--stuck-min N] [--asking-min N] [--waiting-min N] [--budget-min N]" ;;
        esac; shift
      done
      case "$min" in ''|*[!0-9]*) min="" ;; esac
      case "$n" in ''|*[!0-9]*) die_usage "--asking-min takes minutes." ;; esac
      text="$(control_alert "$min" "$n" "$note" "$budget")"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$text" | jq -Rsc --argjson q "$(control_quiet && echo true || echo false)" 'split("\n") | map(select(length > 0)) | {notified: ., quiet: $q}'
      elif control_quiet; then echo "Quiet hours ($DEPLOYS_CONTROL_QUIET): no notification now; a hang that lasts is told after them."
      elif [ -n "$text" ]; then printf 'Notified: %s\n' "$text"
      else echo "Nothing new: no new stuck session, no new open permission question."; fi
      ;;
    loops)
      local ln="" lm=""
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --n) ln="${2:-}"; shift ;;
          --min) lm="${2:-}"; shift ;;
          *) die_usage "Usage: deploys control loops [--n 3] [--min 10] [--json]" ;;
        esac; shift
      done
      [ -z "$ln" ] || [[ "$ln" =~ ^[0-9]+$ && "$ln" -ge 2 ]] || die_usage "--n takes 2 or more (how often the same error or call)."
      [ -z "$lm" ] || [[ "$lm" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--min takes minutes, 1 to 9999."
      [ -n "$lm" ] || lm="$(control_loop_min)"
      row="$(control_loops "$ln" "$lm")"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$row"; return 0; fi
      if [ "$(jq length <<<"$row")" = 0 ]; then echo "No session turns in circles (the same error or call ${ln:-$(control_loop_n)} times within $lm min)."; return 0; fi
      jq -r --argjson m "$lm" '.[] | "↻ \(.session[0:8])  \(if .folder == "" then "?" else .folder end): \(if .kind == "error" then "the same error" else "the same call" end) \(.count)x in \($m) min\n    \(.what)"' <<<"$row"
      echo "Only shown: nothing was stopped. 'deploys control send <session> <text>' can tell one to change course."
      ;;
    log)
      id="$(control_resolve "${1:-}")"; shift || true
      n=20
      while [ "$#" -gt 0 ]; do case "$1" in --last) n="${2:-}"; shift ;; *) die_usage "Usage: deploys control log <session> [--last N]" ;; esac; shift; done
      case "$n" in ''|*[!0-9]*|0) die_usage "--last takes a number (1 or more)." ;; esac
      row="$CONTROL_DIR/delivered-$id.log"
      text="$( { if [ -f "$row" ]; then tail -n "$n" "$row"; fi; } | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t")
        | {at: (.[0] | tonumber? // null), event: (.[1] // ""), text: (.[2:] | join(" "))})')"
      [ -n "$text" ] || text='[]'
      if [ "${json:-0}" = 1 ]; then jq -c --arg s "$id" '{session: $s, delivered: .}' <<<"$text"; return 0; fi
      if [ "$(jq length <<<"$text")" = 0 ]; then echo "${id:0:8}: nothing handed over yet."; return 0; fi
      echo "Handed to ${id:0:8} (newest last):"
      jq -r '.[] | "  \(if .at then (.at | strflocaltime("%Y-%m-%d %H:%M")) else "?" end)  \(.event | . + (" " * ([18 - length, 1] | max)))\(.text[0:120])"' <<<"$text"
      ;;
    unsend)
      id="$(control_resolve "${1:-}")"; shift || true
      [ "$#" -eq 0 ] || die_usage "Usage: deploys control unsend <session>"
      row="$CONTROL_DIR/inbox/$id.jsonl" n=0
      # Claimed first, like the hook does: a message is either handed over or withdrawn, never both.
      local locked=""; ! declare -F file_lock >/dev/null || [ ! -f "$row" ] || { file_lock "$row" && locked=1; }
      if [ -f "$row" ] && mv -f "$row" "$row.unsend.$$" 2>/dev/null; then n="$(grep -c . "$row.unsend.$$" || true)"; rm -f "$row.unsend.$$"; fi
      [ -z "$locked" ] || file_unlock "$row"
      if [ "${json:-0}" = 1 ]; then jq -cn --arg s "$id" --argjson n "${n:-0}" '{session: $s, withdrawn: $n}'
      elif [ "${n:-0}" = 0 ]; then echo "${id:0:8}: no message waits (it was read already, or none was sent)."
      else echo "Withdrew ${n} message(s) from ${id:0:8}."; fi
      ;;
    limit|limits)
      if [ "$#" -eq 0 ]; then
        if [ "${json:-0}" = 1 ]; then control_limits; return 0; fi
        echo "A Bash call counts as stuck after ${DEPLOYS_CONTROL_STUCK_MIN:-20} min, or after these when its command contains the word:"
        control_limits | jq -r --argjson b "$CONTROL_STUCK_BUILTIN" 'to_entries | sort_by(.key)[]
          | "  \(.key)\(" " * ([24 - (.key | length), 1] | max))\(.value) min\(if ($b[.key] // null) == .value then "  (built in)" else "" end)"'
        return 0
      fi
      text="${1:-}"; n="${2:-}"
      case "$text" in ""|*[!A-Za-z0-9\ ._/-]*) die_usage "Name a command word: letters, digits, space, . _ / - (e.g. xcodebuild, \"docker build\")." ;; esac
      [ "${#text}" -ge 2 ] && [ "${#text}" -le 40 ] || die_usage "The command word takes 2 to 40 characters."
      ( umask 077; mkdir -p "$CONTROL_DIR" ) || die "Cannot write $CONTROL_DIR"
      row='{}'; [ -s "$CONTROL_DIR/stuck.json" ] && jq -e 'type == "object"' "$CONTROL_DIR/stuck.json" >/dev/null 2>&1 && row="$(cat "$CONTROL_DIR/stuck.json")"
      case "$n" in
        --unset) row="$(jq -c --arg k "$text" 'del(.[$k])' <<<"$row")" ;;
        ''|*[!0-9]*) die_usage "Usage: deploys control limit <word> <minutes> | <word> --unset" ;;
        *) [ "$n" -ge 1 ] && [ "$n" -le 1440 ] || die_usage "Minutes from 1 to 1440."
           row="$(jq -c --arg k "$text" --argjson v "$n" '.[$k] = $v' <<<"$row")" ;;
      esac
      printf '%s\n' "$row" > "$CONTROL_DIR/stuck.json.$$" && mv -f "$CONTROL_DIR/stuck.json.$$" "$CONTROL_DIR/stuck.json" || die "Cannot write $CONTROL_DIR/stuck.json"
      if [ "${json:-0}" = 1 ]; then control_limits
      elif [ "$n" = --unset ]; then echo "\"$text\": back to $(control_limits | jq -r --arg k "$text" --arg d "${DEPLOYS_CONTROL_STUCK_MIN:-20}" '.[$k] // ($d | tonumber)') min."
      else echo "\"$text\": a Bash call with it counts as stuck after $n min."; fi
      ;;
    nudge)
      local idle="${DEPLOYS_CONTROL_NUDGE_IDLE_MIN:-10}" loopn=4 dead=30
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --yes|-y) yes=1 ;;
          --idle-min) idle="${2:-}"; shift ;;
          --loop) loopn="${2:-}"; shift ;;
          --dead-min) dead="${2:-}"; shift ;;
          --stuck-min) min="${2:-}"; shift ;;
          --on-stop)
            case "${2:-}" in on|off) ;; *) die_usage "--on-stop takes on or off." ;; esac
            ( umask 077; mkdir -p "$CONTROL_DIR" && jq -cn --argjson on "$([ "$2" = on ] && echo true || echo false)" '{onStop: $on}' > "$CONTROL_DIR/nudge.json" ) \
              || die "Cannot write $CONTROL_DIR/nudge.json"
            if [ "${json:-0}" = 1 ]; then cat "$CONTROL_DIR/nudge.json"
            elif [ "$2" = on ]; then echo "On: a turn that ends right after announcing its next step, without a question to you, goes on once (plugin hook)."
            else echo "Off: turns end as Claude ends them."; fi
            return 0 ;;
          *) die_usage "Usage: deploys control nudge [--yes] [--idle-min N] [--loop N] [--dead-min N] [--stuck-min N] | --on-stop on|off" ;;
        esac; shift
      done
      for n in "$idle" "$loopn" "$dead"; do case "$n" in ''|*[!0-9]*) die_usage "--idle-min, --loop and --dead-min take whole numbers." ;; esac; done
      [ "$loopn" -ge 2 ] || die_usage "--loop takes 2 or more (the same call that many times in a row)."
      case "$min" in ''|*[!0-9]*) min="" ;; esac
      row="$(control_nudge "$yes" "$idle" "$loopn" "$dead" "$min")"
      if [ "${json:-0}" = 1 ]; then jq -c --argjson y "$yes" '{done: ($y == 1), nudges: .}' <<<"$row"; return 0; fi
      if [ "$(jq length <<<"$row")" = 0 ]; then echo "No session to nudge: none waits without a reason, turns in circles or hangs."; return 0; fi
      if [ "$yes" = 1 ]; then echo "Nudged:"; else echo "Would nudge (run again with --yes):"; fi
      jq -r '.[] | "  \(.session[0:8])  \(.folder)  \(if .action == "abort" then "end the hung call, tell why" elif .action == "standstill" then "journal + notification" else "message" end): \(.why)"' <<<"$row"
      ;;
    *) die_usage "Usage: deploys control list|count|show|send|abort|nudge|clean|history|limit (deploys more control)" ;;
  esac
}
