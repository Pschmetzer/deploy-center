# shellcheck shell=bash
# lib/x-freeze-say.sh — `deploys freeze-say "<sentence>" [--yes]`: a closed time in everyday words, English or German
# (IDEEN-NEU #172): "no deploys friday after 15:00", "Freitag nach 15 Uhr nichts", "am 24.12.2026 nichts",
# "weekend", "Wochenende". It reads days, a range of days ("friday until monday") or a date, "after/from/nach/ab" a time
# and "before/until/vor/bis" a time,
# and turns them into the `deploys freeze add …` line you would have typed. It is a small fixed reader, not a model: a
# sentence it cannot read fully is refused with what it did not understand. Without --yes it only shows the line and the
# window.json rule; with --yes it runs `freeze add`. A closed time only ever stops deploys; it starts nothing.
# Sourced by deploys; uses SELF, die, die_usage.
# x-command: freeze-say | a closed time in everyday words ("Freitag nach 15 Uhr nichts") turned into a freeze rule; shows it first, writes only with --yes | deploys freeze-say "<sentence>" [--yes]

# fsay_range <day> <day>: the days from the first to the second, over Sunday when it must.
fsay_range() {
  printf 'mon tue wed thu fri sat sun\n' | awk -v a="$1" -v b="$2" '{ for (i = 1; i <= 7; i++) { if ($i == a) s = i; if ($i == b) e = i }
    if (!s || !e) exit 1; for (i = s; ; i = i % 7 + 1) { printf "%s ", $i; if (i == e) break } }'
}

# fsay_date <day> <month> [year]: YYYY-MM-DD, or 1 when there is no such day. Without a year: the next time that day comes
# (today counts).
fsay_date() {
  local d="$((10#$1))" m="$((10#$2))" y="${3:-}" len today first out
  today="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then date -r "$DEPLOYS_NOW" +%Y-%m-%d 2>/dev/null || date -d "@$DEPLOYS_NOW" +%Y-%m-%d; else date +%Y-%m-%d; fi)"
  first="${y:-${today%%-*}}"
  [ "$m" -ge 1 ] && [ "$m" -le 12 ] && [ "$d" -ge 1 ] || return 1
  # Eight years on: the longest wait for a 29 February.
  local end="$((10#$first + 8))"; [ -z "${3:-}" ] || end="$((10#$first))"
  for ((y = 10#$first; y <= end; y++)); do
    case "$m" in 4|6|9|11) len=30 ;; 2) len=28; [ $((y % 4)) != 0 ] || { [ $((y % 100)) = 0 ] && [ $((y % 400)) != 0 ]; } || len=29 ;; *) len=31 ;; esac
    [ "$d" -le "$len" ] || continue
    out="$(printf '%04d-%02d-%02d' "$y" "$m" "$d")"
    [ -n "${3:-}" ] || [[ ! "$out" < "$today" ]] || continue
    echo "$out"; return 0
  done
  return 1
}

