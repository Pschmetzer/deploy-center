# shellcheck shell=bash
# lib/speedfocus.sh — `deploys speed focus`: make room on the Mac for the speed mode. Sourced by lib/x-speed.sh.
#
#   deploys speed focus on [--yes]        quits the Claude desktop app (its Code sessions end with it) and every other
#                                         Claude Code session on this Mac, plus the apps of focus.apps, so the speed mode
#                                         runs without its load brake; once the backlog is worked off, all of it starts again.
#                                         Without --yes it only says what it would close.
#   deploys speed focus off               starts again now what focus closed (and turns speed off if focus turned it on)
#   deploys speed focus status [--json]
#   deploys speed focus apps <A,B,...>    the apps to quit, by name (default: Claude). Kept in speed.json, never in the repo.
#
# How: `focus on` only records the wish (speed-state.json .focus) and turns speed on; the closing runs in the speed job
# (launchd, `speed tick`), not in the caller: called from a Claude session, the command would end its own parent halfway.
# Closing, gently: Code sessions that are busy get up to focus.graceSeconds (180) to finish their turn; then each app is
# asked to quit (AppleScript quit by bundle id; SIGTERM to its main process when that is refused), never killed. A Claude
# Code session not inside the desktop app (a terminal) gets TERM (KILL only if it is surely the same process); its
# transcript stays, and `claude --resume <id>` in its folder continues it (listed when focus ends). Deploy Center, the
# speed job and its workers are never touched.
# Again: when the backlog is 0, or two rounds in a row that were not held by the brake brought nothing (what is left is
# stuck: conflicts, refusals), or on `focus off` / `speed off`, the apps that were closed are opened again (open -b) and
# speed goes back to off if focus turned it on. The same after 30 minutes in which every round ended with an error
# (gh signed out, a repo that cannot be read): the message names the error. No time limit otherwise.
# Tests: DEPLOYS_SPEED_FOCUS_APPS_DIR (where apps are looked up, instead of /Applications and ~/Applications),
# DEPLOYS_SPEED_FOCUS_GRACE and DEPLOYS_SPEED_FOCUS_WAIT (seconds), stand-in osascript, open and launchctl on PATH;
# sessions via DEPLOYS_LOCAL_SESSIONS_DIR.

# The session helpers (lsess_snapshot, lsess_end, lsess_start, lsess_same_start).
# shellcheck source=lib/localsessions.sh
declare -F lsess_end >/dev/null || . "${BASH_SOURCE[0]%/*}/localsessions.sh"

speed_fsay() { echo "speed focus: $*"; declare -F speed_jlog >/dev/null && speed_jlog focus "$*"; return 0; }
speed_conf_raw() { { cat "$(speed_file)" 2>/dev/null || echo '{}'; } | jq -c 'if type == "object" then . else {} end' 2>/dev/null || echo '{}'; }
sf_conf() { speed_conf_raw | jq -c '(.focus // {}) | {apps: (.apps | if type == "array" and length > 0 then map(tostring) else ["Claude"] end),
    cli: (.cli != false), graceSeconds: (.graceSeconds | if type == "number" and . >= 0 then floor else 180 end)}'; }
sf_state() { speed_state | jq -c '.focus // {}'; }
sf_put() { speed_put --argjson f "$(sf_state | jq -c "$@")" '.focus = $f'; }
sf_wanted() { [ "$(sf_state | jq -r '.wanted // false')" = true ]; }

