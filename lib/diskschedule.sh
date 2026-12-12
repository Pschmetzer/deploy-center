# shellcheck shell=bash
# lib/diskschedule.sh — `deploys disk schedule on|off|status` (lib/disk.sh): the perf agent's automatic `disk free`, and
# the daily run (autoAll) with when it last ran. Moved out of lib/disk.sh to keep it under its line ceiling
# (scripts/check-size.sh); sourced by deploys right after it.

disk_schedule() {
  local sub="${1:-status}" yes=0 min=""; shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1; shift ;;
      --min-free) [[ "${2:-}" =~ ^[0-9]+$ ]] || die "--min-free needs a number of GB"; min="$2"; shift 2 ;;
      *) die "Usage: deploys disk schedule on|off|status [--min-free 100] [--yes]" ;;
    esac
  done
  [ -n "$min" ] || min="$(disk_cfg .minFreeGB)"; [ -n "$min" ] || min=100
  local f="$CONFIG_DIR/disk.json" agent="no"
  [ -f "$(job_plist "${PERF_LABEL:-app.deploycenter.perf}" 2>/dev/null)" ] && agent="yes"
  case "$sub" in
    on)
      [ "$yes" = 1 ] || { echo "disk schedule on lets the perf agent run \`deploys disk free --yes\` when less than $min GB are free (at most every 6 hours). Add --yes."; return 0; }
      mkdir -p "$CONFIG_DIR"; [ -f "$f" ] || echo '{}' > "$f"
      jq --argjson m "$min" '.auto = true | .minFreeGB = $m | del(.autoByAll)' "$f" > "$f.new" && mv -f "$f.new" "$f"
      echo "On: when less than $min GB are free, the perf agent frees what comes back by itself (checked every 10 minutes, at most every 6 hours)."
      [ "$agent" = yes ] || echo "The perf agent is not installed, so nothing runs yet: deploys perf install --yes" ;;
    off)
      [ ! -f "$f" ] || { jq '.auto = false | del(.autoByAll)' "$f" > "$f.new" && mv -f "$f.new" "$f"; }
      echo "Off: disk space is freed only by hand (deploys disk free --yes)." ;;
    status)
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
