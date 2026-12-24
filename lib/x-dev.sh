# shellcheck shell=bash
# lib/x-dev.sh — `deploys dev`: run a project's dev server in one of its worktrees on a free port, and stop it again.
#
#   deploys dev start <project> [<folder>] [--port <n>] [--json]   folder: a worktree (default: the current one, else "path")
#   deploys dev list [--json]
#   deploys dev stop [<folder>|<project>|--all]                    default: what runs in the current folder
#
# The command comes only from your own ~/.config/deploys/test-logins-config.json, never from a file in the repository:
#   {"<project>": {"run": "npm run dev -- --port {port}", "path": "~/Code/shop"}}
# It runs with bash -c in the folder, in a process group of its own, with PORT set and {port} replaced. stop ends only
# what start started: a record holds pid and start time, so a reused pid is left alone. With "path", only a folder of that
# checkout's repository is taken. Records and logs: ~/.config/deploys/dev/.
# Uses CONFIG_DIR, die, die_usage, atomic_write, af_mask, json.
# x-command: dev | run a project's dev server in a worktree on a free port, and stop what it started | deploys dev start <project> [<folder>] | list | stop [<folder>|<project>|--all]

x_dev_dir() { printf '%s' "$CONFIG_DIR/dev"; }
x_dev_started() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null; }
x_dev_common() { local c; c="$(git -C "$1" rev-parse --git-common-dir 2>/dev/null)" && cd "$1" && cd "$c" && pwd -P; }
x_dev_listening() { lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }
# The ports the process group listens on.
x_dev_ports() { lsof -nP -a -g "$1" -iTCP -sTCP:LISTEN -Fn 2>/dev/null | sed -n 's/^n.*:\([0-9][0-9]*\)$/\1/p' | sort -un || true; }

