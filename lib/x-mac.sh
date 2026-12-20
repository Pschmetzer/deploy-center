# shellcheck shell=bash
# lib/x-mac.sh — `deploys mac`: fixed actions on this Mac that the iPhone may ask for through `deploys remote` (docs/REMOTE.md).
#
#   deploys mac apps                         the apps that run now, one a line
#   deploys mac open|front|quit <app>        start an app, bring it to the front, quit it (it may ask to save first)
#   deploys mac volume|brightness <0-100>    the output volume; the display brightness (needs the `brightness` tool: brew install brightness)
#   deploys mac dnd on|off                   Do Not Disturb, through the Shortcuts named "Deploy Center DND on" and "Deploy Center DND off"
#   deploys mac awake on|off|status         keep the Mac awake (caffeinate, display may sleep) until switched off
#   deploys mac lock|sleep|restart|shutdown --yes   lock the screen (display off), sleep, restart, shut down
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

x_mac_main() {
  local sub="${1:-}" usage="Usage: deploys mac apps|open|front|quit <app>|volume|brightness <0-100>|dnd on|off|awake on|off|status|lock|sleep|restart|shutdown --yes" arg="${2:-}" yes=0 x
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
              nohup caffeinate -i -t 28800 >/dev/null 2>&1 &
              ( umask 077; echo $! > "$(mac_pid)" ); echo "Awake for up to 8 hours."
            fi ;;
        off) if [ -f "$(mac_pid)" ]; then kill "$(cat "$(mac_pid)")" 2>/dev/null || true; rm -f "$(mac_pid)"; fi; echo "Awake mode is off." ;;
        status) if [ -f "$(mac_pid)" ] && kill -0 "$(cat "$(mac_pid)")" 2>/dev/null; then echo on; else echo off; fi ;;
        *) die_usage "$usage" ;;
      esac ;;
    lock) mac_run pmset displaysleepnow ;;
    sleep) [ "$yes" = 1 ] || die_usage "Sleep needs --yes. $usage"; mac_run pmset sleepnow ;;
    restart) [ "$yes" = 1 ] || die_usage "Restart needs --yes. $usage"; mac_script restart "System Events" ;;
    shutdown) [ "$yes" = 1 ] || die_usage "Shutdown needs --yes. $usage"; mac_script "shut down" "System Events" ;;
    *) die_usage "$usage" ;;
  esac
}