# sf_app_path <name>: the .app of that name (the folders of DEPLOYS_SPEED_FOCUS_APPS_DIR, else /Applications, ~/Applications).
sf_app_path() {
  local d
  for d in ${DEPLOYS_SPEED_FOCUS_APPS_DIR:-/Applications "$HOME/Applications"}; do
    [ -d "$d/$1.app" ] && { echo "$d/$1.app"; return 0; }
  done
  return 1
}
sf_plist_key() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
# "is running" is answered by the system; it neither launches the app nor needs the Automation permission.
sf_running() { [ "$(with_timeout 10 osascript -e "application id \"$1\" is running" 2>/dev/null)" = true ]; }
# sf_main_pids <app path> <executable>: the app's main process (not its helpers).
sf_main_pids() { pgrep -f "^$1/Contents/MacOS/$2( |\$)" 2>/dev/null; }
# sf_quit <bundle id> <path> <exe>: asks the app to quit and waits up to a minute. 0 gone, 1 still running.
sf_quit() {
  local i=0 p
  with_timeout 30 osascript -e "tell application id \"$1\" to quit" >/dev/null 2>&1 || {
    # Automation refused (or no answer): the same request as a signal; Electron and AppKit apps quit cleanly on TERM.
    for p in $(sf_main_pids "$2" "$3"); do kill -TERM "$p" 2>/dev/null || true; done; }
  while sf_running "$1"; do [ "$i" -lt "${DEPLOYS_SPEED_FOCUS_WAIT:-60}" ] || return 1; sleep 1; i=$((i + 1)); done
  return 0
}

# sf_plan: what focus would close now: {apps: [{name, bundleId, path, exe, found, running}], cli, sessions: {desktop, other, busy}}.
sf_plan() {
  local conf apps="[]" name path bid exe snap run
  conf="$(sf_conf)"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    path="$(sf_app_path "$name")" || { apps="$(jq -c --arg n "$name" '. + [{name: $n, found: false, running: false}]' <<<"$apps")"; continue; }
    bid="$(sf_plist_key "$path" CFBundleIdentifier)"; exe="$(sf_plist_key "$path" CFBundleExecutable)"
    [ -n "$bid" ] || continue
    case "$bid" in *[Dd]eploy[Cc]enter*) continue ;; esac   # never Deploy Center itself
    run=false; sf_running "$bid" && run=true
    apps="$(jq -c --arg n "$name" --arg b "$bid" --arg p "$path" --arg e "$exe" --argjson r "$run" \
      '. + [{name: $n, bundleId: $b, path: $p, exe: $e, found: true, running: $r}]' <<<"$apps")"
  done < <(jq -r '.apps[]' <<<"$conf")
  snap="$(lsess_snapshot 2>/dev/null)" || snap='{"sessions":[]}'
  jq -nc --argjson a "$apps" --argjson s "$snap" --argjson c "$conf" '{apps: $a, cli: $c.cli, graceSeconds: $c.graceSeconds,
    sessions: {desktop: ([$s.sessions[]? | select(.entrypoint == "claude-desktop")] | length),
               other: ([$s.sessions[]? | select(.entrypoint != "claude-desktop")] | length),
               busy: ([$s.sessions[]? | select(.state == "busy")] | length)}}'
}