# <record>: the pids that are still what this record started. While the leader is the same process, its whole group;
# without it (the number may belong to someone else by now), only group members whose folder is inside the worktree.
x_dev_pids() {
  local pid started dir p g cwd
  pid="$(jq -r .pid <<<"$1")"; started="$(jq -r .started <<<"$1")"; dir="$(jq -r .dir <<<"$1")"
  case "$pid" in ""|*[!0-9]*) return 0 ;; esac
  [ "$pid" -gt 1 ] || return 0
  if [ -n "$started" ] && [ "$(x_dev_started "$pid")" = "$started" ]; then
    ps -axo pid=,pgid=,stat= | awk -v g="$pid" '$2 == g && $3 !~ /^Z/ { print $1 }'; return 0
  fi
  [ -z "$(x_dev_started "$pid")" ] || return 0   # the leader's number is another process now
  while read -r p g; do
    [ "$g" = "$pid" ] || continue
    cwd="$(lsof -a -p "$p" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')" || cwd=""
    case "$cwd/" in "$dir"/*) echo "$p" ;; esac
  done < <(ps -axo pid=,pgid=)
}

# One record per line, as JSON; records of what no longer runs are removed with their log.
x_dev_records() {
  local f r
  for f in "$(x_dev_dir)"/*.json; do
    [ -f "$f" ] || continue
    r="$(jq -c 'select(type == "object" and (.pid | type) == "number" and (.dir | type) == "string")' "$f" 2>/dev/null)" || r=""
    [ -n "$r" ] || continue
    if [ -n "$(x_dev_pids "$r")" ]; then printf '%s\n' "$r"; else rm -f "$f" "$(jq -r '.log // empty' <<<"$r")"; fi
  done
}

x_dev_end() {  # <record>: TERM, up to 5 s, then KILL; 1 when something of it still runs
  local pids i
  pids="$(x_dev_pids "$1")"
  [ -z "$pids" ] || kill -TERM $pids 2>/dev/null || true
  for i in 1 2 3 4 5 6 7 8 9 10; do
    pids="$(x_dev_pids "$1")"; [ -n "$pids" ] || return 0
    sleep 0.5
  done
  kill -KILL $pids 2>/dev/null || true
  sleep 0.5
  [ -z "$(x_dev_pids "$1")" ]
}

x_dev_start() {
  local usage="Usage: deploys dev start <project> [<folder>] [--port <n>] [--json]"
  local p="" dir="" port="" conf cmd own cur log pid rec have i got=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --port) port="${2:-}"; [[ "$port" =~ ^[0-9]{2,5}$ ]] || die_usage "$usage"; shift ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$dir" ]; then dir="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  command -v lsof >/dev/null 2>&1 || die "dev needs lsof"
  conf="$CONFIG_DIR/test-logins-config.json"
  cmd="$(jq -r --arg p "$p" '.[$p].run? | strings' "$conf" 2>/dev/null)" || cmd=""
  [ -n "$cmd" ] || die "No command for $p. Put it into your own $conf: {\"$p\": {\"run\": \"npm run dev\", \"path\": \"~/Code/$p\"}}"
  own="$(jq -r --arg p "$p" '.[$p].path? | strings' "$conf" 2>/dev/null)" || own=""; own="${own/#\~/$HOME}"
  [ -z "$own" ] || [ -d "$own" ] || die "The \"path\" of $p is not a folder: $own"
  if [ -z "$dir" ]; then
    cur="$(git rev-parse --show-toplevel 2>/dev/null)" || cur=""
    if [ -z "$own" ]; then dir="$cur"
    elif [ -n "$cur" ] && [ "$(x_dev_common "$cur")" = "$(x_dev_common "$own")" ]; then dir="$cur"
    else dir="$own"; fi
  fi
  [ -n "$dir" ] || die "Name the folder: deploys dev start $p <folder>"
  dir="$(cd "$dir" 2>/dev/null && pwd -P)" || die "No such folder."
  if [ -n "$own" ] && [ "$dir" != "$(cd "$own" && pwd -P)" ]; then
    have="$(x_dev_common "$own")" || have=""
    [ -n "$have" ] && [ "$(x_dev_common "$dir")" = "$have" ] || die "$dir is not a worktree of $own."
  fi
  have="$(x_dev_records | jq -sr --arg p "$p" --arg d "$dir" '[.[] | select(.project == $p and .dir == $d)][0] // empty | "http://localhost:\(.port) (pid \(.pid))"')"
  [ -z "$have" ] || die "$p already runs in $dir: $have"
  if [ -n "$port" ]; then
    ! x_dev_listening "$port" || die "Port $port is taken."
  else
    have=" $(x_dev_records | jq -r .port | tr '\n' ' ') "
    for ((port = 3000; port < 4000; port++)); do
      case "$have" in *" $port "*) continue ;; esac
      x_dev_listening "$port" || break
    done
    [ "$port" -lt 4000 ] || die "No free port between 3000 and 3999."
  fi
  mkdir -p "$(x_dev_dir)" && chmod 700 "$(x_dev_dir)" || die "Cannot write $(x_dev_dir)."
  log="$(mktemp "$(x_dev_dir)/log.XXXXXX")" || die "Cannot write $(x_dev_dir)."
  # setsid: a process group of its own, so that stop reaches everything it starts and nothing else
  ( cd "$dir" && PORT="$port" exec perl -MPOSIX -e 'setsid() != -1 or die "setsid: $!\n"; exec "bash", "-c", $ARGV[0]; die "bash: $!\n"' "${cmd//\{port\}/$port}" ) </dev/null >"$log" 2>&1 &
  pid=$!
  rec="$(jq -nc --argjson pid "$pid" --arg s "$(x_dev_started "$pid" || true)" --arg p "$p" --arg d "$dir" --argjson port "$port" --arg l "$log" \
    '{pid: $pid, started: $s, project: $p, dir: $d, port: $port, log: $l}')"
  printf '%s\n' "$rec" | atomic_write "$(x_dev_dir)/$pid.json" || { x_dev_end "$rec"; die "Cannot write the record; stopped again."; }
  for ((i = 0; i < ${DEPLOYS_DEV_WAIT:-30} * 2; i++)); do
    got="$(x_dev_ports "$pid")"; [ -z "$got" ] || break
    [ -n "$(x_dev_pids "$rec")" ] || break
    sleep 0.5
  done
  if [ -z "$got" ] && [ -z "$(x_dev_pids "$rec")" ]; then
    echo "The command ended at once. Its last lines:" >&2
    tail -n 15 "$log" | af_mask >&2
    rm -f "$(x_dev_dir)/$pid.json" "$log"; return 1
  fi
  # the server chose another port than PORT: say (and remember) the one it listens on
  if [ -n "$got" ] && ! grep -qx "$port" <<<"$got"; then
    echo "Note: the command did not take the port $port (use PORT or {port} in it)." >&2
    port="${got%%$'\n'*}"
    rec="$(jq -c --argjson port "$port" '.port = $port' <<<"$rec")"; printf '%s\n' "$rec" | atomic_write "$(x_dev_dir)/$pid.json"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c --argjson up "$([ -n "$got" ] && echo true || echo false)" '. + {url: "http://localhost:\(.port)", listening: $up}' <<<"$rec"; return 0; fi
  if [ -n "$got" ]; then echo "$p runs in $dir: http://localhost:$port"
  else echo "$p was started in $dir but does not listen yet; expected: http://localhost:$port"; fi
  echo "Log: $log"
  echo "Stop: deploys dev stop $(printf '%q' "$dir")"
}

x_dev_stop() {
  local usage="Usage: deploys dev stop [<folder>|<project>|--all]" what="${1:-}" dir="" r n=0 bad=0 rows
  [ "$#" -le 1 ] || die_usage "$usage"
  case "$what" in
    --all) ;;
    -*) die_usage "$usage" ;;
    "") dir="$(git rev-parse --show-toplevel 2>/dev/null)" || dir="$PWD"; dir="$(cd "$dir" && pwd -P)" ;;
    *) if [ -d "$what" ]; then dir="$(cd "$what" && pwd -P)"; fi ;;
  esac
  rows="$(x_dev_records)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    [ "$what" = --all ] || jq -e --arg w "$what" --arg d "$dir" '.dir == $d or .project == $w' <<<"$r" >/dev/null || continue
    n=$((n + 1))
    if x_dev_end "$r"; then
      echo "Stopped $(jq -r '"\(.project) in \(.dir) (port \(.port))"' <<<"$r")"
      rm -f "$(x_dev_dir)/$(jq -r .pid <<<"$r").json" "$(jq -r '.log // empty' <<<"$r")"
    else echo "Could not stop $(jq -r '"\(.project) (pid \(.pid))"' <<<"$r")" >&2; bad=1; fi
  done <<<"$rows"
  [ "$n" -gt 0 ] || echo "Nothing to stop."
  return "$bad"
}

x_dev_main() {
  local sub="${1:-list}"; [ "$#" -eq 0 ] || shift
  case "$sub" in
    start) x_dev_start "$@" ;;
    stop) x_dev_stop "$@" ;;
    list|--json)
      [ "$sub" != --json ] && [ "${1:-}" != --json ] || json=1
      if [ "${json:-0}" = 1 ]; then x_dev_records | jq -sc 'map(. + {url: "http://localhost:\(.port)"})'
      else x_dev_records | jq -sr 'if length == 0 then "No dev server started by deploys dev runs." else .[] | "\(.project)  http://localhost:\(.port)  \(.dir)  (pid \(.pid))" end'; fi ;;
    *) die_usage "Usage: deploys dev start <project> [<folder>] [--port <n>] [--json] | list [--json] | stop [<folder>|<project>|--all]" ;;
  esac
}
