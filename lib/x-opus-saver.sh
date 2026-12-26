# shellcheck shell=bash
# lib/x-opus-saver.sh — `deploys opus-saver`: while the week's Claude usage runs ahead of the week, idle desktop sessions
# on Opus are asked to go on with Sonnet, and back to Opus once usage is under the schedule again.
#
#   deploys opus-saver [--yes] [--json]     the sessions that would be asked (a list without --yes)
#   deploys opus-saver on|off|status        ask them by itself, every 5 minutes from the perf agent ("opusSaver" in
#                                           desktop-sessions.json, on unless set to false)
#
# Saving starts when the week's use is more than 10 points over the elapsed share of the week, or over 70 %; it ends when
# the use is at or under the elapsed share and not over 70 %. In between nothing changes.
#
# A shell command cannot change another session's model, and the desktop app's files are only read. So the session is
# asked through `deploys control send` to switch itself (set_session_model with "self"; the app may ask the user first).
# A switch counts only once the session's desktop file names the new model. Asked: live desktop sessions on Opus that are
# between turns; not pinned or starred, not in plan mode, nothing about architecture, migrations or security in the
# title, and not hunting a bug (any recent red check or one error twice). Needs the deploy-center plugin with session_control.
# Sourced by deploys; uses die_usage, journal_add, control_send and lib/desktopsessions.sh.
# x-command: opus-saver | ask Opus sessions to use Sonnet while the week's usage runs ahead | deploys opus-saver [--yes] [--json] | on|off|status

OPUSSAVER_SKIP_TITLE='architect|architektur|migration|migrier|datenbank|database|schema|security|sicherheit|planning|planung|konzept|\bplan\b'
OPUSSAVER_BUG_TITLE='\bbug|\bfehler|debug|autofix|kaputt|broken|failing|\bred\b|\brot\b|crash|absturz|hotfix'
OPUSSAVER_CHECK_CMD='(^|[ /&;|])(test|tests|vitest|jest|tsc|lint|eslint|typecheck|build|precheck\.sh|ci-local\.sh|check[-_a-z]*\.(py|sh)|pytest|playwright|xcodebuild)'

opussaver_on() { [ "$(jq -r '.opusSaver != false' "$DSESS_CONF" 2>/dev/null || echo true)" != false ]; }
opussaver_state() { echo "$CONFIG_DIR/opus-saver.json"; }
opussaver_load() {
  local s; s="$(jq -c 'if type == "object" then . else {} end | {since: (.since // null), sessions: (.sessions // {})}' "$(opussaver_state)" 2>/dev/null)"
  [ -n "$s" ] || s='{"since":null,"sessions":{}}'
  printf '%s\n' "$s"
}
opussaver_save() { mkdir -p "$CONFIG_DIR" && printf '%s\n' "$1" > "$(opussaver_state).$$" && mv -f "$(opussaver_state).$$" "$(opussaver_state)"; }

