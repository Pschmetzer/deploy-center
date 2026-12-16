# shellcheck shell=bash
# lib/x-idle-archive.sh — `deploys idle-archive`: Claude desktop sessions that only wait, ended and queued for
# archiving. Each holds a few hundred MB while it waits; a click in the Claude app resumes it.
#
#   deploys idle-archive [--yes] [--minutes 60] [--json]   the sessions that would go (a list without --yes)
#   deploys idle-archive on|off|status                     do it by itself, every 5 minutes from the perf agent
#                                                          ("idleArchive" and "idleArchiveMin" in desktop-sessions.json)
#
# Taken: a session whose process runs, idle for the minutes, no turn running, nobody asked (no question or needs_action),
# not pinned, not stopped by a limit, no background command under it, and no open pull request with conflicts or changes
# requested (asked from GitHub; unknown keeps it). Ending the process is what `desktop-sessions close` does. The Claude
# app's files are never written: the session goes into the archive queue (lib/desktopsessions.sh), which a session
# archives with `deploys desktop-sessions archive --prompt`.
# Sourced by deploys; uses die, die_usage, journal_add, json and lib/desktopsessions.sh.
# x-command: idle-archive | sessions that only wait: end them and queue them for archiving | deploys idle-archive [--yes] [--minutes 60] | on|off|status

idlearch_minutes() { local m; m="$(jq -r '.idleArchiveMin // empty' "$DSESS_CONF" 2>/dev/null)"; [[ "$m" =~ ^[1-9][0-9]*$ ]] || m=60; echo "$m"; }
idlearch_on() { [ "$(jq -r '.idleArchive // false' "$DSESS_CONF" 2>/dev/null)" = true ]; }

