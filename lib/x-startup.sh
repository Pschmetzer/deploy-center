# shellcheck shell=bash
# lib/x-startup.sh — `deploys startup`: what macOS starts by itself (launch agents and daemons), and switching it off.
#
#   deploys startup [list] [--json]              every third-party agent and daemon: on or off, running, its program
#   deploys startup off <label> [--yes] [--force] [--json]   `launchctl disable` and bootout; --force for security
#                                                 and management tools (antivirus, firewall, VPN, MDM)
#   deploys startup on <label> [--yes] [--json]  the way back: `launchctl enable` and bootstrap
#
# No plist is changed, moved or deleted: disable is a flag launchd keeps, and it holds when the app writes its agent
# again. Daemons need root, so only the sudo command is shown. Apple's, Deploy Center's and Claude's are protected.
# Login items of the SMAppService kind are not listed (reading them needs root): System Settings, General,
# Login Items. Tests set DEPLOYS_LAUNCHCTL (a fake) and DEPLOYS_STARTUP_ROOT (in place of / for /Library).
# Sourced by deploys; uses die, die_usage, journal_add, json.
# x-command: startup | launch agents and daemons: what starts by itself, on or off | deploys startup [--json] | startup off|on <label> [--yes]

startup_ctl() { "${DEPLOYS_LAUNCHCTL:-launchctl}" "$@"; }

startup_val() {  # startup_val <plist> <key path>: one string of a plist, empty without it
  if command -v plutil >/dev/null 2>&1; then plutil -extract "$2" raw -o - -- "$1" 2>/dev/null || true
  else
    case "$2" in
      ProgramArguments.0) tr -d '\n' < "$1" | sed -n 's#.*<key>ProgramArguments</key>[[:space:]]*<array>[[:space:]]*<string>\([^<]*\)</string>.*#\1#p' ;;
      *) tr -d '\n' < "$1" | sed -n "s#.*<key>$2</key>[[:space:]]*<string>\([^<]*\)</string>.*#\1#p" ;;
    esac
  fi
}

# Apple's, this app's and Claude's: never switched off here.
startup_protected() {  # startup_protected <label> <program>
  case "$1" in com.apple.*|app.deploycenter*|com.deploycenter*|com.anthropic*) return 0 ;; esac
  case "$2" in /System/*|/usr/libexec/*|/usr/sbin/*) return 0 ;; esac
  return 1
}

startup_security() {  # startup_security <label> <program>: switching it off weakens protection or management
  printf '%s\n%s\n' "$1" "$2" | grep -qiE 'littlesnitch|obdev|objective-see|crowdstrike|sentinel|jamf|kandji|mosyle|intune|sophos|malwarebytes|bitdefender|eset|kaspersky|norton|nordvpn|openvpn|wireguard|surfshark|astrill|vpn|firewall|1password|proton'
}

# What to do with an entry: "leftover" (its program is gone, so it can only fail), "updater" (checks for updates in
# the background; the app updates when opened or through `deploys updates`), else nothing. Never for security tools.
startup_advice() {  # startup_advice <label> <program> <protected> <security>
  [ "$3" != true ] && [ "$4" != true ] || return 0
  case "$2" in /*) [ -e "$2" ] || { echo leftover; return 0; } ;; esac
  ! printf '%s\n%s\n' "$1" "${2##*/}" | grep -qiE 'updat|upgrade|ARMDC|ccxprocess' || echo updater
}

# One JSON object per agent and daemon.
startup_rows() {
  local uid root dir kind f label prog dis_gui dis_sys loaded d run app
  uid="$(id -u)"; root="${DEPLOYS_STARTUP_ROOT:-}"
  dis_gui="$(startup_ctl print-disabled "gui/$uid" 2>/dev/null || true)"
  dis_sys="$(startup_ctl print-disabled system 2>/dev/null || true)"
  loaded="$(startup_ctl list 2>/dev/null || true)"
  for kind in user system daemon; do
    case "$kind" in user) dir="$HOME/Library/LaunchAgents" ;; system) dir="$root/Library/LaunchAgents" ;; daemon) dir="$root/Library/LaunchDaemons" ;; esac
    for f in "$dir"/*.plist; do
      [ -f "$f" ] || continue
      label="$(startup_val "$f" Label)"; [ -n "$label" ] || continue
      prog="$(startup_val "$f" Program)"; [ -n "$prog" ] || prog="$(startup_val "$f" ProgramArguments.0)"
      d="$dis_gui"; [ "$kind" != daemon ] || d="$dis_sys"
      local off=false prot=false sec=false
      ! printf '%s\n' "$d" | awk -v l="\"$label\"" '$1 == l && ($3 ~ /^(disabled|true)/) { f = 1 } END { exit !f }' || off=true
      ! startup_protected "$label" "$prog" || prot=true
      ! startup_security "$label" "$prog" || sec=true
      run=null
      [ "$kind" = daemon ] || run="$(printf '%s\n' "$loaded" | awk -F'\t' -v l="$label" '$3 == l && $1 != "-" { f = 1 } END { print f ? "true" : "false" }')"
      app=""; case "$prog" in *.app/*) app="${prog%%.app/*}"; app="${app##*/}" ;; esac
      local advice; advice="$(startup_advice "$label" "$prog" "$prot" "$sec")"
      jq -nc --arg advice "$advice" --arg label "$label" --arg kind "$kind" --arg plist "$f" --arg program "$prog" --arg app "$app" \
        --argjson disabled "$off" --argjson running "$run" --argjson protected "$prot" --argjson security "$sec" \
        '{label: $label, kind: $kind, plist: $plist, program: $program, app: $app, disabled: $disabled, running: $running,
          protected: $protected, security: $security, advice: $advice}'
    done
  done
}

