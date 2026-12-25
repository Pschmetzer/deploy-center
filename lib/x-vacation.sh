# shellcheck shell=bash
# lib/x-vacation.sh — `deploys vacation`: this Mac only looks while you are away, sends no reminders, and says who deploys instead.
#
#   deploys vacation start --until YYYY-MM-DD [--owner <name> --deputy <name>]
#   deploys vacation [status] [--json]
#   deploys vacation end
#
# start: observer mode on (`deploys readonly on`), `deploys notify check` sends nothing, and with --owner and --deputy the
# stand-in is noted as `deploys deputies set` does (handover, failing and the chat messages then name them). vacation.json holds
# {since, until}. The last day still counts. end: the reminders are back; observer mode is a safeguard and is never turned off by
# this command or by the date: it says how (deploys readonly off). Schedules stay as they are; in observer mode they are refused.
# Sourced by deploys; uses CONFIG_DIR, readonly_from, now_parts, deputies_date_ok, x_deputies_main, atomic_write, die, die_usage, json.
# x-command: vacation | while you are away: observer mode, no reminders, and who deploys instead | deploys vacation start --until <date> [--owner <name> --deputy <name>] | [status] [--json] | end

vacation_file() { echo "$CONFIG_DIR/vacation.json"; }
# vacation_now [<file>]: true while one runs today.
vacation_now() {
  local n; n="$(now_parts)"
  [ -s "$(vacation_file)" ] && jq -e --arg t "${n##* }" '(.until | type) == "string" and .until >= $t' "$(vacation_file)" >/dev/null 2>&1
}

x_vacation_main() {
  local sub="${1:-status}" until="" owner="" dep="" f today on usage="Usage: deploys vacation start --until YYYY-MM-DD [--owner <name> --deputy <name>] | [status] [--json] | end"
  [ "$#" = 0 ] || shift
  f="$(vacation_file)"; today="$(now_parts)"; today="${today##* }"
  case "$sub" in
    start)
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --until) deputies_date_ok "${2:-}" || die_usage "--until takes a date like 2027-01-03"; until="$2"; shift ;;
          --owner) owner="${2:-}"; shift ;;
          --deputy) dep="${2:-}"; shift ;;
          *) die_usage "$usage" ;;
        esac
        [ "$#" -gt 0 ] || die_usage "$usage"; shift
      done
      [ -n "$until" ] || die_usage "$usage"
      [ ! "$until" \< "$today" ] || die_usage "--until ($until) has passed already"
      if [ -n "$owner$dep" ]; then
        [ -n "$owner" ] && [ -n "$dep" ] || die_usage "--owner and --deputy go together"
        ( x_deputies_main set "$owner" "$dep" --until "$until" ) || return 1
      fi
      jq -n --arg s "$today" --arg u "$until" '{since:$s, until:$u}' | atomic_write "$f" || die "Could not write $f"
      : > "$CONFIG_DIR/readonly" || die "Observer mode could not be turned on ($CONFIG_DIR/readonly)."
      echo "Away until $until: observer mode is on and no reminders are sent. Back: deploys vacation end" ;;
    status)
      [ "$#" = 0 ] || die_usage "$usage"
      on=false; ! vacation_now || on=true
      if [ "${json:-0}" = 1 ]; then jq -n --argjson v "$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')" --argjson on "$on" --arg ro "$(readonly_from)" '{on:$on, since:($v.since // null), until:($v.until // null), observer:($ro != "")}'
      elif [ "$on" = true ]; then echo "Away until $(jq -r .until "$f")$([ -n "$(readonly_from)" ] && echo "; observer mode is on" || echo "; observer mode is OFF")."
      elif [ -s "$f" ]; then echo "The time away ended ($(jq -r '.until // "?"' "$f" 2>/dev/null)): deploys vacation end"
      else echo "Not away."; fi ;;
    end)
      [ "$#" = 0 ] || die_usage "$usage"
      [ -e "$f" ] || { echo "Not away."; return 0; }
      rm -f "$f"
      echo "Welcome back: reminders are on again.$([ -z "$(readonly_from)" ] || echo " Observer mode is still on; turn it off when you have looked around: deploys now, deploys since, then deploys readonly off")" ;;
    *) die_usage "$usage" ;;
  esac
}
