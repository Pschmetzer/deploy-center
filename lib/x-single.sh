# shellcheck shell=bash
# lib/x-single.sh — one run of each scheduled agent at a time, and none that hangs for ever. Sourced by deploys (after
# x-joblock.sh); at the end it looks at the command line. A command in the table below runs under limit_run, so after
# its time the whole tree gets TERM, then KILL. With a lock name, a start while one runs is skipped, never queued.
# The shell replaces itself (exec), so its process id in the lock stays that of the run. DEPLOYS_SINGLE=0 turns it off.

# single_plan <args…>: "<seconds> <lock name or ->", nothing for a command that is left alone.
single_plan() {
  local yes=""; case " $* " in *" --yes "*) yes=1 ;; esac
  case "${1:-} ${2:-}" in
    "changed "*)      echo "600 -" ;;                      # read by the app: several at once are fine, a hung one is not
    "repos rescue")   case " $* " in *" --auto "*) [ -z "$yes" ] || echo "3600 rescue" ;; esac ;;
    "idle-archive "*) [ -z "$yes" ] || echo "900 idle-archive" ;;
    "cloud-move "*)   [ -z "$yes" ] || echo "900 cloud-move" ;;
    "opus-saver "*)   [ -z "$yes" ] || echo "900 opus-saver" ;;
    "perf tick")      if [ "${3:-}" = --upkeep ]; then echo "3600 perf-upkeep"; else echo "900 perf-tick"; fi ;;
    "disk --refresh")  [ $# -ne 2 ] || echo "3600 disk-refresh" ;;  # the perf tick's daily report: it can outlast its 10 minutes
    "dispatch tick")  echo "900 dispatch" ;;
    "tasks tick")     echo "3600 tasks" ;;
    "speed tick")     echo "7200 speed" ;;
    "prs run")        [ -z "$yes" ] || echo "10800 prs" ;;
    "autofix ")       [ $# -ne 1 ] || echo "21600 autofix" ;;
    "night-queue run") [ -z "$yes" ] || echo "21600 night-queue" ;;
    "nightly run")    echo "21600 nightly" ;;
    "prs claude")     case " $* " in *" auto run "*) echo "3600 prs-claude" ;; esac ;;
  esac
  return 0
}

single_guard() {
  local plan secs name d age
  [ "${DEPLOYS_SINGLE:-1}" != 0 ] && [ -n "${SELF:-}" ] && command -v perl >/dev/null 2>&1 || return 0
  plan="$(single_plan "$@")"; [ -n "$plan" ] || return 0
  secs="${DEPLOYS_SINGLE_LIMIT:-${plan%% *}}"; name="${plan#* }"
  # This is the run itself, started below. Its own children (a tick that starts other agents) are guarded again.
  if [ "${DEPLOYS_SINGLE_KEY:-}" = "${plan#* }:$*" ]; then
    unset DEPLOYS_SINGLE_KEY LIMIT_EXEC
    # It has its limit. A second start under the one of job_limited (lib/diskbound.sh) met its own lock and was skipped.
    export DEPLOYS_BG_LIMITED=1; return 0
  fi
  if [ "$name" != - ]; then
    d="$CONFIG_DIR/locks/agent-$name"; mkdir -p "$CONFIG_DIR/locks" 2>/dev/null || return 0
    # Older than its time limit: the holder is gone and its number may belong to another program by now.
    age="$(job_lock_age "$d")" && [ "$age" -gt $((secs + 300)) ] && rm -rf "$d"
    if ! job_lock "$d"; then
      echo "deploys: $name runs already; this start is skipped." >&2
      [ "${DEPLOYS_CALLER:-}" != app ] || exit 1   # a click in the app must not look done
      exit 0
    fi
  fi
  export DEPLOYS_SINGLE_KEY="$name:$*"
  LIMIT_EXEC='exec' limit_run "$secs" "stopped after $secs s (hung)" /bin/bash "$SELF" "$@"
  exit $?
}
single_guard "$@"
