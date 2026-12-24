# shellcheck shell=bash
# lib/x-login-items.sh — `deploys login-items`: what starts with the Mac, and a switch for each.
#
#   deploys login-items [--json]        launch agents, launch daemons, app login items, with RAM and CPU while running
#   deploys login-items off <label> [--yes]   do not start it any more (and stop it now)
#   deploys login-items on <label> [--yes]    start it again
#
# Sources: ~/Library/LaunchAgents, /Library/LaunchAgents, /Library/LaunchDaemons, the agents inside apps
# (Contents/Library/LaunchAgents), `launchctl print-disabled` and `launchctl list`, and the login items System Events
# names. `sfltool dumpbtm` is not used: it asks for an administrator. Never sudo. Agents of this user are switched
# with `launchctl disable|enable gui/<uid>/<label>`; daemons and app login items are only shown, with the way through
# System Settings. What was switched off stays in login-items.json so it can be switched on again.
# Apple's own jobs are left out. Tests: DEPLOYS_LOGINITEMS_FIXTURE (user/ global/ daemons/ apps/ plists, disabled,
# system-disabled, list, ps, loginitems; launchctl calls go to its file calls).
# Sourced by deploys; uses die, die_usage, journal_add and json.
# x-command: login-items | what starts with the Mac, with a switch for each | deploys login-items [--json] | off|on <label> [--yes]

LOGINITEMS_HINT="System Settings → General → Login Items & Extensions"

loginitems_state() { echo "$CONFIG_DIR/login-items.json"; }

loginitems_launchctl() {
  if [ -n "${DEPLOYS_LOGINITEMS_FIXTURE:-}" ]; then printf '%s\n' "$*" >> "$DEPLOYS_LOGINITEMS_FIXTURE/calls"; return 0; fi
  launchctl "$@"
}

loginitems_src() {  # loginitems_src <fixture file> <command...>
  local f="$1"; shift
  if [ -n "${DEPLOYS_LOGINITEMS_FIXTURE:-}" ]; then cat "$DEPLOYS_LOGINITEMS_FIXTURE/$f" 2>/dev/null; else "$@" 2>/dev/null; fi
}

# The folders of plists, one line `type<TAB>path` per plist.
loginitems_plists() {
  local fx="${DEPLOYS_LOGINITEMS_FIXTURE:-}" f t d
  for t in user-agent global-agent daemon app-agent; do
    case "$t" in
      user-agent) d="$HOME/Library/LaunchAgents"; [ -z "$fx" ] || d="$fx/user" ;;
      global-agent) d="/Library/LaunchAgents"; [ -z "$fx" ] || d="$fx/global" ;;
      daemon) d="/Library/LaunchDaemons"; [ -z "$fx" ] || d="$fx/daemons" ;;
      app-agent) d="/Applications"; [ -z "$fx" ] || d="$fx/apps" ;;
    esac
    if [ "$t" = app-agent ]; then
      for f in "$d"/*.app/Contents/Library/LaunchAgents/*.plist; do [ ! -f "$f" ] || printf '%s\t%s\n' "$t" "$f"; done
    else
      for f in "$d"/*.plist; do [ ! -f "$f" ] || printf '%s\t%s\n' "$t" "$f"; done
    fi
  done
}

loginitems_key() { plutil -extract "$2" raw -o - "$1" 2>/dev/null; }

# One JSON object per plist: {label, type, plist, program, bundle, app}.
loginitems_plist_rows() {
  local t f label prog app bundle
  loginitems_plists | while IFS=$'\t' read -r t f; do
    label="$(loginitems_key "$f" Label)" || continue
    prog="$(loginitems_key "$f" Program)" || prog="$(loginitems_key "$f" ProgramArguments.0)" || prog="$(loginitems_key "$f" BundleProgram)" || prog=""
    bundle="$(loginitems_key "$f" AssociatedBundleIdentifiers.0)" || bundle="$(loginitems_key "$f" AssociatedBundleIdentifiers)" || bundle=""
    app=""
    case "$prog" in /*.app/*) app="${prog%%.app/*}.app" ;; esac
    [ "$t" != app-agent ] || app="${f%%.app/*}.app"
    if [ -n "$app" ]; then
      [ -n "$bundle" ] || bundle="$(loginitems_key "$app/Contents/Info.plist" CFBundleIdentifier)" || bundle=""
      app="${app##*/}"; app="${app%.app}"
    fi
    jq -cn --arg l "$label" --arg t "$t" --arg p "$f" --arg g "$prog" --arg b "$bundle" --arg a "$app" \
      '{label: $l, type: $t, plist: $p, program: $g, bundle: $b, app: $a}'
  done
}

