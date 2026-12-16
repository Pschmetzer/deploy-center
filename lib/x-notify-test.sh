# shellcheck shell=bash
# lib/x-notify-test.sh — `deploys notify-test`: one test message through the notification paths, so you know before a
# real one is needed whether they work.
#
#   deploys notify-test [--json]
#
# The desktop notification (macOS osascript, Linux notify-send; skipped with DEPLOYS_NOTIFY=0) and your own command
# (DEPLOYS_NOTIFY_CMD: the message on its stdin and in $DEPLOYS_MESSAGE) each get "Deploy Center: test message". For the
# command it shows the exit code and how long it took (20 seconds at most, as for a real message). Starts nothing, changes
# no file. Exit 1 when your command fails or does not answer in time. Sourced by deploys; uses desktop_notify,
# with_timeout, die_usage, json.
# x-command: notify-test | sends one test message through the desktop notification and DEPLOYS_NOTIFY_CMD and shows the exit code and the time | deploys notify-test [--json]

x_notify_test_main() {
  local m="Deploy Center: test message" via="none" rc=0 t0 secs cmd="${DEPLOYS_NOTIFY_CMD:-}" dsent=false
  while [ "$#" -gt 0 ]; do
    case "$1" in --json) json=1 ;; *) die_usage "Usage: deploys notify-test [--json]" ;; esac
    shift
  done
  if command -v osascript >/dev/null 2>&1; then via=osascript
  elif command -v notify-send >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ -z "$cmd" ]; then via=notify-send; fi
  if [ "${DEPLOYS_NOTIFY:-1}" = 1 ] && [ "$via" != none ]; then desktop_notify "$m"; dsent=true; fi
  t0="$(date +%s)"; secs=0
  if [ -n "$cmd" ]; then
    printf '%s\n' "$m" | DEPLOYS_MESSAGE="$m" with_timeout 20 bash -c "$cmd" >/dev/null 2>&1 || rc=$?
    secs=$(( $(date +%s) - t0 ))
  fi
  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg via "$via" --argjson sent "$dsent" --argjson set "$([ -n "$cmd" ] && echo true || echo false)" --argjson rc "$rc" --argjson s "$secs" \
      '{desktop:{via:$via, sent:$sent}, command:{set:$set, exit:(if $set then $rc else null end), seconds:(if $set then $s else null end), timedOut:(if $set then $rc == 124 else false end)}}'
  else
    if [ "$dsent" = true ]; then echo "Desktop notification: sent through $via."
    elif [ "${DEPLOYS_NOTIFY:-1}" != 1 ]; then echo "Desktop notification: off (DEPLOYS_NOTIFY=0)."
    else echo "Desktop notification: no way here (osascript on a Mac, notify-send on Linux with a desktop session)."; fi
    if [ -z "$cmd" ]; then echo "DEPLOYS_NOTIFY_CMD: not set."
    elif [ "$rc" = 0 ]; then echo "DEPLOYS_NOTIFY_CMD: exit 0 after ${secs}s."
    elif [ "$rc" = 124 ]; then echo "DEPLOYS_NOTIFY_CMD: no answer in 20 s (stopped)."
    else echo "DEPLOYS_NOTIFY_CMD: exit $rc after ${secs}s."; fi
  fi
  [ -z "$cmd" ] || [ "$rc" = 0 ] || return 1
}
