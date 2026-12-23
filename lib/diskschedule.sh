# shellcheck shell=bash
# lib/diskschedule.sh — `deploys disk schedule on|off|status` (lib/disk.sh): the perf agent's automatic `disk free`, and
# the daily run (autoAll) with when it last ran. Moved out of lib/disk.sh to keep it under its line ceiling
# (scripts/check-size.sh); sourced by deploys right after it.

disk_schedule() {
  local sub="${1:-status}" yes=0 min=""; shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1; shift ;;
      --min-free) [[ "${2:-}" =~ ^[0-9]+$ ]] || die_usage "--min-free needs a number of GB"; min="$2"; shift 2 ;;
      *) die "Usage: deploys disk schedule on|off|status [--min-free 100] [--yes]" ;;
    esac
  done
  [ -n "$min" ] || min="$(disk_cfg .minFreeGB)"; [ -n "$min" ] || min=100
  local f="$CONFIG_DIR/disk.json" agent="no"
  [ -f "$(job_plist "${PERF_LABEL:-app.deploycenter.perf}" 2>/dev/null)" ] && agent="yes"
  case "$sub" in
    on)
      [ "$yes" = 1 ] || { echo "disk schedule on lets the perf agent run \`deploys disk free --yes\` when less than $min GB are free (at most every 6 hours). Add --yes."; return 0; }
      disk_cfg_set --argjson m "$min" '.auto = true | .minFreeGB = $m | del(.autoByAll)' || return 1
      echo "On: when less than $min GB are free, the perf agent frees what comes back by itself (checked every 10 minutes, at most every 6 hours)."
      [ "$agent" = yes ] || echo "The perf agent is not installed, so nothing runs yet: deploys perf install --yes" ;;
    off)
      [ ! -f "$f" ] || disk_cfg_set '.auto = false | del(.autoByAll)' || return 1
      echo "Off: disk space is freed only by hand (deploys disk free --yes)." ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        jq -nc --argjson on "$([ "$(disk_cfg .auto)" = true ] && echo true || echo false)" --argjson min "$min" --argjson agent "$([ "$agent" = yes ] && echo true || echo false)" \
          --arg l "$(cat "$DISK_DIR/last-free" 2>/dev/null || true)" '{on:$on, minFreeGB:$min, agent:$agent, lastRunAt:($l | tonumber? // null)}'; return
      fi
      if [ "$(disk_cfg .auto)" = true ]; then
        echo "on: below $min GB free, perf agent $([ "$agent" = yes ] && echo installed || echo "NOT installed (deploys perf install --yes)")$([ -f "$DISK_DIR/last-free" ] && echo ", last run $(date -r "$(cat "$DISK_DIR/last-free")" '+%Y-%m-%d %H:%M' 2>/dev/null)")"
      else echo "off"; fi
      local la; la="$(cat "$DISK_DIR/last-auto" 2>/dev/null || true)"; [[ "$la" =~ ^[0-9]+$ ]] || la=""
      [ -z "$la" ] || la="$(jq -rn --argjson t "$la" '$t | strflocaltime("%Y-%m-%d %H:%M")' 2>/dev/null || true)"
      if [ "$(disk_cfg .autoAll)" = true ]; then echo "daily run (auto-all): on, $([ -n "$la" ] && echo "last ran $la" || echo "has not run yet")"
      else echo "daily run (auto-all): off (deploys disk auto-all on)$([ -z "$la" ] || echo ", last automatic run $la")"; fi ;;
    *) die "Usage: deploys disk schedule on|off|status [--min-free 100] [--yes]" ;;
  esac
}

# The notification after an automatic `disk free`: how much came back and the three biggest steps that ran (their
# sizes are the estimates from before).
disk_freed_notify() {  # disk_freed_notify <freed KB> <free KB> <steps tsv> <results "id ok|failed" lines>
  local top l
  top="$(printf '%s\n' "$3" | awk 'NF' | sort -t $'\t' -k2,2nr | while IFS=$'\t' read -r id kb _; do
      if printf '%s\n' "$4" | grep -qx "$id ok" && [ "${kb:-0}" -gt 0 ]; then echo "$id $(disk_gb "$kb") GB"; fi; done | awk 'NR<=3' | paste -sd ',' - | sed 's/,/, /g')" || top=""
  if declare -F disk_de >/dev/null && disk_de; then
    l="$(disk_gb "$1") GB frei geworden, jetzt $(disk_gb "$2") GB frei.${top:+ Am meisten: $top.}"; perf_notify "Speicher freigeräumt" "$l"
  else
    l="$(disk_gb "$1") GB freed, $(disk_gb "$2") GB free now.${top:+ Most: $top.}"; perf_notify "Disk space freed" "$l"
  fi
}

# Rewrites disk.json with a jq filter, under a lock: a click in the app and a command at once would lose one change.
disk_cfg_set() {  # disk_cfg_set <jq args>...
  local f="$CONFIG_DIR/disk.json" rc=0
  mkdir -p "$CONFIG_DIR" || return 1
  ! declare -F file_lock >/dev/null || file_lock "$f" || true
  [ -f "$f" ] || echo '{}' > "$f"
  jq "$@" "$f" > "$f.new.$$" && mv -f "$f.new.$$" "$f" || { rc=1; rm -f "$f.new.$$"; }
  ! declare -F file_unlock >/dev/null || file_unlock "$f"
  return "$rc"
}

declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"

# Every disk command that deletes or moves holds the lock `disk free` holds, so two runs never work on the same folders.
disk_locked() (  # disk_locked <function> <args>...
  mkdir -p "$DISK_DIR"
  # With the holder's pid: a lock left behind by kill -9 or a restart is taken over.
  job_lock "$DISK_DIR/lock" || { echo "Another disk command runs already (remove $DISK_DIR/lock if it does not)." >&2; exit 1; }
  trap 'job_unlock "$DISK_DIR/lock"' EXIT
  trap 'exit 130' INT TERM HUP
  ( "$@" )  # its own shell: a die or a trap inside never keeps the lock
)

# free.log over 1 MB is kept once as free.log.1; report files a stopped run left behind go after a day.
disk_log_trim() {
  local f="$DISK_DIR/free.log"
  [ -z "$(find "$f" -maxdepth 0 -size +1024k 2>/dev/null)" ] || mv -f "$f" "$f.1"
  find "$DISK_DIR" -maxdepth 1 -type f -name 'report.json.[0-9]*' -mtime +0 -exec rm -f -- {} + 2>/dev/null
  return 0
}
