# shellcheck shell=bash
# lib/x-pgidle.sh — `deploys pg-idle`: local Postgres servers that nobody used for a while are stopped (fast shutdown;
# the data stays). Test databases started by Claude sessions otherwise run for days.
#
#   deploys pg-idle [--yes] [--json]   the servers and how long nobody was connected; --yes stops the idle ones
#   deploys pg-idle on|off|status      do it by itself, every 5 minutes from the perf agent
#                                      ("postgres": {"autoStop": true, "idleMin": 60} in perf.json)
#
# "Used" is seen at each look: a client connected, work in the session scratchpad the data folder lies in, a data
# folder inside the folder of a live Claude session, or a live session whose commands named it. A server seen for the first time counts as used. Never touched:
# servers of Homebrew, Postgres.app and the system (their data folders are not throwaway ones).
# Sourced by deploys; uses die_usage, journal_add, lib/perf.sh and lib/perfdocker.sh (perf_session_cwds).
# x-command: pg-idle | local Postgres servers nobody uses: list or stop them | deploys pg-idle [--yes] | on|off|status

pgidle_on() { [ "$(perf_conf | jq -r '.postgres.autoStop // false')" = true ]; }
pgidle_minutes() { local m; m="$(perf_conf | jq -r '.postgres.idleMin // empty')"; [[ "$m" =~ ^[1-9][0-9]*$ ]] || m=60; echo "$m"; }

# One line per server: pid <TAB> clients <TAB> data folder.
pgidle_servers() {
  local ps pid n dir
  ps="$(perf_src ps-pg ps -axo pid=,ppid=,command=)" || return 0
  awk '{ pid = $1; pp = $2; c = $0; sub(/^[ ]*[0-9]+[ ]+[0-9]+[ ]+/, "", c)
         if (c ~ /^postgres: .*(\[local\]|\([0-9]+\))/) clients[pp]++
         else if (c ~ /^([^ ]*\/)?(postgres|postmaster) .*-D /) master[pid] = 1 }
       END { for (p in master) print p, clients[p] + 0 }' <<<"$ps" | while read -r pid n; do
    dir="$(perf_src "pgcwd-$pid" lsof -a -d cwd -p "$pid" -Fn | sed -n 's/^n//p' | head -n 1)"   # postgres works in its data folder
    [ -n "$dir" ] || continue
    case "$dir" in /opt/homebrew/*|/usr/local/*|/var/lib/*|/Library/*|"$HOME"/Library/*) continue ;; esac
    printf '%s\t%s\t%s\n' "$pid" "$n" "$dir"
  done
}

# The data folder lies in a session scratchpad with a file changed lately (outside the data folder itself), or inside
# the folder of a live session.
pgidle_session_uses() {  # pgidle_session_uses <data folder> <minutes> <session folders>
  local dir="$1" root="" c
  case "$dir" in */scratchpad/*) root="${dir%%/scratchpad/*}/scratchpad" ;; esac
  # Out of time counts as "changed lately": the server keeps running.
  if [ -n "$root" ] && disk_found "$root" -path "$dir" -prune -o -type f -mmin "-$2"; then return 0; fi
  while IFS= read -r c; do
    case "$c" in ""|/|"$HOME") continue ;; esac
    case "$dir" in "$c"/*) return 0 ;; esac
  done <<<"$3"
  return 1
}

# A live Claude Code session ran a command that names the server's scratchpad or data folder: it is that session's
# database. Looked at only for a server about to be stopped (transcripts are big).
pgidle_owned() {  # pgidle_owned <data folder>
  local dir="$1" key f sid pid t
  case "$dir" in
    */s/*/scratchpad/*) key="${dir%%/scratchpad/*}"; key="s/${key##*/s/}/" ;;
    "$HOME"/*) key="${dir#"$HOME"/}" ;;
    *) key="${dir#/private}" ;;
  esac
  key="$(printf '%s' "$key" | sed 's/[][\\.*^$+?(){}|]/\\&/g')"
  for f in "$HOME"/.claude/sessions/*.json "$CONFIG_DIR"/claude-profiles/*/sessions/*.json; do
    [ -f "$f" ] || continue
    pid="$(jq -r '.pid // empty' "$f" 2>/dev/null)"; sid="$(jq -r '.sessionId // empty' "$f" 2>/dev/null)"
    [[ "$pid" =~ ^[0-9]+$ && "$sid" =~ ^[A-Za-z0-9-]+$ ]] && kill -0 "$pid" 2>/dev/null || continue
    for t in "${f%/sessions/*}"/projects/*/"$sid".jsonl; do
      [ -f "$t" ] || continue
      # Only the commands it ran: a session that merely listed all servers does not own them.
      ! grep -qE "\"command\":\"([^\"\\\\]|\\\\.)*$key" "$t" || return 0
    done
  done
  return 1
}

