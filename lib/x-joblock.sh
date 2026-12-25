# shellcheck shell=bash
# lib/x-joblock.sh — one run of a job at a time (the prs pass, scheduled tasks, autoship, the nightly check).
# The lock is a folder with the holder's process id in it. It is free again when that process is gone, however long
# the run took, so a long check is never taken over and a killed run never blocks the next one.
#   job_lock <dir>     0 when this process holds it now, 1 when a running one does
#   job_locked <dir>   0 when a running process holds it
#   job_unlock <dir>   gives it back, only when it is this process's

# A folder without a pid is one being made (or left by an older version): held for JOB_LOCK_NEW seconds. A lock not
# touched for JOB_LOCK_MAX seconds goes even with a living pid: after a restart the number can be another program's.
JOB_LOCK_NEW=60
JOB_LOCK_MAX=86400
declare -F pid_alive >/dev/null || pid_alive() { kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }
job_lock_age() { local m; m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || return 1; echo $(( $(date +%s) - m )); }
job_locked() {  # job_locked <dir>
  local pid age
  [ -d "$1" ] || return 1
  age="$(job_lock_age "$1")" || return 1
  [ "$age" -lt "$JOB_LOCK_MAX" ] || return 1
  pid="$(cat "$1/pid" 2>/dev/null || true)"
  case "$pid" in ''|*[!0-9]*) [ "$age" -lt "$JOB_LOCK_NEW" ] ;; *) pid_alive "$pid" ;; esac
}
job_lock() {  # job_lock <dir>
  local d="$1" old was
  if ! mkdir "$d" 2>/dev/null; then
    job_locked "$d" && return 1
    # Moved away first: one of two processes that judged it stale wins. If what was moved is not what was judged
    # (another process took the lock in between), it is given back.
    was="$(cat "$d/pid" 2>/dev/null || true)"; old="$d.stale.$$"
    mv "$d" "$old" 2>/dev/null || return 1
    if [ "$(cat "$old/pid" 2>/dev/null || true)" != "$was" ]; then
      [ -e "$d" ] || mv "$old" "$d" 2>/dev/null || true
      rm -rf "$old"; return 1
    fi
    rm -rf "$old"; mkdir "$d" 2>/dev/null || return 1
  fi
  # The pid file is made with O_EXCL (noclobber): Rust coreutils can answer two mkdirs at once with success,
  # and then only one of them gets the file.
  # JOB_LOCK_PID: the holder when that is not this shell ($$ stays the parent's pid in a background subshell).
  ( set -C; echo "${JOB_LOCK_PID:-$$}" > "$d/pid" ) 2>/dev/null || return 1
}
# job_lock_wait <dir> <seconds>: job_lock, tried again every tenth of a second (every second after the first ten seconds, so a long
# wait is no busy loop) for at most <seconds>; 0 when this process holds the lock, 1 when the time is over. One place for the
# waits that scan, autofix and night queue each counted for themselves.
job_lock_wait() {
  local d="$1" max="${2:-30}" t0 step=0.1; t0="$(date +%s)"
  while ! job_lock "$d"; do
    [ $(( $(date +%s) - t0 )) -lt "$max" ] || return 1
    [ $(( $(date +%s) - t0 )) -lt 10 ] || step=1
    sleep "$step"
  done
}
job_unlock() {  # job_unlock <dir>
  [ "$(cat "$1/pid" 2>/dev/null || true)" = "${JOB_LOCK_PID:-$$}" ] || return 0
  rm -f "$1/pid"; rmdir "$1" 2>/dev/null || true
}