# A shell under the session's process: a background command still runs there (ending the session would kill it).
# Not one: Claude Code's git watcher wrappers (`exec 3<&0; "$@" & watcher=…` around `git for-each-ref`; they can hang
# for hours), and, with <minutes>, a shell that has run that long and whose processes used under a second of CPU.
# DEPLOYS_IDLEARCH_PS lines: `pid ppid command…` or `pid ppid time etime command…`.
idlearch_working() {  # idlearch_working <pid> [minutes]
  local ps
  if [ -n "${DEPLOYS_IDLEARCH_PS:-}" ]; then ps="$(cat "$DEPLOYS_IDLEARCH_PS")"; else ps="$(ps -axww -o pid=,ppid=,time=,etime=,args= 2>/dev/null)" || return 0; fi
  awk -v root="$1" -v min="${2:-0}" '
    function secs(v,   d, n, t, s, i) { d = 0; if (v ~ /-/) { d = substr(v, 1, index(v, "-") - 1); v = substr(v, index(v, "-") + 1) }
      n = split(v, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
    { p[$1] = $2; if ($3 ~ /^[0-9][0-9:.-]*$/ && $4 ~ /^[0-9][0-9:-]*$/) { cpu[$1] = secs($3); age[$1] = secs($4); c = $5 } else c = $3
      sub(/.*\//, "", c); sub(/^-/, "", c); if (c ~ /^(bash|zsh|sh)$/) sh[$1] = 1
      if (index($0, "exec 3<&0; \"$@\" & watcher=")) watch[$1] = 1 }
    END {
      for (i in p) { x = i; for (n = 0; n < 30 && x in p; n++) { total[x] += cpu[i]; x = p[x] } }
      for (i in sh) {
        if (min > 0 && (i in age) && age[i] >= min * 60 && total[i] < 1) continue
        x = i; under = 0; skip = 0
        for (n = 0; n < 30 && x in p; n++) { if (x in watch) skip = 1; x = p[x]; if (x == root) { under = 1; break } }
        if (under && !skip) exit 0
      }
      exit 1 }' <<<"$ps"
}

# True when an open pull request of the session needs work, or GitHub cannot say.
idlearch_pr_busy() {  # idlearch_pr_busy <session JSON>
  local url out
  while IFS= read -r url; do
    [ -n "$url" ] && [ "$url" != null ] || return 0
    out="$("${DEPLOYS_IDLEARCH_GH:-gh}" pr view "$url" --json mergeable,reviewDecision 2>/dev/null)" || return 0
    jq -e '.mergeable == "MERGEABLE" and .reviewDecision != "CHANGES_REQUESTED"' >/dev/null 2>&1 <<<"$out" || return 0
  done < <(jq -r '.prs[] | select(.state == "OPEN") | .url // ""' <<<"$1")
  return 1
}

# One JSON object per session to take.
idlearch_list() {  # idlearch_list <snapshot> <minutes>
  local row pid
  while IFS= read -r row; do
    pid="$(jq -r '.pids[0]' <<<"$row")"
    ! idlearch_working "$pid" "$2" || continue
    ! idlearch_pr_busy "$row" || continue
    printf '%s\n' "$row"
  done < <(jq -c --argjson min "$2" '.accounts[] | .label as $a | .id as $aid | .sessions[]
    | select((.pids | length) == 1 and (.busy | not) and (.waiting | not) and (.pinned | not) and (.state | IN("open", "idle", "review", "done", "blocked"))
             and .idleMin != null and .idleMin >= $min) | . + {accountLabel: $a, accountId: $aid}' <<<"$1")
}

idlearch_run() {  # idlearch_run <yes 0|1> <minutes>
  local yes="$1" snap rows n=0 row pid sid title q now
  snap="$(dsess_snapshot)" || return 1
  rows="$(idlearch_list "$snap" "$2")"
  now="$(dsess_now)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    pid="$(jq -r '.pids[0]' <<<"$row")"; sid="$(jq -r .id <<<"$row")"
    title="$(jq -r 'if (.title // "") == "" then .folder else .title end | gsub("[\\x00-\\x1f\\x7f\"\\\\]"; " ") | .[0:80]' <<<"$row")"
    if [ "$yes" != 1 ]; then echo "  would end: $title (idle $(jq -r .idleMin <<<"$row") min)"; n=$((n + 1)); continue; fi
    # Checked again right before the signal: still that session's own process, and nothing started under it.
    if ! dsess_alive "$pid" || ! dsess_live | jq -e --argjson p "$pid" --arg h "$sid" 'any(.[]; .pid == $p and .host == $h and .status != "busy")' >/dev/null 2>&1; then continue; fi
    ! idlearch_working "$pid" "$2" || continue
    if [ -z "${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ]; then lsess_end "$pid" dsess_same "$pid" "$sid" "$(lsess_start "$pid")" || continue; fi
    q="$(dsess_queue_read)"
    jq -c --argjson e "$(jq -c --argjson now "$now" '{id, title, account: .accountLabel, accountId, queuedAt: $now, why: "idle"}' <<<"$row")" \
      'map(select(.id != $e.id)) + [$e]' <<<"$q" | dsess_queue_write
    journal_add claude "$title" ended "Idle session ended and queued for archiving (resume it in the Claude app)" 2>/dev/null || true
    echo "  ended: $title"; n=$((n + 1))
  done <<<"$rows"
  [ "$yes" != 1 ] || [ "$n" = 0 ] || dsess_notify "$n waiting Claude session(s) ended to free memory; resume any with a click. Archive them: deploys desktop-sessions archive --prompt"
  [ "$n" -gt 0 ] || echo "No session waits for $2 minutes or more."
}

# From perf tick, every 5 minutes, in the background (it asks GitHub).
idlearch_tick() {
  idlearch_on || return 0
  local stamp="$PERF_DIR/idlearch.stamp" now last
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 300 ] || return 0
  declare -F disk_detach >/dev/null || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$stamp"
  disk_detach "$PERF_DIR/clean.log" idle-archive --yes
}

x_idle_archive_main() {
  local yes=0 min="" act=""
  while [ $# -gt 0 ]; do
    case "$1" in
      on|off|status) act="$1"; shift ;;
      --yes) yes=1; shift ;;
      --minutes) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || die_usage "--minutes needs a number"; min="$2"; shift 2 ;;
      --json) json=1; shift ;;
      *) die_usage "Usage: deploys idle-archive [--yes] [--minutes 60] | on|off|status" ;;
    esac
  done
  case "$act" in
    on) [ -z "$min" ] || dsess_conf_set idleArchiveMin "$min" || return 1
        dsess_conf_set idleArchive true || return 1
        echo "Sessions that wait $(idlearch_minutes) minutes are ended and queued for archiving, by the perf agent." ;;
    off) dsess_conf_set idleArchive false && echo "Waiting sessions are left alone." ;;
    status) if idlearch_on; then echo "on ($(idlearch_minutes) min)"; else echo off; fi ;;
    "") [ -n "$min" ] || min="$(idlearch_minutes)"
        if [ "${json:-0}" = 1 ]; then idlearch_list "$(dsess_snapshot)" "$min" | jq -sc '{sessions: [.[] | {id, title, idleMin, account: .accountLabel}]}'; return 0; fi
        idlearch_run "$yes" "$min" ;;
  esac
}