# The names of the classic login items; needs the Automation permission for System Events.
loginitems_app_items() {
  loginitems_src loginitems perl -e 'alarm 8; exec @ARGV' osascript -e 'tell application "System Events" to get the name of every login item' \
    | tr ',' '\n' | sed 's/^ *//' | grep -v '^$'
}

loginitems_snapshot() {
  local uid plists dis sdis list ps items state notes='[]'
  uid="$(id -u)"
  plists="$(loginitems_plist_rows | jq -sc .)"
  dis="$(loginitems_src disabled launchctl print-disabled "gui/$uid" | awk -F'"' '/=> (disabled|true)/ {print $2}')"
  sdis="$(loginitems_src system-disabled launchctl print-disabled system | awk -F'"' '/=> (disabled|true)/ {print $2}')"
  list="$(loginitems_src list launchctl list | awk -F'\t' 'NR > 1 || $1 ~ /^[0-9-]+$/ { if ($3 != "Label") print $1 "\t" $3 }')"
  ps="$(loginitems_src ps ps -axo pid=,rss=,%cpu=,comm=)"
  if items="$(loginitems_app_items)" || [ -z "$items" ]; then :; fi
  [ -n "$items" ] || notes="$(jq -cn --arg h "$LOGINITEMS_HINT" '["App login items could not be read or there are none: " + $h]')"
  state="$(jq -c '.off // {}' "$(loginitems_state)" 2>/dev/null)" || state='{}'
  [ -n "$state" ] || state='{}'
  jq -cn --argjson plists "$plists" --arg dis "$dis" --arg sdis "$sdis" --arg list "$list" --arg ps "$ps" --arg items "$items" \
    --argjson off "$state" --argjson notes "$notes" --arg hint "$LOGINITEMS_HINT" '
    def lines($s): $s | split("\n") | map(select(length > 0));
    (lines($dis)) as $d | (lines($sdis)) as $sd
    | ([lines($list)[] | split("\t") | {key: .[1], value: (.[0] | tonumber? // null)}] | from_entries) as $run
    | ([lines($ps)[] | capture("^\\s*(?<pid>\\d+)\\s+(?<rss>\\d+)\\s+(?<cpu>[0-9.,]+)\\s+(?<cmd>.*)$")
        | {pid: (.pid | tonumber), mb: ((.rss | tonumber) / 1024 | round), cpu: (.cpu | gsub(","; ".") | tonumber), cmd}]) as $procs
    | ($procs | map({key: (.pid | tostring), value: .}) | from_entries) as $bypid
    | ($plists | map(select(.label | startswith("com.apple.") | not)) | unique_by([.label, .type])
        # one label in two places: the folder wins over the copy inside the app
        | group_by(.label) | map(sort_by(.type == "app-agent") | .[0])) as $p
    | ($p | map(.label)) as $known
    | ($d + ($run | keys) + ($off | keys)
        | unique | map(select((startswith("com.apple.") or startswith("application.") or startswith("0x") or startswith("[")) | not))
        | map(select(. as $l | ($known | index($l) | not) and (($d | index($l)) != null or $off[$l] != null or $run[$l] != null)))
        | map({label: ., type: "other", plist: ($off[.].plist // ""), program: "", bundle: "", app: ""})) as $rest
    | [ ($p + $rest)[] | . as $r
        | ((if $r.type == "daemon" then $sd else $d end) | index($r.label) == null) as $on
        | (if $r.type == "daemon" then ($procs | map(select($r.program != "" and .cmd == $r.program)) | .[0])
           else ($run[$r.label] as $pid | if $pid then $bypid[($pid | tostring)] // {pid: $pid, mb: null, cpu: null} else null end) end) as $proc
        | {label: $r.label, name: (if $r.app != "" then $r.app else ($r.label | split(".") | last) end),
           app: $r.app, bundle: $r.bundle, type: $r.type, enabled: $on, plist: $r.plist,
           running: ($proc != null), pid: ($proc.pid // null), mb: ($proc.mb // null), cpu: ($proc.cpu // null),
           switchable: ($r.type != "daemon"), hint: (if $r.type == "daemon" then $hint else "" end)} ]
      + [lines($items)[] | {label: ., name: ., app: ., bundle: "", type: "login-item", enabled: true, plist: "", running: false,
           pid: null, mb: null, cpu: null, switchable: false, hint: $hint}]
    | {items: sort_by([(.enabled | not), -(.mb // -1), (.name | ascii_downcase), .label]), notes: $notes}'
}

loginitems_print() {
  jq -r '
    .items as $i | (if ($i | length) == 0 then "Nothing starts with this Mac." else
      ($i[] | "  \(if .enabled then "on " else "off" end)  \(.label)  [\(.type)]"
        + (if .app != "" then "  \(.app)" else "" end)
        + (if .running then "  running\(if .mb then ", \(.mb) MB, \(.cpu) % CPU" else "" end)" else "" end)
        + (if .switchable then "" else "  (\(.hint))" end)) end), .notes[]' <<<"$1"
}

# loginitems_switch <on|off> <label> <yes>
loginitems_switch() {
  local act="$1" label="$2" yes="$3" snap row type plist uid state new
  [[ "$label" =~ ^[A-Za-z0-9._\ -]+$ ]] || die_usage "\"$label\" is no label. List: deploys login-items"
  case "$label" in com.apple.*) die "Apple's own jobs are left alone." ;; esac
  snap="$(loginitems_snapshot)" || return 1
  row="$(jq -c --arg l "$label" 'first(.items[] | select(.label == $l)) // empty' <<<"$snap")"
  [ -n "$row" ] || die "Nothing named \"$label\" starts with this Mac. List: deploys login-items"
  type="$(jq -r .type <<<"$row")"; plist="$(jq -r .plist <<<"$row")"; uid="$(id -u)"
  [ "$(jq -r .switchable <<<"$row")" = true ] || die "$label is a $type: switch it in $LOGINITEMS_HINT."
  [ "$yes" = 1 ] || { echo "Would switch $label $act. Run it with --yes."; return 0; }
  state="$(jq -c 'if type == "object" then . else {} end' "$(loginitems_state)" 2>/dev/null)" || state='{}'
  [ -n "$state" ] || state='{}'
  if [ "$act" = off ]; then
    # The way back is written first, so a switched-off item is never forgotten.
    new="$(jq -c --arg l "$label" --arg p "$plist" --argjson t "$(date +%s)" '.off[$l] = {plist: $p, at: $t}' <<<"$state")"
    mkdir -p "$CONFIG_DIR" && printf '%s\n' "$new" > "$(loginitems_state)" || die "Cannot write $(loginitems_state)"
    loginitems_launchctl disable "gui/$uid/$label" || die "launchctl could not switch $label off."
    loginitems_launchctl bootout "gui/$uid/$label" >/dev/null 2>&1 || true
    echo "Off: $label no longer starts with the Mac. Back on: deploys login-items on $label --yes"
  else
    loginitems_launchctl enable "gui/$uid/$label" || die "launchctl could not switch $label on."
    [ -n "$plist" ] || plist="$(jq -r --arg l "$label" '.off[$l].plist // ""' <<<"$state")"
    if [ -n "$plist" ] && [ -f "$plist" ] && loginitems_launchctl bootstrap "gui/$uid" "$plist" >/dev/null 2>&1; then
      echo "On: $label runs again."
    else echo "On: $label starts again at the next login."; fi
    new="$(jq -c --arg l "$label" 'del(.off[$l])' <<<"$state")"
    printf '%s\n' "$new" > "$(loginitems_state)" || true
  fi
  journal_add cli "$label" other "Login item switched $act" 2>/dev/null || true
}

# A sentence for an alert about <pid>, when launchd runs it for this user (Apple and opened apps aside); nothing else.
loginitems_hint() {  # loginitems_hint <pid>
  local label
  label="$(loginitems_src list launchctl list | awk -F'\t' -v p="$1" '$1 == p {print $3; exit}')"
  case "$label" in ""|com.apple.*|application.*) return 0 ;; esac
  if declare -F disk_de >/dev/null && disk_de; then printf ' Startet mit dem Mac; abschalten: Einstellungen → Allgemein → Startet mit dem Mac, oder deploys login-items off %s --yes' "$label"
  else printf ' Starts with the Mac; switch that off: Settings → General → Starts with the Mac, or deploys login-items off %s --yes' "$label"; fi
}

x_login_items_main() {
  local act="" label="" yes=0
  while [ $# -gt 0 ]; do
    case "$1" in
      on|off) act="$1"; [ $# -ge 2 ] || die_usage "Usage: deploys login-items $1 <label> [--yes]"; label="$2"; shift ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      *) die_usage "Usage: deploys login-items [--json] | off|on <label> [--yes]" ;;
    esac
    shift
  done
  if [ -n "$act" ]; then loginitems_switch "$act" "$label" "$yes"; return; fi
  local s; s="$(loginitems_snapshot)" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$s"; else loginitems_print "$s"; fi
}
