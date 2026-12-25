#!/bin/bash
# deploys-rofi.sh — your projects in rofi (or wofi, fuzzel, bemenu, dmenu): failed, building, waiting and live in one
# list. Pick a project, then what to do: why it is not live, open the site, the build log, or deploy to production
# after a second question that defaults to No.
#
# As a rofi mode:    rofi -show deploys -modes "deploys:deploys-rofi.sh"
# With another menu: deploys-rofi.sh --menu            (runs $DEPLOYS_MENU, default "rofi -dmenu -i")
#
# The list comes from deploys-fzf.sh --list (integrations/fzf), found next to this script, in ../fzf, or on PATH.
#
# Env: DEPLOYS             the CLI (default: deploys on PATH, then the app bundle)
#      DEPLOYS_LANG        de: the menus in German
#      DEPLOYS_MENU        the dmenu-style command for --menu, for example "wofi --dmenu" or "fuzzel --dmenu"
#      DEPLOYS_TERMINAL    runs the build log, for example "foot" or "kitty" (default: $TERMINAL, then x-terminal-emulator)
#      DEPLOYS_FZF_SCRIPT  deploys-fzf.sh, when it is somewhere else
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin"

de=false
case "${DEPLOYS_LANG:-${LANG:-}}" in de*) de=true ;; esac
say() { if $de; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  bin="$(command -v deploys 2>/dev/null)"
  [ -n "$bin" ] || for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
fi
here="$(cd "$(dirname "$0")" && pwd)"
lister="${DEPLOYS_FZF_SCRIPT:-}"
if [ -z "$lister" ]; then
  for c in "$here/deploys-fzf.sh" "$here/../fzf/deploys-fzf.sh"; do [ -x "$c" ] && { lister="$c"; break; }; done
  [ -n "$lister" ] || lister="$(command -v deploys-fzf.sh 2>/dev/null)"
fi

problem() {   # a line the person sees: rofi's message bar in rofi mode, stderr otherwise
  echo "deploys-rofi: $1" >&2
  command -v notify-send >/dev/null 2>&1 && [ -z "${DEPLOYS_ROFI_QUIET:-}" ] && notify-send "Deploy Center" "$1" 2>/dev/null
  return 0
}
notifies() { [ -z "${DEPLOYS_ROFI_QUIET:-}" ] && command -v notify-send >/dev/null 2>&1; }
need() {
  if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
    problem "$(say "The deploys CLI was not found. Install it, or set DEPLOYS to the CLI." \
                   "Die deploys-CLI wurde nicht gefunden. Installiere sie oder setze DEPLOYS auf die CLI.")"; exit 127
  fi
  if [ -z "$lister" ] || [ ! -f "$lister" ] || [ ! -x "$lister" ]; then
    problem "$(say "deploys-fzf.sh was not found. Copy integrations/fzf/deploys-fzf.sh next to this script." \
                   "deploys-fzf.sh wurde nicht gefunden. Kopiere integrations/fzf/deploys-fzf.sh neben dieses Skript.")"; exit 127
  fi
}

# The rows: "platform:name<TAB>✗ shop-api  render  failed".
rows() { DEPLOYS="$bin" "$lister" --list; }

# The actions for one project, as "action<TAB>label". Deploy asks again before anything starts.
actions() {
  printf 'why\t%s\n'    "$(say "Why is it not live?" "Warum ist es nicht live?")"
  printf 'open\t%s\n'   "$(say "Open the site" "Seite öffnen")"
  printf 'logs\t%s\n'   "$(say "Newest build log (in a terminal)" "Neuestes Build-Log (im Terminal)")"
  printf 'deploy\t%s\n' "$(say "Deploy to production …" "In Produktion deployen …")"
}
confirm_rows() {   # No first, so Enter alone starts nothing
  printf 'no\t%s\n'  "$(say "No, do not deploy" "Nein, nicht deployen")"
  # The commit on screen is the one that is deployed (--sha), where the host can.
  local pinned sha="" at=""
  pinned="$(DEPLOYS="$bin" "$lister" --pin "$1:$2")"
  [ -z "$pinned" ] || { sha="${pinned%%$'\t'*}"; at=" · ${sha:0:7}, ${pinned#*$'\t'} commit(s)"; }
  printf 'yes%s\t%s\n' "${sha:+:$sha}" "$(say "Yes, deploy $2 ($1) to production now" "Ja, $2 ($1) jetzt in Produktion deployen")$at"
}

split() { platform="${1%%:*}"; name="${1#*:}"; }

detach() { if command -v setsid >/dev/null 2>&1; then setsid "$@" >/dev/null 2>&1 </dev/null & else "$@" >/dev/null 2>&1 </dev/null & fi; }

run_logs() {
  local term=()
  read -r -a term <<<"${DEPLOYS_TERMINAL:-${TERMINAL:-x-terminal-emulator}}"   # a command with its options
  if [ ${#term[@]} -eq 0 ] || ! command -v "${term[0]}" >/dev/null 2>&1; then
    problem "$(say "No terminal found: set DEPLOYS_TERMINAL." "Kein Terminal gefunden: setze DEPLOYS_TERMINAL.")"; return 1
  fi
  # The binary and the project as arguments of sh, never inside its script: no quoting that dash may not read.
  detach "${term[@]}" -e sh -c '"$0" logs "$1" 2>&1 | ${PAGER:-less -R}' "$bin" "$1"
}

# Runs the deploy and tells how it ended. Only reached after the yes row was picked.
run_deploy() {
  local out rc
  # At once: the host's answer can take a while.
  ! notifies || notify-send "Deploy Center" "$(say "$2: starting the deploy …" "$2: Deploy wird gestartet …")" 2>/dev/null
  out="$("$bin" "$1" deploy "$2" --yes ${3:+--sha "$3"} </dev/null 2>&1)"; rc=$?
  if [ $rc -eq 0 ]; then problem "$(say "$2: the deploy was started." "$2: der Deploy wurde gestartet.")"
  else problem "$(say "$2: the deploy did not start. " "$2: der Deploy ist nicht gestartet. ")$(printf '%s' "$out" | tail -n 1)"; fi
  return $rc
}

# --- rofi script mode -----------------------------------------------------------------------------------------
# rofi calls the script with no argument for the first list, then with the picked row; ROFI_INFO carries what the row
# means ("project<TAB>ref", "action<TAB>ref<TAB>action", "confirm<TAB>ref<TAB>yes[:sha]|no"). Printing rows keeps rofi open.
esc() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
opt() { printf '\0%s\037%s\n' "$1" "$2"; }
row() { printf '%s\0info\037%s\n' "$1" "$2"; }

rofi_projects() {
  local lines line
  lines="$(rows)" || { opt message "$(esc "$(say "Could not read the projects (run deploys status in a terminal)." "Konnte die Projekte nicht lesen (deploys status im Terminal).")")"; return 0; }
  opt prompt "$(say "Deploys" "Deploys")"; opt no-custom true; opt markup-rows false
  while IFS= read -r line; do [ -n "$line" ] && row "${line#*	}" "project	${line%%	*}"; done <<<"$lines"
}
rofi_actions() {
  local ref="$1" a
  split "$ref"
  opt prompt "$name"; opt no-custom true; opt markup-rows false
  while IFS= read -r a; do row "${a#*	}" "action	$ref	${a%%	*}"; done < <(actions)
  row "← $(say "All projects" "Alle Projekte")" "back"
}
rofi_mode() {
  local info="${ROFI_INFO:-}" kind ref what rest a
  if [ "${ROFI_RETV:-0}" = 0 ] || [ -z "$info" ]; then rofi_projects; return; fi
  kind="${info%%	*}"; rest="${info#*	}"; ref="${rest%%	*}"; what="${rest#*	}"
  case "$kind" in
    project) rofi_actions "$ref" ;;
    action)
      split "$ref"
      case "$what" in
        why)
          # One line: rofi reads every further line of a script as a row of its own.
          opt message "$(esc "$("$bin" why "$ref" </dev/null 2>&1 | head -n 20 | awk 'NR > 1 { printf " · " } { printf "%s", $0 }')")"
          rofi_actions "$ref" ;;
        open) detach "$bin" open "$ref" ;;          # no rows: rofi closes
        logs) run_logs "$ref" ;;
        deploy)
          opt prompt "$(say "Deploy?" "Deployen?")"; opt no-custom true; opt markup-rows false
          while IFS= read -r a; do row "${a#*	}" "confirm	$ref	${a%%	*}"; done < <(confirm_rows "$platform" "$name") ;;
        *) rofi_projects ;;
      esac ;;
    confirm)
      split "$ref"
      if [ "${what%%:*}" != yes ]; then rofi_actions "$ref"; return; fi
      sha="${what#yes}"
      if notifies; then
        # In the background with its output closed, so rofi closes now; a notification tells how it went.
        run_deploy "$platform" "$name" "${sha#:}" >/dev/null 2>&1 </dev/null &
      else
        # Nothing else would say that it failed: rofi stays open and shows the answer.
        rest="$(run_deploy "$platform" "$name" "${sha#:}" 2>&1 </dev/null)"
        opt message "$(esc "${rest#deploys-rofi: }")"; rofi_actions "$ref"
      fi ;;
    *) rofi_projects ;;
  esac
}