# fsay_parse "<sentence>": prints "<days|date> <from> <to>" (to may be empty), or returns 1 and says why on stderr.
# A sentence that would close less than it says ("until monday", days on both sides of a time) is refused.
fsay_parse() {
  local s w d days="" date="" from="" to="" mode="" t h m rest last="" open="" range="" timed="" wkend="" other=""
  s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[,;!?]/ /g')"
  for w in $s; do
    d=""
    # German dates: 24.12. and 3.1.2027 (also 24.12: no clock shows that).
    if [[ "$w" =~ ^([0-9]{1,2})\.([0-9]{1,2})\.([0-9]{4})?$ ]]; then
      w="$(fsay_date "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}")" || { echo "not a date: $w" >&2; return 1; }
    elif [[ "$w" =~ ^([0-9]{2})\.([0-9]{2})$ ]] && [ "$((10#${BASH_REMATCH[1]} * 100 + 10#${BASH_REMATCH[2]}))" -gt 2400 ]; then
      w="$(fsay_date "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}")" || { echo "not a time: $w" >&2; return 1; }
    fi
    case "$w" in
      montag|monday|mon) d="mon" ;; dienstag|tuesday|tue|tues) d="tue" ;;
      mittwoch|wednesday|wed) d="wed" ;; donnerstag|thursday|thu|thur|thurs) d="thu" ;;
      freitag|friday|fri) d="fri" ;; samstag|saturday|sat) d="sat" ;;
      sonntag|sunday|sun) d="sun" ;;
      wochenende|weekend|weekends) d="sat sun" ;;
      werktags|werktag|wochentags|weekdays|weekday) d="mon tue wed thu fri" ;;
      täglich|taeglich|daily|everyday) d="daily" ;;
      nach|ab|after|from|since|von) mode=from ;;
      vor|bis|before|until|till) mode=to ;;
      uhr|h|o\'clock|am|on|no|nothing|nichts|kein|keine|deploys|deploy|bitte|please|friday\'s|der|die|das|den|jeden|every|day|tag|at|um|and|und) ;;
      [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9])
        [ -z "$mode" ] || { echo "from or until a date is not one rule: name every date to close" >&2; return 1; }
        date="${date:+$date,}$w" ;;
      [0-9]|[0-9][0-9]|[0-9]:[0-9][0-9]|[0-9][0-9]:[0-9][0-9]|[0-9].[0-9][0-9]|[0-9][0-9].[0-9][0-9])
        t="${w/./:}"; h="${t%%:*}"; m="00"; case "$t" in *:*) m="${t#*:}" ;; esac
        [ "$((10#$h * 100 + 10#$m))" -le 2400 ] && [ "$((10#$m))" -le 59 ] || { echo "not a time: $w" >&2; return 1; }
        t="$(printf '%02d:%02d' "$((10#$h))" "$((10#$m))")"
        [ -z "$range" ] || [ -n "$mode" ] || { echo "a time after a range of days needs after or before" >&2; return 1; }
        if [ "$mode" = to ]; then to="$t"; else from="$t"; fi; mode=""; last="time"; [ -z "$days" ] || timed=1 ;;
      *) echo "did not understand: $w" >&2; return 1 ;;
    esac
    [ -n "$d" ] || continue
    if [ "$d" = "sat sun" ]; then wkend=1; else other=1; fi
    [ -z "$timed" ] || { echo "days before and after a time: say one rule at a time" >&2; return 1; }
    case "$mode" in
      to) # "friday until monday": every day between them, not the two
        [ "$last" = day ] && rest="$(fsay_range "${days##* }" "${d##* }")" || { echo "until a day needs the first day right before it (friday until monday)" >&2; return 1; }
        days="$days $rest"; open=""; range=1 ;;
      from) days="$days $d"; open=1 ;;
      *) days="$days $d" ;;
    esac
    mode=""; last=day
  done
  # "weekend and friday after 15" would close the weekend only from 15:00.
  [ -z "$wkend" ] || [ -z "$other" ] || [ -z "$from$to" ] || { echo "the weekend and other days with a time: say one rule at a time" >&2; return 1; }
  [ -z "$open" ] || [ -n "$to" ] || { echo "from one day on has no end: name the last day too (friday until monday)" >&2; return 1; }
  if [ -n "$date" ] && [ -n "$days" ]; then echo "days and dates in one sentence: say them one at a time" >&2; return 1; fi
  [ -n "$date" ] || [ -n "$days" ] || { echo "no day or date found" >&2; return 1; }
  if [ -n "$date" ]; then rest="$date"
  else
    case " $days " in *" daily "*) rest="daily" ;; *) rest="$(printf '%s\n' $days | awk '!s[$0]++' | paste -sd, -)" ;; esac
  fi
  printf '%s %s %s\n' "$rest" "${from:-00:00}" "$to"
}

x_freeze_say_main() {
  local text="" yes=0 p spec from to reason usage='Usage: deploys freeze-say "<sentence>" [--yes]'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) text="${text:+$text }$1" ;;
    esac
    shift
  done
  [ -n "$text" ] || die_usage "$usage"
  [ "${#text}" -le 200 ] || die_usage "A sentence of 200 characters at most."
  p="$(fsay_parse "$text" 2>&1)" || die_usage "Could not read \"$text\" ($p). Try: freeze-say \"friday after 15:00\" (or deploys freeze add fri 15:00)"
  read -r spec from to <<<"$p"
  reason="$(printf '%s' "$text" | tr -d '\r\n"\\' | cut -c1-80)"
  echo "Read as: deploys freeze add $spec $from${to:+ $to} --reason \"$reason\""
  if [ "$yes" != 1 ]; then
    echo "Nothing was written. Do it: deploys freeze-say \"$reason\" --yes"
    return 0
  fi
  "$SELF" freeze add "$spec" "$from" ${to:+"$to"} --reason "$reason"
}
