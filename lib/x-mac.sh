# shellcheck shell=bash
# lib/x-mac.sh — `deploys mac`: fixed actions on this Mac that the iPhone may ask for through `deploys remote` (docs/REMOTE.md).
#
#   deploys mac apps                         the apps that run now, one a line
#   deploys mac open|front|quit <app>        start an app, bring it to the front, quit it (it may ask to save first)
#   deploys mac volume|brightness <0-100>    the output volume; the display brightness (needs the `brightness` tool: brew install brightness)
#   deploys mac dnd on|off                   Do Not Disturb, through the Shortcuts named "Deploy Center DND on" and "Deploy Center DND off"
#   deploys mac awake on|off|status         keep the Mac awake (caffeinate, display may sleep) for up to 8 hours; status and off
#                                            also cover keeping awake in the Deploy Center app (it ends within 30 seconds)
#   deploys mac lock|sleep|restart|shutdown --yes   lock the screen (display off), sleep, restart, shut down
#   deploys mac clip get|set                 the clipboard (set reads stdin); at most 2000 characters
#   deploys mac folders add <label> <dir>|remove <label>|list   the folders the phone may read from and write to (none until you add one)
#   deploys mac find <name> | fileget <label/path> | fileput <label/path>   search by name, read a file up to 12 KB (base64), write a new file up to 6 KB (base64 on stdin)
#   deploys mac screenshot                   a small JPEG of the screen as base64 (needs Screen Recording)
#   deploys mac stats | kill <pid>           CPU, RAM, swap, disk, battery, top processes (JSON); ask one of your own processes to end
#   deploys mac shortcuts add|remove <name>|list; shortcut-list; shortcut-run <name>   the Shortcuts the phone may start (only those on the list)
#   deploys mac wolinfo                      the card's address and the broadcast address (JSON): the phone wakes this Mac with them
#   deploys mac stopall                      ask every Claude session to stop
#   deploys mac panic --yes                  lock, ask every Claude session to stop, switch every remote class off but read and panic
#
# Every action is one fixed command, never a shell string; the app name is a single argument. Nothing here starts a build or a deploy.
# Tests (DEPLOYS_TESTING=1 only): DEPLOYS_MAC_DRY=1 prints the command instead of running it.
# Sourced by deploys; uses die, die_usage, CONFIG_DIR.
# x-command: mac | fixed actions on this Mac (apps, volume, lock, sleep ...) that the iPhone may ask for | deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd|awake on|off|lock|sleep|restart|shutdown --yes

mac_dry() { [ "${DEPLOYS_TESTING:-}" = 1 ] && [ "${DEPLOYS_MAC_DRY:-}" = 1 ]; }
mac_run() {  # mac_run <command> [args]: one fixed command
  if mac_dry; then printf 'would run:'; printf ' %s' "$@"; echo; return 0; fi
  "$@"
}
mac_script() {  # mac_script <verb> <app>: AppleScript with the name as an argument, never inside the text
  mac_run osascript -e 'on run argv' -e "tell application (item 1 of argv) to $1" -e 'end run' "$2"
}
mac_app_ok() { [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._+\&-]{0,59}$ ]]; }
mac_pid() { echo "$CONFIG_DIR/mac-awake.pid"; }
# The caffeinate we started, if it still runs. It ends by itself (8 hours, restart) and its number can be given to
# another program, which must never be stopped or counted.
mac_awake_pid() {
  local p; p="$(cat "$(mac_pid)" 2>/dev/null)" || return 1
  case "$(ps -o comm= -p "$p" 2>/dev/null)" in caffeinate|*/caffeinate) echo "$p" ;; *) return 1 ;; esac
}
mac_awake_off() { local p; if p="$(mac_awake_pid)"; then kill "$p" 2>/dev/null || true; fi; rm -f "$(mac_pid)"; }
# The app keeps the Mac awake by itself (app/KeepAwake.swift); macOS lists it under this name.
mac_app_awake() { case "$(pmset -g assertions 2>/dev/null)" in *'"Deploy Center keeps this Mac awake"'*) return 0 ;; esac; return 1; }

