# shellcheck shell=bash
# lib/x-memhog.sh — `deploys memhog`: single processes that hold a lot of memory, and one notification for each.
#
#   deploys memhog [--mb <MB>] [--json]   processes over the limit ("memAlertMB" in perf.json, default 6144; 0 = off)
#
# The perf agent looks every 5 minutes and notifies once a day per process. Nothing is stopped.
# Tests set DEPLOYS_MEMHOG_PS (a file with "pid rss-KB command" lines) and DEPLOYS_PERF_NOTIFY_CMD.
# Sourced by deploys; uses die_usage, json, perf_conf, perf_notify, perf_log, PERF_DIR.
# x-command: memhog | processes that hold a lot of memory | deploys memhog [--mb <MB>] [--json]

memhog_limit() {
  local mb; mb="$(perf_conf | jq -r '.memAlertMB // 6144 | floor' 2>/dev/null)" || mb=6144
  [[ "$mb" =~ ^[0-9]+$ ]] || mb=6144
  echo "$mb"
}

# "<pid>\t<MB>\t<name>" of every process over <MB>, biggest first. kernel_task is left out: nothing to do about it.
memhog_list() {  # memhog_list <MB>
  { if [ -n "${DEPLOYS_MEMHOG_PS:-}" ]; then cat "$DEPLOYS_MEMHOG_PS"; else ps -axo pid=,rss=,comm=; fi; } 2>/dev/null |
    awk -v min="$1" '$2 / 1024 >= min { n = $0; sub(/^[ \t]*[0-9]+[ \t]+[0-9]+[ \t]+/, "", n); sub(/.*\//, "", n)
      if (n != "kernel_task") printf "%d\t%d\t%s\n", $1, $2 / 1024, n }' | sort -t "$(printf '\t')" -k2,2nr
}

memhog_tick() {
  local mb now stamp state pid size name
  mb="$(memhog_limit)"; [ "$mb" -gt 0 ] || return 0
  now="$(date +%s)"; stamp="$(cat "$PERF_DIR/memhog.stamp" 2>/dev/null)" || stamp=0; [[ "$stamp" =~ ^[0-9]+$ ]] || stamp=0
  [ $(( now - stamp )) -ge 300 ] || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$PERF_DIR/memhog.stamp"
  # "<pid> <name>\t<when>": told once a day; entries older than that are dropped.
  state="$(awk -F'\t' -v t="$(( now - 86400 ))" '$2 > t' "$PERF_DIR/memhog.seen" 2>/dev/null)" || state=""
  while IFS=$'\t' read -r pid size name; do
    [ -n "$pid" ] || continue
    ! printf '%s\n' "$state" | awk -F'\t' -v k="$pid $name" '$1 == k { f = 1 } END { exit !f }' || continue
    if declare -F disk_de >/dev/null && disk_de; then
      perf_notify "$name belegt $(( size / 1024 )) GB" "Prozess $pid. Beenden oder neu starten gibt den Speicher frei.$(! declare -F loginitems_hint >/dev/null || loginitems_hint "$pid")"
    else perf_notify "$name holds $(( size / 1024 )) GB" "Process $pid. Quit or restart it to free the memory.$(! declare -F loginitems_hint >/dev/null || loginitems_hint "$pid")"; fi
    perf_log "memhog: $name ($pid) holds $size MB"
    state="$state"$'\n'"$pid $name"$'\t'"$now"
  done < <(memhog_list "$mb")
  printf '%s\n' "$state" | awk 'NF' > "$PERF_DIR/memhog.seen"
}

x_memhog_main() {
  local mb=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --mb) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ $(( 10#$2 )) -ge 1 ] || die_usage "--mb needs a number of MB"; mb=$(( 10#$2 )); shift 2 ;;
      --json) json=1; shift ;;
      *) die_usage "Usage: deploys memhog [--mb <MB>] [--json]" ;;
    esac
  done
  [ -n "$mb" ] || mb="$(memhog_limit)"; [ "$mb" -gt 0 ] || mb=6144
  if [ "${json:-0}" = 1 ]; then
    memhog_list "$mb" | jq -Rn --argjson mb "$mb" '{limitMB: $mb, processes: [inputs | split("\t") | {pid: (.[0] | tonumber), mb: (.[1] | tonumber), name: .[2]}]}'
  else
    local out; out="$(memhog_list "$mb")"
    [ -n "$out" ] || { echo "No process holds $mb MB or more."; return 0; }
    awk -F'\t' '{ printf "  %6.1f GB  %-7s %s\n", $2 / 1024, $1, $3 }' <<<"$out"
  fi
}
