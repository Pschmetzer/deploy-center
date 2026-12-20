# shellcheck shell=bash
# lib/x-ports.sh — `deploys ports`: which dev server of which session listens where, and who wants the same port.
#
#   deploys ports [--json]
#
# Listening TCP ports of this user (lsof) with the folder of their process, and the ports the .claude/launch.json of
# each session folder asks for. A conflict: a wanted port is held from another folder, or two folders want it. Names a
# free port then. Reads only; nothing is stopped. Sourced by deploys; uses dsess_snapshot, die, die_usage, json.
# x-command: ports | which dev server of which session listens on which port, and conflicts | deploys ports [--json]

x_ports_main() {
  local usage="Usage: deploys ports [--json]" snap cwds listen="" want="" out line pid="" name="" port cwd d
  while [ "$#" -gt 0 ]; do
    case "$1" in --json) json=1 ;; *) die_usage "$usage" ;; esac
    shift
  done
  command -v lsof >/dev/null 2>&1 || die "ports needs lsof"
  while IFS= read -r line; do
    case "$line" in
      p*) pid="${line#p}"; cwd="" ;;
      c*) name="${line#c}" ;;
      n*) port="${line##*:}"
          [[ "$port" =~ ^[0-9]+$ && "$pid" =~ ^[0-9]+$ ]] || continue
          [ -n "$cwd" ] || cwd="$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')"
          # apps started by the system sit in / : not a dev server
          case "$cwd" in ""|/|"$HOME") continue ;; esac
          listen+="$(jq -nc --argjson p "$port" --argjson i "$pid" --arg n "$name" --arg c "$cwd" '{port: $p, pid: $i, process: $n, folder: $c}')"$'\n' ;;
    esac
  done < <(lsof -nP -iTCP -sTCP:LISTEN -Fpcn 2>/dev/null || true)
  snap="$(dsess_snapshot 2>/dev/null)" || snap='{"accounts":[]}'
  cwds="$(jq -c '[.accounts[].sessions[] | select(.cwd != null and .state != "done") | {cwd, title: (.title // "" | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80])}] | unique_by(.cwd)' <<<"$snap")"
  while IFS= read -r d; do
    [ -f "$d/.claude/launch.json" ] || continue
    want+="$(jq -c --arg c "$d" '.configurations[]? | select(.port | type == "number") | {port, folder: $c, name: (.name // "")}' "$d/.claude/launch.json" 2>/dev/null || true)"$'\n'
  done < <(jq -r '.[].cwd' <<<"$cwds")
  out="$(jq -nc --argjson s "$cwds" --argjson l "$(printf '%s' "$listen" | jq -sc 'unique_by([.port, .pid])')" --argjson w "$(printf '%s' "$want" | jq -sc .)" '
    def inside($f; $root): $f == $root or ($f | startswith($root + "/"));
    ([$l[].port] + [$w[].port]) as $taken
    | {listening: ($l | sort_by(.port) | map(. as $x | . + {session: ([$s[] | select(inside($x.folder; .cwd))] | sort_by(.cwd | length) | last | .title // null)})),
       conflicts: ([$w | group_by(.port)[] | .[0].port as $p | (map(.folder) | unique) as $folders
         | ([$l[] | select(.port == $p) | .folder as $h | select(all($folders[]; inside($h; .) | not)) | $h] | unique) as $others
         | select(($folders | length) > 1 or $others != [])
         | {port: $p, wantedBy: $folders, heldBy: $others, free: ([range($p + 1; $p + 1000) | select(. as $n | $taken | index($n) | not)] | first)}])}')" || die "Could not read the ports"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.listening | length) == 0 then "No dev server listens." else .listening[] | "\(.port)  \(.process) (pid \(.pid))  \(.session // .folder)" end,
      (.conflicts[] | "CONFLICT port \(.port): wanted by \(.wantedBy | join(", "))\(if .heldBy != [] then ", held by \(.heldBy | join(", "))" else "" end). Free: \(.free)")' <<<"$out"
  fi
}