# sf_close: run by the speed job. Waits for busy sessions (grace), quits the apps, ends the other sessions; records all.
sf_close() {
  local conf grace t0=$SECONDS busy plan a bid path exe name ended="[]" snap s pid start
  conf="$(sf_conf)"; grace="${DEPLOYS_SPEED_FOCUS_GRACE:-$(jq -r .graceSeconds <<<"$conf")}"
  sf_put --argjson now "$(speed_now)" '.phase = "closing" | .closingSince = $now'
  while :; do
    # Without the session list every session would look idle: nothing is closed, the next round tries again.
    busy="$(lsess_snapshot 2>/dev/null | jq -e '[.sessions[]? | select(.state == "busy")] | length' 2>/dev/null)" ||
      { speed_fsay "the Claude Code sessions could not be read; nothing is closed for now."; return 0; }
    [ "$busy" -gt 0 ] && [ $((SECONDS - t0)) -lt "$grace" ] || break
    sf_put --argjson b "$busy" '.waitingFor = $b'
    sf_wanted || return 0   # focus off meanwhile
    sleep 15
  done
  sf_wanted || return 0
  plan="$(sf_plan)"
  speed_fsay "closing $(jq -r '[.apps[] | select(.running == true) | .name] | join(", ") | if . == "" then "no apps" else . end' <<<"$plan"), $(jq -r '.sessions.desktop + .sessions.other' <<<"$plan") Claude Code sessions"
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    bid="$(jq -r .bundleId <<<"$a")"; path="$(jq -r .path <<<"$a")"; exe="$(jq -r .exe <<<"$a")"; name="$(jq -r .name <<<"$a")"
    sf_wanted || break   # focus off meanwhile: close nothing more
    # Each app goes into the state as soon as it is closed, so focus off halfway still opens it again.
    if sf_quit "$bid" "$path" "$exe"; then sf_put --argjson a "$a" '.closed = ((.closed // []) + [$a | {kind: "app", name, bundleId, path, closed: true}])'
    else sf_put --argjson a "$a" '.closed = ((.closed // []) + [$a | {kind: "app", name, bundleId, path, closed: false}])'
         speed_fsay "$name did not quit within a minute; left running."; fi
    sf_wanted || sf_reopen_late "$a"
  done < <(jq -c '.apps[] | select(.running == true)' <<<"$plan")
  sf_wanted || return 0
  # What is left: Claude Code sessions outside the apps (a terminal), unless focus.cli is off.
  if jq -e .cli <<<"$conf" >/dev/null; then
    snap="$(lsess_snapshot 2>/dev/null)" || snap='{"sessions":[]}'
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      pid="$(jq -r .pid <<<"$s")"; start="$(lsess_start "$pid")"
      [ -n "$start" ] || continue
      lsess_end "$pid" lsess_same_start "$pid" "$start" || true
      ended="$(jq -c --argjson s "$s" '. + [$s | {kind: "cli", pid, sessionId, cwd, title}]' <<<"$ended")"
    done < <(jq -c '.sessions[]? | select(.entrypoint != "claude-desktop")' <<<"$snap")
  fi
  sf_put --argjson now "$(speed_now)" --argjson e "$ended" --argjson p "$plan" '
    .phase = "closed" | .closedAt = $now | .closed = ((.closed // []) + $e) | .idleRounds = 0 | del(.waitingFor)
    | .endedSessions = (($p.sessions.desktop // 0) + ($e | length))'
}

# sf_reopen_late <app json>: focus was turned off while this app was being closed: open it again right away.
sf_reopen_late() { open -g -b "$(jq -r .bundleId <<<"$1")" >/dev/null 2>&1 || open -g "$(jq -r .path <<<"$1")" >/dev/null 2>&1 || true; }

# sf_restore <reason>: opens again what was closed, gives speed back its earlier state, notes it. Safe to call anywhere.
sf_restore() {
  local f reopened="[]" a resume sync=""
  f="$(sf_state)"
  [ "$(jq -r '.wanted // false' <<<"$f")" = true ] || return 0
  sf_put '.wanted = false'
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    if open -g -b "$(jq -r .bundleId <<<"$a")" >/dev/null 2>&1 || open -g "$(jq -r .path <<<"$a")" >/dev/null 2>&1; then
      reopened="$(jq -c --arg n "$(jq -r .name <<<"$a")" '. + [$n]' <<<"$reopened")"
    fi
  done < <(jq -c '.closed[]? | select(.kind == "app" and .closed == true)' <<<"$f")
  resume="$(jq -c '[.closed[]? | select(.kind == "cli") | {title, cwd, command: "cd \(.cwd | @sh) && claude --resume \(.sessionId)"}]' <<<"$f")"
  if [ "$(jq -r '.speedWasOn == false' <<<"$f")" = true ] && speed_conf | jq -e .on >/dev/null; then
    speed_conf | jq '.on = false | .since = null' | speed_save; sync=1
  fi
  speed_put --argjson now "$(speed_now)" --arg r "$1" --argjson o "$reopened" --argjson res "$resume" --argjson f "$f" '
    .focus = {wanted: false, last: {since: ($f.since // null), closedAt: ($f.closedAt // null), at: $now, reason: $r,
              reopened: $o, resume: $res, endedSessions: ($f.endedSessions // 0)}}'
  af_notify "Speed focus ended ($1). Started again: $(jq -r 'if length == 0 then "nothing" else join(", ") end' <<<"$reopened").$([ "$(jq length <<<"$resume")" = 0 ] || echo " Terminal sessions to resume: $(jq length <<<"$resume") (deploys speed focus status).")"
  [ -z "$sync" ] || speed_job_sync   # last: in the speed job this unloads the very job that runs it
}

# speed_focus_step: in the speed job before a round: close when focus is wanted and not done yet.
speed_focus_step() {
  sf_wanted || return 0
  [ "$(sf_state | jq -r '.phase // ""')" = closed ] || sf_close
}

# speed_focus_after: in the speed job after a round: restore when the work is done (backlog 0, or two rounds in a row
# that were not held by the brake brought nothing) or speed is no longer active. A round held by the brake never ends it:
# the load takes minutes to fall after the closing.
speed_focus_after() {
  local st out b now
  sf_wanted && [ "$(sf_state | jq -r '.phase // ""')" = closed ] || return 0
  st="$(speed_state)"; out="$(jq -r '.outcome // ""' <<<"$st")"; b="$(jq -r '.backlog // -1' <<<"$st")"
  case "$out" in
    inactive) sf_restore "speed mode off"; return 0 ;;
    error)
      now="$(speed_now)"; sf_put --argjson now "$now" '.errorSince //= $now'
      [ $((now - $(sf_state | jq -r '.errorSince | floor'))) -lt 1800 ] ||
        sf_restore "GitHub could not be read for 30 minutes: $(jq -r '.error // "unknown error"' <<<"$st")"
      return 0 ;;
  esac
  sf_put 'del(.errorSince)'
  [ "$out" != brake ] || return 0
  if [ "$b" = 0 ]; then sf_restore "backlog worked off"; return 0; fi
  case "$out" in
    worked) sf_put '.idleRounds = 0' ;;
    nothing) sf_put '.idleRounds = ((.idleRounds // 0) + 1)'
             [ "$(sf_state | jq -r '.idleRounds')" -lt 2 ] || sf_restore "nothing more to merge, $b pull requests are stuck" ;;
  esac
}

speed_focus_status_json() {
  jq -nc --argjson f "$(sf_state)" --argjson c "$(sf_conf)" '$f + {apps: $c.apps, cli: $c.cli, graceSeconds: $c.graceSeconds,
    active: ($f.wanted == true), phase: ($f.phase // null)}'
}

speed_focus_main() {
  local plan a
  case "${1:-status}" in
    on)
      plan="$(sf_plan)"
      if [ "${2:-}" != --yes ]; then
        jq -r '"Would close: " + ([.apps[] | select(.running == true) | .name] | if length == 0 then "no running app of focus.apps" else join(", ") end)
          + ", ending \(.sessions.desktop + (if .cli then .sessions.other else 0 end)) Claude Code sessions (\(.sessions.busy) busy: up to \(.graceSeconds) s to finish their turn), this one too if it runs in Claude."' <<<"$plan"
        lsess_snapshot 2>/dev/null | jq -r --argjson cli "$(jq .cli <<<"$plan")" '.sessions[]? | select($cli or .entrypoint == "claude-desktop") | "  - \(.title // .cwd // .sessionId // "session") (\(.state))"' 2>/dev/null || true
        echo "Once the speed mode has worked off the backlog, all of it starts again. Add --yes."
        return 0
      fi
      require_write "speed focus"
      if sf_wanted; then echo "Speed focus is on already ($(sf_state | jq -r '.phase // "pending"'))."; return 0; fi
      speed_put --argjson now "$(speed_now)" --argjson was "$(speed_conf | jq .on)" \
        '.focus = {wanted: true, phase: "pending", since: $now, speedWasOn: $was, closed: [], idleRounds: 0}'
      speed_conf | jq --argjson now "$(speed_now)" 'if .on then . else .on = true | .since = $now end' | speed_save
      speed_job_sync
      # The job does the closing (it outlives the Claude app); started now when it is not running already.
      if command -v launchctl >/dev/null 2>&1; then launchctl kickstart "gui/$(id -u)/$SPEED_LABEL" >/dev/null 2>&1 || true; fi
      echo "Speed focus is on: the speed job closes $(jq -r '[.apps[] | select(.running == true) | .name] | if length == 0 then "" else join(", ") + " and " end' <<<"$plan")the Claude Code sessions shortly (busy ones get up to $(jq -r .graceSeconds <<<"$plan") s), then merges without the load brake. When the backlog is worked off, all of it starts again. Back now: deploys speed focus off" ;;
    off)
      sf_wanted || { echo "Speed focus is off."; return 0; }
      sf_restore "turned off by hand"; echo "Speed focus is off; what it closed is starting again." ;;
    apps)
      [ -n "${2:-}" ] || die_usage "deploys speed focus apps <name,name,...> (app names as in /Applications, e.g. Claude)"
      a="$(printf '%s' "$2" | jq -Rc 'split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))')"
      [ "$(jq length <<<"$a")" -gt 0 ] || die_usage "deploys speed focus apps <name,name,...>"
      speed_conf_raw | jq --argjson a "$a" '.focus = ((.focus // {}) + {apps: $a})' | speed_save
      echo "speed focus quits: $(jq -r 'join(", ")' <<<"$a")." ;;
    status|--json)
      if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ] || [ "${2:-}" = --json ]; then speed_focus_status_json; return 0; fi
      speed_focus_status_json | jq -r '
        def t: if . == null then "?" else strflocaltime("%H:%M") end;
        if .active then "speed focus: ON (\(.phase // "pending")) since \(.since | t)",
          (if .waitingFor then "  waiting for \(.waitingFor) busy sessions to finish their turn" else empty end),
          (if (.closed // []) | length > 0 then "  closed: \([.closed[] | if .kind == "app" then .name else "session \(.pid)" end] | join(", "))" else empty end),
          "  starts again when the backlog is 0 or nothing more can be merged; now: deploys speed focus off"
        else "speed focus: off (quits: \(.apps | join(", ")))",
          (if .last then "  last: \(.last.since | t)–\(.last.at | t), \(.last.reason); started again: \(.last.reopened | if length == 0 then "nothing" else join(", ") end)",
            (.last.resume[]? | "  resume: \(.command)") else empty end) end' ;;
    *) die_usage "deploys speed focus on [--yes] | off | status [--json] | apps <name,...>" ;;
  esac
}