mac_folders() { [ -f "$CONFIG_DIR/remote/folders" ] && cat "$CONFIG_DIR/remote/folders" || true; }
mac_shortcuts() { [ -f "$CONFIG_DIR/remote/shortcuts" ] && cat "$CONFIG_DIR/remote/shortcuts" || true; }
# mac_path <label/relative>: the real path inside a shared folder, or fail (no .. and no way out through a link)
mac_path() {
  local label="${1%%/*}" rel base full real
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]{0,59}(/[A-Za-z0-9][A-Za-z0-9\ ._-]{0,59}){0,8}$ ]] || return 1
  [ "$1" != "$label" ] && rel="${1#*/}" || rel=""
  base="$(mac_folders | awk -F= -v l="$label" '$1 == l { sub(/^[^=]*=/, ""); print; exit }')"
  [ -n "$base" ] && [ -d "$base" ] || return 1
  full="$base/$rel"
  real="$(cd "$(dirname "$full")" 2>/dev/null && pwd -P)/$(basename "$full")" || return 1
  [ ! -L "$full" ] || return 1   # a new file too: a link to nowhere would be written through
  case "$real" in "$base"/*) echo "$real" ;; *) return 1 ;; esac
}
mac_stopall() {  # asks every Claude session to stop (a message at its next step); prints how many were asked
  local id n=0
  for id in $("$SELF" control list --json 2>/dev/null | jq -r '.[].session // empty' 2>/dev/null); do
    printf 'Please stop and report.' | "$SELF" control send "$id" --stop --stdin >/dev/null 2>&1 && n=$((n + 1))
  done
  echo "$n"
}
mac_stats() {
  local cpu mem_total mem_used page swap disk batt top
  cpu="$(top -l 1 -n 0 2>/dev/null | awk '/CPU usage/ { gsub("%", ""); v = $3 + $5 } END { print v }')"
  mem_total="$(sysctl -n hw.memsize)"; page="$(sysctl -n hw.pagesize)"
  mem_used="$(vm_stat | awk -v p="$page" '/Pages active|Pages wired down|Pages occupied by compressor/ { gsub("\\.", "", $NF); s += $NF } END { print s * p }')"
  swap="$(sysctl -n vm.swapusage 2>/dev/null)"
  disk="$(df -k / | awk 'NR == 2 { print $3 * 1024 " " $4 * 1024 }')"
  batt="$(pmset -g batt 2>/dev/null | tr '\n' ' ')"
  top="$(ps -Ao pid=,pcpu=,rss=,comm= -r | awk 'NR <= 5 { n = $4; for (i = 5; i <= NF; i++) n = n " " $i; sub(".*/", "", n); printf "{\"pid\":%s,\"cpu\":%s,\"rssMB\":%d,\"name\":\"%s\"}\n", $1, $2, $3 / 1024, n }' | jq -sc .)"
  jq -n --argjson cpu "${cpu:-0}" --argjson mt "$mem_total" --argjson mu "${mem_used:-0}" --arg swap "$swap" --arg d "$disk" --arg b "$batt" --argjson top "${top:-[]}" \
    '{cpuPercent: $cpu, ramTotal: $mt, ramUsed: $mu, swap: $swap, diskUsed: ($d | split(" ")[0] | tonumber), diskFree: ($d | split(" ")[1] | tonumber), battery: $b, top: $top}'
}

