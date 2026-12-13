# shellcheck shell=bash
# lib/diskhistory.sh — the free-space history of `deploys disk` (lib/disk.sh): the perf agent's tick records the free
# space at most once an hour, and `deploys disk history [--json]` shows it with the trend and the days until full.
# Sourced by deploys right after lib/disk.sh (uses DISK_DIR, disk_now, disk_free_kb, disk_gb).
#
#   deploys disk history reset   starts again (the old file stays as history.jsonl.bak)
#   <config>/disk/history.jsonl   one {"time":<epoch>,"freeKB":<n>} per line, at most one an hour, 90 days kept

disk_history_file() { printf '%s' "$DISK_DIR/history.jsonl"; }

# Appends the free space when the last point is an hour old or older; drops points older than 90 days.
disk_history_record() {
  local f now last kb
  f="$(disk_history_file)"; now="$(disk_now)"
  last=0; [ ! -s "$f" ] || last="$(tail -n 1 "$f" | jq -r '.time // 0' 2>/dev/null || true)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 3600 ] || return 0
  kb="$(disk_free_kb)"; [[ "$kb" =~ ^[0-9]+$ ]] || return 0
  mkdir -p "$DISK_DIR"
  printf '{"time":%s,"freeKB":%s}\n' "$now" "$kb" >> "$f"
  local first; first="$(head -n 1 "$f" | jq -r '.time // 0' 2>/dev/null || true)"; [[ "$first" =~ ^[0-9]+$ ]] || first=0
  if [ $(( now - first )) -gt $(( 90 * 86400 )) ]; then
    if jq -c --argjson cut $(( now - 90 * 86400 )) 'select((.time // 0) >= $cut)' "$f" > "$f.new" 2>/dev/null; then mv -f "$f.new" "$f"; else rm -f "$f.new"; fi
  fi
  return 0
}

# The history as JSON: the points, GB/day over the last 7 days (the middle value of the changes between the daily
# medians, so a cleanup or one odd day does not set it; negative while the disk fills) and the days until full at that
# rate. No forecast with fewer than 3 days of data, or while more is free now than at the start of those 7 days.
disk_history_json() {
  local f; f="$(disk_history_file)"
  { cat "$f" 2>/dev/null || true; } | jq -sc --argjson now "$(disk_now)" '
    def median: sort | length as $n | if $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
    map(select(type == "object" and (.time | type) == "number" and (.freeKB | type) == "number")) | sort_by(.time) as $p |
    ($p | map(select(.time >= $now - 7 * 86400))) as $w |
    ($w | group_by(.time / 86400 | floor) | map({day:(.[0].time / 86400 | floor), kb:(map(.freeKB) | median)})) as $d |
    (if ($d | length) >= 3 then [range(1; $d | length) as $i | ($d[$i].kb - $d[$i - 1].kb) / ($d[$i].day - $d[$i - 1].day)] | median else null end) as $slope |
    (if $slope == null then null else ($slope / 1048576 * 10 | round / 10) end) as $gbd |
    {points: $p, freeKB: (if ($p | length) > 0 then $p[-1].freeKB else null end), gbPerDay: $gbd,
     daysUntilFull: (if $slope != null and $slope < 0 and $w[-1].freeKB <= $w[0].freeKB then ($w[-1].freeKB / (-$slope) | floor) else null end)}'
}

# Starts the history again (a wrong forecast): the old points are kept as history.jsonl.bak.
disk_history_reset() {
  local f; f="$(disk_history_file)"
  [ -s "$f" ] || { echo "No history yet, nothing to reset."; return 0; }
  mv -f "$f" "$f.bak" || die "Could not move $f"
  rm -f "$DISK_DIR/last-full-warn"
  echo "History started again. The old points are in $f.bak."
}

disk_history_main() {
  local a
  if [ "${1:-}" = reset ]; then
    for a in "${@:2}"; do case "$a" in --json) ;; *) die "Usage: deploys disk history reset" ;; esac; done
    disk_history_reset; return
  fi
  for a in "$@"; do case "$a" in --json) ;; *) die "Usage: deploys disk history [--json] | disk history reset" ;; esac; done
  if [ "${json:-0}" = 1 ]; then disk_history_json; return 0; fi
  disk_history_json | jq -r '
    def gb: . / 1048576 * 10 | round / 10 | tostring | if test("\\.") then . else . + ".0" end;
    if (.points | length) == 0 then "No history yet: the perf agent records the free space once an hour (deploys perf install --yes)."
    else
      "Free now: \(.freeKB | gb) GB (\(.points | length) points since \(.points[0].time | strftime("%Y-%m-%d")))",
      (if .gbPerDay == null then "Last 7 days: not enough points yet for a trend."
       else "Last 7 days: \(if .gbPerDay > 0 then "+" else "" end)\(.gbPerDay) GB/day" end),
      (if .daysUntilFull != null then "Full in about \(.daysUntilFull) days at this rate."
       elif .gbPerDay != null then "Not filling up." else empty end),
      "Per day (last point):",
      (.points | group_by(.time / 86400 | floor) | .[-14:][] | .[-1] | "  \(.time | strftime("%Y-%m-%d"))  \(.freeKB | gb) GB")
    end'
}

disk_de() {  # whether texts go in German: the locale, else the app's own language, else the Mac's
  case "${LC_ALL:-${LANG:-}}" in de*) return 0 ;; en*|C|C.*|POSIX) return 1 ;; esac
  # The app's choice (its settings, app/Tool.swift): the first entry of AppleLanguages, only there when chosen.
  case "$(defaults read app.deploycenter.mac AppleLanguages 2>/dev/null | tr -d ' ",()\n' || true)" in de*) return 0 ;; en*) return 1 ;; esac
  case "$(defaults read -g AppleLocale 2>/dev/null || true)" in de*) return 0 ;; esac
  return 1
}

# From the tick: a notification when the disk is full in fewer than 7 days at the current rate, at most once a day.
disk_history_warn() {
  local now last days
  now="$(disk_now)"; last="$(cat "$DISK_DIR/last-full-warn" 2>/dev/null || echo 0)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 86400 ] || return 0
  days="$(disk_history_json | jq -r '.daysUntilFull // empty' 2>/dev/null || true)"
  [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -lt 7 ] || return 0
  echo "$now" > "$DISK_DIR/last-full-warn"
  declare -F perf_notify >/dev/null || return 0
  if disk_de; then perf_notify "Speicher bald voll" "Voll in etwa $days Tagen, jetzt $(disk_gb "$(disk_free_kb)") GB frei. Deploy Center → Speicher freigeben."
  else perf_notify "Disk full soon" "Full in about $days days, $(disk_gb "$(disk_free_kb)") GB free now. Deploy Center → Free space."; fi
}
