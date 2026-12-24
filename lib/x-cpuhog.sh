# shellcheck shell=bash
# lib/x-cpuhog.sh — `deploys cpuhog`: processes that keep about a whole core busy for a long time (a renderer stuck in
# a loop), one notification for each, and how many deploys runs are going on.
#
#   deploys cpuhog [--json]   the processes hot for "cpuAlertMin" (15) minutes at "cpuAlertPct" (90) % of a core
#                             or more (perf.json; cpuAlertPct 0 = off)
#
# The perf agent looks every 5 minutes: the CPU time each process used since the last look, so a short burst does not
# count. `deploys perf status` lists them. Nothing is stopped. Only this user's processes.
# Tests set DEPLOYS_PERF_FIXTURE (ps-cpu: "pid cputime command" lines) and DEPLOYS_PERF_NOTIFY_CMD.
# Sourced by deploys; uses die_usage, json, perf_conf, perf_src, perf_now, perf_stamp, perf_notify, perf_log, PERF_DIR.
# x-command: cpuhog | processes that keep a core busy for a long time | deploys cpuhog [--json]

cpuhog_num() { local v; v="$(perf_conf | jq -r --arg k "$1" '.[$k] // empty | floor' 2>/dev/null)"; [[ "$v" =~ ^[0-9]+$ ]] || v="$2"; echo "$v"; }

# One look. State, a line per process: pid, CPU seconds, when seen, hot since (0 = not hot), told (0/1), name.
cpuhog_sample() {
  local now pct f="$PERF_DIR/cpuhog.tsv" ps
  pct="$(cpuhog_num cpuAlertPct 90)"; [ "$pct" -gt 0 ] || return 0
  now="$(perf_now)"; mkdir -p "$PERF_DIR"; [ -f "$f" ] || : > "$f"
  ps="$(perf_src ps-cpu ps -U "$(id -u)" -o pid=,time=,args=)" || return 0
  awk -v now="$now" -v pct="$pct" -v OFS='\t' '
    function secs(t,   d, n, a, i, s) { d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
      n = split(t, a, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + a[i]; return s + d * 86400 }
    # The app it belongs to (the outermost .app), with the kind of a helper; else the program.
    function name(c,   n, k) {
      if (match(c, /\/[^\/]*\.app\//)) { n = substr(c, RSTART + 1, RLENGTH - 6)
        if (match(c, /--type=[a-z-]+/)) n = n " (" substr(c, RSTART + 7, RLENGTH - 7) ")" }
      else { n = c; sub(/ .*/, "", n); sub(/.*\//, "", n) }
      gsub(/[\t\\"]/, "", n); return substr(n, 1, 60) }
    FILENAME != "-" { split($0, p, "\t"); cpu[p[1]] = p[2]; at[p[1]] = p[3]; since[p[1]] = p[4]; told[p[1]] = p[5]; was[p[1]] = p[6]; next }
    { pid = $1; t = secs($2); c = $0; sub(/^[ ]*[0-9]+[ ]+[^ ]+[ ]+/, "", c); n = name(c); s = 0; k = 0
      # The same number with another program or less CPU time is a new process.
      if (pid in cpu && was[pid] == n && t >= cpu[pid] && now > at[pid]) {
        if (now - at[pid] < 60) { print pid, cpu[pid], at[pid], since[pid], told[pid], n; next }
        if ((t - cpu[pid]) * 100 >= pct * (now - at[pid])) { s = since[pid] ? since[pid] : at[pid]; k = told[pid] } }
      print pid, t, now, s, k, n }' "$f" - <<<"$ps" > "$f.$$" && mv -f "$f.$$" "$f"
}

# [{pid, name, min, pct?}] of the processes hot long enough.
cpuhog_json() {
  local now min f="$PERF_DIR/cpuhog.tsv"
  now="$(perf_now)"; min="$(cpuhog_num cpuAlertMin 15)"
  [ -f "$f" ] || { echo '[]'; return 0; }
  awk -F'\t' -v now="$now" -v min="$min" '$4 > 0 && now - $4 >= min * 60 && now - $3 <= 900' "$f" \
    | jq -Rnc --argjson now "$now" '[inputs | split("\t") | {pid: (.[0] | tonumber), name: .[5], min: (($now - (.[3] | tonumber)) / 60 | floor)}] | sort_by(-.min)'
}

# {runs, processes} of deploys: a run is a deploys process whose parent is none (its subshells do not count).
cpuhog_agents() {
  perf_src ps-agents ps -axo pid=,ppid=,args= | awk '
    $3 ~ /bash$/ && $0 ~ /\/deploys( |$)/ { d[$1] = 1; pp[$1] = $2 }
    END { for (p in d) { n++; if (!(pp[p] in d)) r++ } printf "{\"runs\":%d,\"processes\":%d}\n", r, n }'
}

cpuhog_tick() {
  local now pid name min
  now="$(perf_now)"; [ $(( now - $(perf_stamp cpuhog.stamp) )) -ge 300 ] || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$PERF_DIR/cpuhog.stamp"
  cpuhog_sample || return 0
  while IFS=$'\t' read -r pid min name; do
    [ -n "$pid" ] || continue
    ! awk -F'\t' -v p="$pid" '$1 == p && $5 == 1 { f = 1 } END { exit !f }' "$PERF_DIR/cpuhog.tsv" || continue
    if declare -F disk_de >/dev/null && disk_de; then
      perf_notify "$name lastet seit $min Min. einen Kern aus" "Prozess $pid. Neu laden oder beenden, falls er hängt.$(! declare -F loginitems_hint >/dev/null || loginitems_hint "$pid")"
    else perf_notify "$name keeps a core busy" "For $min min (process $pid). Reload or quit it if it is stuck.$(! declare -F loginitems_hint >/dev/null || loginitems_hint "$pid")"; fi
    perf_log "cpuhog: $name ($pid) has used a core for $min min"
    awk -F'\t' -v OFS='\t' -v p="$pid" '$1 == p { $5 = 1 } { print }' "$PERF_DIR/cpuhog.tsv" > "$PERF_DIR/cpuhog.tsv.$$" && mv -f "$PERF_DIR/cpuhog.tsv.$$" "$PERF_DIR/cpuhog.tsv"
  done < <(cpuhog_json | jq -r '.[] | [.pid, .min, .name] | @tsv')
}

x_cpuhog_main() {
  declare -F perf_conf >/dev/null || die "cpuhog needs lib/perf.sh next to deploys."
  while [ $# -gt 0 ]; do
    case "$1" in --json) json=1; shift ;; *) die_usage "Usage: deploys cpuhog [--json]" ;; esac
  done
  local out; out="$(cpuhog_json)"
  if [ "${json:-0}" = 1 ]; then jq -c '{processes: .}' <<<"$out"
  elif [ "$out" = '[]' ]; then echo "No process has kept a core busy for long (the perf agent looks every 5 minutes)."
  else jq -r '.[] | "  \(.min) min  pid \(.pid)  \(.name)"' <<<"$out"; fi
}