# The command that starts it again as it ran (postmaster.opts holds its options).
pgidle_restart() {  # pgidle_restart <data folder>
  local opts=""
  [ ! -f "$1/postmaster.opts" ] || opts="$(head -n 1 "$1/postmaster.opts" | sed 's/^[^"]*//; s/"-D" "[^"]*" *//')"
  printf "pg_ctl -D '%s'%s start" "$1" "${opts:+ -o '$opts'}"
}

pgidle_run() {  # pgidle_run <yes 0|1>
  local min now state new cwds pid n dir last idle rows="" out='[]' stopped=0
  min="$(pgidle_minutes)"; now="$(perf_now)"; mkdir -p "$PERF_DIR"
  state="$(jq -c 'if type == "object" then . else {} end' "$PERF_DIR/pgidle.json" 2>/dev/null)" || state=""
  [ -n "$state" ] || state='{}'
  cwds="$(! declare -F perf_session_cwds >/dev/null || perf_session_cwds)"
  new='{}'
  while IFS=$'\t' read -r pid n dir; do
    [ -n "$pid" ] || continue
    last="$(jq -r --arg d "$dir" '.[$d] // empty' <<<"$state")"
    [[ "$last" =~ ^[0-9]+$ ]] || last="$now"
    if [ "$n" -gt 0 ] || pgidle_session_uses "$dir" "$min" "$cwds"; then last="$now"; fi
    if [ $(( now - last )) -ge $(( min * 60 )) ] && pgidle_owned "$dir"; then last="$now"; fi
    idle=$(( (now - last) / 60 ))
    new="$(jq -c --arg d "$dir" --argjson t "$last" '.[$d] = $t' <<<"$new")"
    out="$(jq -c --argjson p "$pid" --argjson n "$n" --arg d "$dir" --argjson i "$idle" '. + [{pid: $p, clients: $n, dataDir: $d, idleMin: $i}]' <<<"$out")"
    [ "$idle" -ge "$min" ] || continue
    rows="$rows$pid	$idle	$dir
"
  done < <(pgidle_servers)
  printf '%s\n' "$new" > "$PERF_DIR/pgidle.json"
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson s "$out" --argjson m "$min" '{idleMin: $m, servers: $s}'
  elif [ "$out" = '[]' ]; then echo "No local Postgres server to look after."
  else jq -r '.[] | "  \(.clients) client(s), unused \(.idleMin) min  \(.dataDir)"' <<<"$out"; fi
  [ "$1" = 1 ] || return 0
  while IFS=$'\t' read -r pid idle dir; do
    [ -n "$pid" ] || continue
    # SIGINT is Postgres's fast shutdown: clients are closed, everything is written, nothing is lost.
    [ -n "${DEPLOYS_PERF_FIXTURE:-}" ] || kill -INT "$pid" 2>/dev/null || continue
    stopped=$((stopped + 1))
    perf_log "postgres: stopped, unused $idle min: $dir (start again: $(pgidle_restart "$dir"))"
    journal_add local "$(basename "$dir")" shed "Stopped a Postgres server unused for $idle min. $(pgidle_restart "$dir") runs it again" 2>/dev/null || true
    [ "${json:-0}" = 1 ] || echo "  stopped: $dir"
  done <<<"$rows"
  [ "$stopped" != 0 ] || return 0
  if declare -F disk_de >/dev/null && disk_de; then perf_notify "Postgres gestoppt" "$stopped Server nach $min Min. ohne Nutzung gestoppt; die Daten bleiben."
  else perf_notify "Postgres stopped" "$stopped server$([ "$stopped" = 1 ] || echo s) unused for $min min stopped; the data stays."; fi
}

# From perf tick, every 5 minutes.
pgidle_tick() {
  pgidle_on || return 0
  local now; now="$(perf_now)"
  [ $(( now - $(perf_stamp pgidle.stamp) )) -ge 300 ] || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$PERF_DIR/pgidle.stamp"
  json=0 pgidle_run 1 >/dev/null
}

pgidle_set() {  # pgidle_set <true|false>
  local cur='{}'
  json_keep "$PERF_CONF"
  [ ! -s "$PERF_CONF" ] || cur="$(cat "$PERF_CONF")"
  jq --argjson v "$1" '.postgres = ((.postgres // {}) + {autoStop: $v})' <<<"$cur" | atomic_write "$PERF_CONF"
}

x_pg_idle_main() {
  local yes=0 act=""
  declare -F perf_conf >/dev/null || die "pg-idle needs lib/perf.sh next to deploys."
  while [ $# -gt 0 ]; do
    case "$1" in
      on|off|status) act="$1" ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      *) die_usage "Usage: deploys pg-idle [--yes] | on|off|status" ;;
    esac
    shift
  done
  case "$act" in
    on) pgidle_set true && echo "Local Postgres servers unused for $(pgidle_minutes) min are stopped by the perf agent." ;;
    off) pgidle_set false && echo "Postgres servers are no longer stopped by themselves." ;;
    status) on_json pgidle_on || if pgidle_on; then echo on; else echo off; fi ;;
    "") pgidle_run "$yes" ;;
  esac
}