# The mail address of the account the desktop app is signed in to; only read to join with claude-usage.json.
opussaver_email() {
  local acc f e main="$HOME/.claude.json"
  [ -z "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ] || main="$DEPLOYS_DESKTOP_SESSIONS_FIXTURE/claude.json"
  acc="$(dsess_signed_in_account)"; [ -n "$acc" ] || return 0
  for f in "$main" "${CLAUDE_PROFILES_DIR:-$CONFIG_DIR/claude-profiles}"/*/.claude.json; do
    [ -f "$f" ] || continue
    e="$(jq -r --arg a "$acc" 'select(.oauthAccount.accountUuid == $a) | .oauthAccount.emailAddress // ""' "$f" 2>/dev/null)"
    [ -z "$e" ] || { printf '%s\n' "$e"; return 0; }
  done
}

# {level: "over"|"under"|"between"|"unknown", week, elapsed} in percent. A reading older than a day never says "under":
# the use may have grown since.
opussaver_level() {
  local email out
  email="$(opussaver_email)"
  out="$(jq -c --arg e "$email" --argjson now "$(dsess_now)" '
    (if $e == "" then null else .[$e] end) as $u
    | if ($u | type) != "object" or ($u.week | type) != "number" then {level: "unknown", week: null, elapsed: null}
      else (($u.resetsAt | type) == "number" and $u.resetsAt <= $now) as $past
      | (if $past then 0 else $u.week * 100 end) as $w
      | (if ($u.resetsAt | type) != "number" then null
         else (($now - $u.resetsAt + 604800) % 604800) / 6048 end) as $el
      | {week: ($w | round), elapsed: (if $el == null then null else ($el | round) end),
         level: (if $w > 70 or ($el != null and $w > $el + 10) then "over"
                 elif $el != null and $w <= $el and ($past or (($u.at // 0) > $now - 86400)) then "under"
                 else "between" end)} end' "$CONFIG_DIR/claude-usage.json" 2>/dev/null)"
  [ -n "$out" ] || out='{"level":"unknown","week":null,"elapsed":null}'
  printf '%s\n' "$out"
}

# The desktop file of a live process (read only): {title, model, pinned, plan, branch}.
opussaver_desktop() {
  local f
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  for f in "$(dsess_base)"/*/*/"$1".json; do
    [ -f "$f" ] || continue
    jq -c 'select(.isArchived != true) | {title: (.title // "" | tostring), model: (.model // "" | tostring), branch: (.branch // "" | tostring),
      pinned: (.isPinned == true or .isStarred == true or .pinned == true or (.pinnedAt // null) != null), plan: (.permissionMode == "plan")}' "$f" 2>/dev/null
    return 0
  done
  return 1
}

# The live desktop sessions with a heartbeat: one {session, host, status, transcript, title, model, ...} per line.
opussaver_sessions() {
  local beats f row host d
  beats="$(for f in "$CONTROL_DIR"/sessions/*.json; do [ -f "$f" ] && jq -c . "$f" 2>/dev/null; done | jq -sc .)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    host="$(jq -r .host <<<"$row")"
    d="$(opussaver_desktop "$host")" && [ -n "$d" ] || continue
    jq -c --argjson d "$d" '. + $d | .title |= (gsub("[\\x00-\\x1f\\x7f\"\\\\]"; " ") | .[0:80])' <<<"$row"
  done < <(dsess_live | jq -c --argjson beats "$beats" '.[] | select(.host != "") | . as $p
    | ([$beats[] | select(.pid == $p.pid and .entrypoint == "claude-desktop" and .state != "ended")] | max_by(.lastAt)) as $b
    | select($b != null) | {session: $b.session, host: $p.host, status: $p.status, transcript: ($b.transcript // "")}')
}

# opussaver_red <transcript> <since epoch>: {red: failed check runs, twice: one error came twice} of the main thread
# (subagent lines are left out) in the last 600 lines.
opussaver_red() {
  local p="$1"
  [ -n "$p" ] && [ -f "$p" ] && [ -O "$p" ] || { echo '{"red":0,"twice":false}'; return 0; }
  tail -n 600 "$p" 2>/dev/null | jq -Rsc --argjson since "$2" --arg re "$OPUSSAVER_CHECK_CMD" '
    def at: (.timestamp // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0);
    [split("\n")[] | fromjson? // empty | select(type == "object" and .isSidechain != true and (.message.content | type) == "array")] as $m
    | (reduce ($m[] | .message.content[] | select(.type == "tool_use" and .name == "Bash")) as $u ({}; .[$u.id] = ($u.input.command // ""))) as $cmd
    | [$m[] | select(at >= $since) | .message.content[] | select(.type == "tool_result" and .is_error == true and $cmd[.tool_use_id] != null)
       | {cmd: $cmd[.tool_use_id], err: (.content | if type == "array" then map(.text? // "") | join("\n") else tostring end
          | gsub("Exit code [0-9]+"; "") | gsub("^\\s+|\\s+$"; "") | .[0:300])}] as $e
    | {red: ([$e[] | select(.cmd | test($re))] | length),
       twice: ([$e[] | .err | select(length > 0)] | group_by(.) | any(length > 1))}' 2>/dev/null || echo '{"red":0,"twice":false}'
}

# Why a session on Opus stays there; nothing when it may be asked.
opussaver_keep() {  # opussaver_keep <session row>
  local why
  why="$(jq -r --arg skip "$OPUSSAVER_SKIP_TITLE" --arg bug "$OPUSSAVER_BUG_TITLE" '
    if .status != "idle" then "busy"
    elif .pinned then "pinned"
    elif .plan or (.title | ascii_downcase | test($skip)) then "architecture or planning"
    elif (.title | ascii_downcase | test($bug)) or (.branch | test("autofix")) then "bug hunt"
    else "" end' <<<"$1")"
  if [ -z "$why" ]; then
    why="$(opussaver_red "$(jq -r .transcript <<<"$1")" 0 | jq -r 'if .red >= 1 or .twice then "bug hunt" else "" end')"
  fi
  printf '%s' "$why"
}

# Who switched it on: only an explicit true says "the user". Without that it is Deploy Center's default (on until set to false).
opussaver_origin() {
  if [ "$(jq -r '.opusSaver == true' "$DSESS_CONF" 2>/dev/null || echo false)" = true ]; then echo "turned on by the user"
  else echo "Deploy Center's default setting, switch off with deploys opus-saver off"; fi
}
opussaver_text_down() {
  printf '%s' "Deploy Center (opus-saver, $(opussaver_origin)): this week's Claude usage is ahead of schedule. At the end of your current step, switch this session to the newest Sonnet model with the Claude app's set_session_model tool (session_id \"self\"). Change only your own model: leave advisor and team:entscheidung subagents as they are. If this session is about architecture, a database migration, security or a hard bug, or you have no such tool, or the user declines: carry on as before and say so in one line."
}
opussaver_text_up() {  # opussaver_text_up <model> <reason>
  printf '%s' "Deploy Center (opus-saver, $(opussaver_origin)): $2, so switch this session back to $1 with the Claude app's set_session_model tool (session_id \"self\") at the end of your current step. If you have no such tool or the user declines: carry on and say so in one line."
}

# opussaver_run <yes 0|1>: one look. With 0 nothing is sent or written.
opussaver_run() {
  local yes="$1" lv level state now rows row sid title model entry at from why n=0 back=0 red
  lv="$(opussaver_level)"; level="$(jq -r .level <<<"$lv")"; now="$(dsess_now)"
  state="$(opussaver_load | jq -c --argjson now "$now" '.sessions |= with_entries(select(.value.at >= $now - 1209600))')"
  case "$level" in
    over) state="$(jq -c --argjson now "$now" '.since //= $now' <<<"$state")" ;;
    under) state="$(jq -c '.since = null' <<<"$state")" ;;
  esac
  rows="$(opussaver_sessions)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    sid="$(jq -r .session <<<"$row")"; title="$(jq -r .title <<<"$row")"; model="$(jq -r .model <<<"$row")"
    [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    entry="$(jq -c --arg s "$sid" '.sessions[$s] // empty' <<<"$state")"
    # Back on Opus after it was asked back: forgotten, unless it came back for red checks.
    if [ -n "$entry" ] && [[ "$model" == claude-opus* ]] && [ "$(jq -r '.back != null and .red != true' <<<"$entry")" = true ]; then
      state="$(jq -c --arg s "$sid" 'del(.sessions[$s])' <<<"$state")"; entry=""
    fi
    if [ -n "$entry" ]; then
      [ "$(jq -r '.back == null' <<<"$entry")" = true ] && [[ "$model" == claude-sonnet* ]] && [ "$(jq -r .status <<<"$row")" = idle ] || continue
      at="$(jq -r .at <<<"$entry")"; from="$(jq -r .from <<<"$entry")"; [[ "$from" =~ ^claude-[a-z0-9.-]+$ ]] || from="the newest Opus model"
      red=false
      [ "$(opussaver_red "$(jq -r .transcript <<<"$row")" "$at" | jq -r .red)" -lt 2 ] || red=true
      if [ "$red" = true ]; then why="checks went red twice since the switch"
      elif [ "$level" = under ]; then why="the week's usage is under schedule again"
      else continue; fi
      back=$((back + 1))
      if [ "$yes" != 1 ]; then echo "  would ask back to Opus: $title"; continue; fi
      control_send "$sid" note "$(opussaver_text_up "$from" "$why")" auto
      state="$(jq -c --arg s "$sid" --argjson now "$now" --argjson red "$red" '.sessions[$s] += {back: $now, red: $red}' <<<"$state")"
      journal_add claude "$title" other "Asked to switch back to Opus ($why), session ${sid:0:8}" 2>/dev/null || true
      echo "  asked back to Opus: $title"
    else
      [ "$level" = over ] && [[ "$model" == claude-opus* ]] || continue
      why="$(opussaver_keep "$row")"; [ -z "$why" ] || continue
      n=$((n + 1))
      if [ "$yes" != 1 ]; then echo "  would ask: $title"; continue; fi
      control_send "$sid" note "$(opussaver_text_down)" auto
      state="$(jq -c --arg s "$sid" --arg h "$(jq -r .host <<<"$row")" --arg m "$model" --argjson now "$now" \
        '.sessions[$s] = {at: $now, host: $h, from: $m, back: null, red: false}' <<<"$state")"
      journal_add claude "$title" other "Asked to switch to Sonnet (week's usage ahead of schedule), session ${sid:0:8}" 2>/dev/null || true
      echo "  asked: $title"
    fi
  done <<<"$rows"
  [ "$yes" != 1 ] || opussaver_save "$state"
  if [ "$yes" = 1 ] && [ "$n" -gt 0 ]; then dsess_notify "Opus saving mode: $n Claude session(s) asked to use Sonnet; they get the message at their next step."; fi
  [ $(( n + back )) -gt 0 ] || echo "No session to ask (usage: $(jq -r '"week \(.week // "?") %, elapsed \(.elapsed // "?") %, \(.level)"' <<<"$lv"))."
}

# {on, since, asked, switched, back, level, week, elapsed}. asked: sessions asked to use Sonnet and not asked back;
# switched: those whose desktop file names a Sonnet model now.
opussaver_status_json() {
  local state host switched=0
  state="$(opussaver_load)"
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    [[ "$(opussaver_desktop "$host" | jq -r .model)" != claude-sonnet* ]] || switched=$((switched + 1))
  done < <(jq -r '.sessions[] | select(.back == null) | .host // ""' <<<"$state")
  jq -c --argjson on "$(opussaver_on && echo true || echo false)" --argjson lv "$(opussaver_level)" --argjson sw "$switched" '
    {on: $on, since: (if $on then .since else null end), asked: ([.sessions[] | select(.back == null)] | length),
     switched: $sw, back: ([.sessions[] | select(.back != null)] | length)} + $lv' <<<"$state"
}

# From perf tick, every 5 minutes, in the background.
opussaver_tick() {
  opussaver_on && [ -f "$CONFIG_DIR/claude-usage.json" ] || return 0
  local stamp="$PERF_DIR/opussaver.stamp" now last
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 300 ] || return 0
  declare -F disk_detach >/dev/null || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$stamp"
  disk_detach "$PERF_DIR/clean.log" opus-saver --yes
}

x_opus_saver_main() {
  local yes=0 act=""
  while [ $# -gt 0 ]; do
    case "$1" in
      on|off|status) act="$1" ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      *) die_usage "Usage: deploys opus-saver [--yes] [--json] | on|off|status" ;;
    esac
    shift
  done
  [ -n "$act" ] || [ "$yes" != 1 ] || [ "${json:-0}" != 1 ] || die_usage "--json only lists and does nothing: use --yes without --json."
  case "$act" in
    on) dsess_conf_set opusSaver true || return 1
        echo "While the week's usage runs ahead, idle Opus sessions are asked to use Sonnet, by the perf agent." ;;
    off) dsess_conf_set opusSaver false || return 1
        opussaver_save "$(opussaver_load | jq -c '.since = null')"
        echo "Sessions are no longer asked to change their model. Those already on Sonnet stay there." ;;
    status) if [ "${json:-0}" = 1 ]; then opussaver_status_json
        else opussaver_status_json | jq -r '(if .on then "on" else "off" end)
          + (if .since then " · saving since \(.since | strflocaltime("%Y-%m-%d %H:%M")), \(.asked) asked, \(.switched) on Sonnet" else "" end)
          + " · week \(.week // "?") %, elapsed \(.elapsed // "?") %"'; fi ;;
    "") if [ "${json:-0}" = 1 ]; then local out; out="$(opussaver_run 0)"
          opussaver_status_json | jq -c --arg l "$out" '. + {would: [$l | split("\n")[] | select(startswith("  would ask")) | sub("^  would ask[^:]*: "; "")]}'
        elif [ "$yes" = 1 ] && ! opussaver_on; then echo "opus-saver is off (deploys opus-saver on)."
        else opussaver_run "$yes"; fi ;;
  esac
}