# --- dmenu-style menus (wofi, fuzzel, bemenu, dmenu, rofi -dmenu) ---------------------------------------------
# Each menu gets the labels on stdin and prints the picked label; the script maps it back with the hidden key.
pick() {   # $1 prompt; stdin "key<TAB>label"; prints the key of the pick
  local menu=() all picked
  read -r -a menu <<<"${DEPLOYS_MENU:-rofi -dmenu -i}"   # a command with its options
  all="$(cat)"
  picked="$(printf '%s\n' "$all" | cut -f2- | "${menu[@]}" -p "$1")" || return 1
  [ -n "$picked" ] || return 1
  printf '%s\n' "$all" | awk -v p="$picked" '{ i = index($0, "\t"); if (substr($0, i + 1) == p) { print substr($0, 1, i - 1); exit } }'
}
menu_mode() {
  local lines ref what
  lines="$(rows)" || { problem "$(say "Could not read the projects (run deploys status in a terminal)." "Konnte die Projekte nicht lesen (deploys status im Terminal).")"; exit 1; }
  ref="$(printf '%s\n' "$lines" | pick "$(say "Deploys" "Deploys")")" || exit 0
  [ -n "$ref" ] || exit 0
  split "$ref"
  what="$(actions | pick "$name")" || exit 0
  case "$what" in
    why) "$bin" why "$ref" </dev/null 2>&1 | head -n 20 | sed 's/^/x	/' | pick "$name" >/dev/null || true ;;
    open) detach "$bin" open "$ref" ;;
    logs) run_logs "$ref" ;;
    deploy)
      what="$(confirm_rows "$platform" "$name" | pick "$(say "Deploy?" "Deployen?")")"
      [ "${what%%:*}" = yes ] || exit 0
      what="${what#yes}"; run_deploy "$platform" "$name" "${what#:}" ;;
    *) exit 0 ;;
  esac
}

case "${1:-}" in
  -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  --menu) need; menu_mode ;;
  *) need; rofi_mode ;;
esac