x_startup_main() {
  local act=list label="" yes=0 force=0 uid; uid="$(id -u)"
  case "${1:-}" in list|off|on) act="$1"; shift ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;; --force) force=1 ;; --json) json=1 ;;
      -*) die_usage "Usage: deploys startup [--json] | startup off|on <label> [--yes] [--force]" ;;
      *) [ -z "$label" ] && [ "$act" != list ] || die_usage "Usage: deploys startup [--json] | startup off|on <label> [--yes] [--force]"; label="$1" ;;
    esac
    shift
  done
  local items; items="$(startup_rows | jq -sc .)"
  if [ "$act" = list ]; then
    if [ "${json:-0}" = 1 ]; then jq -c '{items: .}' <<<"$items"; return 0; fi
    jq -r '.[] | select(.protected | not) | "\(if .disabled then "off" else "on " end)  \(if .running == true then "running" else "       " end)  \(.kind)  \(.label)\(if .app != "" then "  (\(.app))" else "" end)\(if .security then "  [security]" else "" end)\(if .advice == "" or .disabled then "" else "  -> off: \(.advice)" end)"' <<<"$items"
    echo "Switch off: deploys startup off <label>. Login items of apps: System Settings, General, Login Items."
    return 0
  fi
  [ -n "$label" ] || die_usage "Which one? deploys startup $act <label>"
  # Only a label of the list; one label may be installed twice (user and system): the first is the one launchd runs.
  local it; it="$(jq -c --arg l "$label" 'map(select(.label == $l)) | .[0] // empty' <<<"$items")"
  [ -n "$it" ] || die "No agent or daemon with the label $label. See: deploys startup"
  local kind plist
  kind="$(jq -r .kind <<<"$it")"; plist="$(jq -r .plist <<<"$it")"
  [ "$(jq -r .protected <<<"$it")" != true ] || die "$label is Apple's, Deploy Center's or Claude's: left alone."
  if [ "$act" = off ] && [ "$(jq -r .security <<<"$it")" = true ] && [ "$force" != 1 ]; then
    die "$label looks like a security, VPN or management tool; switching it off can weaken protection. If you mean it: add --force"
  fi
  local cmd
  if [ "$kind" = daemon ]; then
    if [ "$act" = off ]; then cmd="sudo launchctl disable system/$label && sudo launchctl bootout system/$label"
    else cmd="sudo launchctl enable system/$label && sudo launchctl bootstrap system '$plist'"; fi
    if [ "${json:-0}" = 1 ]; then jq -nc --arg c "$cmd" '{changed: false, command: $c}'
    else printf 'A daemon needs root; nothing was changed. Run it yourself:\n  %s\n' "$cmd"; fi
    return 0
  fi
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc '{changed: false}'
    else echo "Would switch $label $act. Nothing was changed. To do it: deploys startup $act $label --yes"; fi
    return 0
  fi
  local was; was="$(jq -r 'if .disabled then "off" else "on" end' <<<"$it")"
  if [ "$act" = off ]; then
    startup_ctl disable "gui/$uid/$label" || die "launchctl could not disable $label"
    startup_ctl bootout "gui/$uid/$label" >/dev/null 2>&1 || true   # not loaded: nothing to stop
  else
    startup_ctl enable "gui/$uid/$label" || die "launchctl could not enable $label"
    startup_ctl bootstrap "gui/$uid" "$plist" >/dev/null 2>&1 || true   # loaded already, or at the next login
  fi
  journal_add cli startup live "$label switched $act (was $was)" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc '{changed: true}'; else echo "$label is $act now."; fi
}