x_mac_main() {
  local sub="${1:-}" usage="Usage: deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd on|off|awake on|off|status|lock|sleep|restart|shutdown --yes" arg="${2:-}" a3="${3:-}" a4="${4:-}" yes=0 x f t w data id n i
  [ "$#" = 0 ] || shift
  for x in "$@"; do [ "$x" != --yes ] || yes=1; done
  case "$sub" in
    apps) mac_run osascript -e 'tell application "System Events" to get name of every application process whose background only is false' | tr ',' '\n' | sed 's/^ *//' ;;
    open) mac_app_ok "$arg" || die_usage "The app name takes letters, digits, spaces and . _ + & -. $usage"; mac_run open -a "$arg" ;;
    front) mac_app_ok "$arg" || die_usage "$usage"; mac_script activate "$arg" ;;
    quit) mac_app_ok "$arg" || die_usage "$usage"; mac_script quit "$arg" ;;
    volume) [[ "$arg" =~ ^(100|[1-9]?[0-9])$ ]] || die_usage "$usage"; mac_run osascript -e "set volume output volume $arg" ;;
    brightness) [[ "$arg" =~ ^(100|[1-9]?[0-9])$ ]] || die_usage "$usage"
      if ! mac_dry && ! command -v brightness >/dev/null 2>&1; then die "Brightness needs the brightness tool: brew install brightness"; fi
      mac_run brightness "$(awk -v n="$arg" 'BEGIN { printf "%.2f", n / 100 }')" ;;
    dnd) [ "$arg" = on ] || [ "$arg" = off ] || die_usage "$usage"; mac_run shortcuts run "Deploy Center DND $arg" ;;
    awake)
      case "$arg" in
        on) if mac_dry; then mac_run caffeinate -i -t 28800; else
              mac_awake_off
              nohup caffeinate -i -t 28800 >/dev/null 2>&1 &
              ( umask 077; echo $! > "$(mac_pid)" ); echo "Awake for up to 8 hours."
            fi ;;
        off) mac_awake_off
             # The app reads this file every 30 seconds and ends its own session (app/KeepAwake.swift).
             ( umask 077; mkdir -p "$CONFIG_DIR"; : > "$CONFIG_DIR/mac-awake-off" )
             if mac_app_awake; then echo "Awake mode is off. The Deploy Center app ends its own within 30 seconds."; else echo "Awake mode is off."; fi ;;
        status) if mac_awake_pid >/dev/null; then echo on; elif mac_app_awake; then echo "on (Deploy Center app)"; else echo off; fi ;;
        *) die_usage "$usage" ;;
      esac ;;
    lock) mac_run pmset displaysleepnow ;;
    sleep) [ "$yes" = 1 ] || die_usage "Sleep needs --yes. $usage"; mac_run pmset sleepnow ;;
    restart) [ "$yes" = 1 ] || die_usage "Restart needs --yes. $usage"; mac_script restart "System Events" ;;
    shutdown) [ "$yes" = 1 ] || die_usage "Shutdown needs --yes. $usage"; mac_script "shut down" "System Events" ;;
    clip)
      case "$arg" in
        get) mac_run pbpaste | head -c 2000 || true ;;
        set) if mac_dry; then echo "would run: pbcopy"; cat >/dev/null; else head -c 2000 | pbcopy; echo "Copied."; fi ;;
        *) die_usage "$usage" ;;
      esac ;;
    folders)  # the folders the phone may read from and write to: deploys mac folders add <label> <dir> | remove <label> | list
      case "$arg" in
        add) [[ "$a3" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$ ]] && [ -d "$a4" ] || die_usage "Usage: deploys mac folders add <label> <folder>"
             ( umask 077; mkdir -p "$CONFIG_DIR/remote" ); { mac_folders | grep -v "^$a3=" || true; echo "$a3=$(cd "$a4" && pwd -P)"; } | atomic_write "$CONFIG_DIR/remote/folders" ;;
        remove) { mac_folders | grep -v "^$a3=" || true; } | atomic_write "$CONFIG_DIR/remote/folders" ;;
        list|"") mac_folders ;;
        *) die_usage "$usage" ;;
      esac ;;
    find)
      [[ "$arg" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]{0,59}$ ]] || die_usage "$usage"
      [ -n "$(mac_folders)" ] || die "No folder is shared with the phone. Share one: deploys mac folders add <label> <folder>"
      while IFS='=' read -r l d; do [ -n "$l" ] || continue
        if mac_dry; then echo "would run: mdfind -onlyin $d -name $arg"; else mdfind -onlyin "$d" -name "$arg" 2>/dev/null | awk 'NR <= 20' | while IFS= read -r f; do echo "$l${f#"$d"}"; done; fi
      done < <(mac_folders) ;;
    fileget)
      f="$(mac_path "$arg")" || die "That path is not in a shared folder."
      [ -f "$f" ] || die "No such file."
      [ "$(wc -c < "$f" | tr -d ' ')" -le 12288 ] || die "The file is over 12 KB: larger files do not fit through the channel."
      base64 < "$f" | tr -d '\n'; echo ;;
    fileput)
      f="$(mac_path "$arg")" || die "That path is not in a shared folder."
      [ ! -e "$f" ] || die "That file exists already; nothing is overwritten."
      data="$(head -c 8200 | tr -d '\n ')"; [[ "$data" =~ ^[A-Za-z0-9+/=]+$ ]] && [ "${#data}" -le 8000 ] || die "The data is not base64 up to 8000 characters (6 KB)."
      if mac_dry; then echo "would write $f"; else printf '%s' "$data" | base64 -D > "$f" && echo "Wrote $((${#data} * 3 / 4)) bytes."; fi ;;
    screenshot)
      t="$(mktemp -d)" || die "No temp folder."; trap 'rm -rf "$t"' RETURN
      if mac_dry; then echo "would run: screencapture -x -t jpg"; else
        screencapture -x -t jpg "$t/s.jpg" 2>/dev/null && [ -s "$t/s.jpg" ] || die "No screenshot: allow Screen Recording for Deploy Center in System Settings."
        for w in 640 480 360; do sips -Z "$w" -s formatOptions 30 "$t/s.jpg" --out "$t/o.jpg" >/dev/null 2>&1; [ "$(wc -c < "$t/o.jpg" | tr -d ' ')" -le 16000 ] && break; done
        base64 < "$t/o.jpg" | tr -d '\n'; echo
      fi ;;
    stats)
      if mac_dry; then echo "would run: top, vm_stat, df, pmset, ps"; else
        mac_stats
      fi ;;
    kill)
      [[ "$arg" =~ ^[1-9][0-9]{2,6}$ ]] || die_usage "A process id from 100 up."
      [ "$arg" != "$$" ] && [ "$(ps -o user= -p "$arg" 2>/dev/null | tr -d ' ')" = "$(id -un)" ] || die "That process is not yours or does not run."
      mac_run kill -TERM "$arg" && echo "Asked $arg to end." ;;
    shortcuts)  # the list the phone may run: deploys mac shortcuts add <name> | remove <name> | list
      case "$arg" in
        add) [[ "$a3" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]{0,59}$ ]] || die_usage "Usage: deploys mac shortcuts add <name>"
             ( umask 077; mkdir -p "$CONFIG_DIR/remote" ); { mac_shortcuts | grep -vxF "$a3" || true; echo "$a3"; } | atomic_write "$CONFIG_DIR/remote/shortcuts" ;;
        remove) { mac_shortcuts | grep -vxF "$a3" || true; } | atomic_write "$CONFIG_DIR/remote/shortcuts" ;;
        list|"") mac_shortcuts ;;
        *) die_usage "$usage" ;;
      esac ;;
    shortcut-list) mac_shortcuts ;;
    shortcut-run)
      mac_shortcuts | grep -qxF "$arg" || die "That shortcut is not on the list the phone may run (deploys mac shortcuts add <name>)."
      mac_run shortcuts run "$arg" ;;
    panic)  # lock, ask every Claude session to stop, switch every remote class off but read and panic
      [ "$yes" = 1 ] || die_usage "Panic needs --yes. $usage"
      mac_run pmset displaysleepnow
      if mac_dry; then echo "would stop every session and switch the classes off"; else
        n="$(mac_stopall)"
        ( umask 077; mkdir -p "$CONFIG_DIR/remote" )
        jq -cn '{read: true, session: false, ops: false, live: false, shell: false, screen: false, control: false, mac: false, power: false, files: false, panic: true}' | atomic_write "$CONFIG_DIR/remote/classes.json"
        echo "Locked, asked $n session(s) to stop, remote control is off (read and panic stay)."
      fi ;;
    wolinfo)  # what the phone needs to wake this Mac: the network card's address and the broadcast address of its network
      if mac_dry; then echo '{"mac":"aa:bb:cc:dd:ee:ff","bcast":"192.168.1.255"}'; else
        i="$(route -n get default 2>/dev/null | awk '/interface:/ { print $2 }')"
        ifconfig "${i:-en0}" 2>/dev/null | awk '/ether / { m = $2 } /broadcast / { b = $NF } END { if (m != "") printf "{\"mac\":\"%s\",\"bcast\":\"%s\"}\n", m, b }'
      fi ;;
    stopall)
      if mac_dry; then echo "would ask every session to stop"; else echo "Asked $(mac_stopall) session(s) to stop."; fi ;;
    *) die_usage "$usage" ;;
  esac
}
