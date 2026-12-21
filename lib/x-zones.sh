# shellcheck shell=bash
# lib/x-zones.sh — `deploys zones`: the closed times of the deploy window (window.json) for the next days, side by side in
# the time zones of the team, so "Friday from 15:00" reads right in New York and in Tokyo too.
#
#   deploys zones [--zones Europe/Berlin,America/New_York] [--days 7] [--json]
#   deploys zones --at 18:00 [--date 2026-12-14] [--zones ...] [--json]   one time of this machine in every zone, window open?
#
# The zones come from --zones, else from zones.json ({"zones": ["Europe/Berlin", ...]}, at most 6), else this machine's
# zone and UTC. The window is read in its own "tz" (or this machine's zone), as `deploys window` reads it; a rule over
# midnight belongs to the day it starts. Read only. Sourced by deploys; uses WINDOW, CONFIG_DIR, now_parts, table, die,
# die_usage, json.
# x-command: zones | the closed times of the deploy window for the next days in several time zones side by side | deploys zones [--zones <a,b,c>] [--days 7] [--json] | --at <HH:MM> [--date <YYYY-MM-DD>]

zones_valid() {  # zones_valid <name>: a zone name that cannot point at another file, and known here when the list is there
  [[ "$1" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || return 1
  [ ! -d /usr/share/zoneinfo ] || [ -f "/usr/share/zoneinfo/$1" ] || [ "$1" = UTC ]
}

# zones_epoch <tz> <YYYY-MM-DD> <HH:MM>: epoch seconds of that wall clock time in that zone ("24:00" is the next 00:00).
zones_epoch() {
  local e add=0 t="$3"
  [ "$t" != "24:00" ] || { t="00:00"; add=86400; }
  # The next day of a date is found at noon (a day with a clock change is never 24 h long at midnight).
  e="$(TZ="$1" date -j -f '%Y-%m-%d %H:%M:%S' "$2 $t:00" '+%s' 2>/dev/null || TZ="$1" date -d "$2 $t:00" '+%s' 2>/dev/null)" || return 1
  if [ "$add" = 0 ]; then echo "$e"; else
    local nd; nd="$(zones_day "$1" "$((e + 43200 + 86400))" '%Y-%m-%d')" || return 1
    TZ="$1" date -j -f '%Y-%m-%d %H:%M:%S' "$nd 00:00:00" '+%s' 2>/dev/null || TZ="$1" date -d "$nd 00:00:00" '+%s'
  fi
}
zones_day() { TZ="$1" LC_ALL=C date -r "$2" "+$3" 2>/dev/null || TZ="$1" LC_ALL=C date -d "@$2" "+$3"; }

# zones_rows <window tz> <first date> <days>: one TSV row per closed time: start, end, reason (epochs, local to nothing).
zones_rows() {
  # From the day before: a closed time that began last evening (sat 22:00-06:00) still holds this morning.
  local wtz="$1" d="$2" n="$3" i=-1 noon wd from to r s e first
  noon="$(zones_epoch "$wtz" "$d" 12:00)" || return 1
  first="$(zones_epoch "$wtz" "$d" 00:00)" || return 1
  while [ "$i" -lt "$n" ]; do
    d="$(zones_day "$wtz" "$((noon + i * 86400))" '%Y-%m-%d')"
    wd="$(zones_day "$wtz" "$((noon + i * 86400))" '%a' | tr '[:upper:]' '[:lower:]')"
    jq -r --arg day "$wd" --arg date "$d" '
      def says: (.reason // ("\((.days // .dates // ["every day"]) | join(", ")) \(.from // "00:00")–\(.to // "24:00")"));
      (.deny // [])[] | select(((.days == null) or (.days | map(ascii_downcase | .[0:3]) | index($day)))
        and ((.dates == null) or (.dates | index($date))))
      | [(.from // "00:00"), (.to // "24:00"), says] | @tsv' "$WINDOW" 2>/dev/null |
      while IFS=$'\t' read -r from to r; do
        s="$(zones_epoch "$wtz" "$d" "$from")" || continue
        e="$(zones_epoch "$wtz" "$d" "$to")" || continue
        # from later than to: over midnight, the end is on the next day
        [ "$e" -gt "$s" ] || e="$(zones_epoch "$wtz" "$(zones_day "$wtz" "$((s + 86400))" '%Y-%m-%d')" "$to")" || continue
        [ "$e" -gt "$first" ] || continue   # over before the first day
        printf '%s\t%s\t%s\n' "$s" "$e" "$r"
      done
    i=$((i + 1))
  done | sort -n -u
}

# zones_cell <tz> <start> <end>: "Fri 12-11 15:00 - 24:00", the end with its day when it is another day.
zones_cell() {
  local a b; a="$(zones_day "$1" "$2" '%a %m-%d %H:%M')"
  b="$(zones_day "$1" "$3" '%a %m-%d %H:%M')"
  if [ "${a% *}" = "${b% *}" ]; then printf '%s - %s' "$a" "${b##* }"
  elif [ "${b##* }" = "00:00" ] && [ "$(zones_day "$1" "$(($3 - 60))" '%a %m-%d')" = "${a% *}" ]; then printf '%s - 24:00' "$a"
  else printf '%s - %s %s' "$a" "${b%% *}" "${b##* }"; fi
}

# zones_at <here tz> <HH:MM> <YYYY-MM-DD or empty: today> <zone>...: one moment of this machine's clock in every zone, and
# whether the deploy window is open then (IDEEN-23-cli-b #9). Read only.
zones_at() {
  local here="$1" at="$2" on="$3" e z rows="" why="" conf=false
  shift 3
  [ -n "$on" ] || { on="$(now_parts "$here")"; on="${on##* }"; }
  e="$(zones_epoch "$here" "$on" "$at")" || die_usage "\"$on $at\" is no time here"
  [ "$(zones_day "$here" "$e" '%Y-%m-%d %H:%M')" = "$on $at" ] || die_usage "\"$on $at\" is no time here (no such day, or skipped by a clock change)"
  for z in "$@"; do rows="$rows$z"$'\t'"$(zones_day "$z" "$e" '%a %Y-%m-%d %H:%M')"$'\n'; done
  if [ -f "$WINDOW" ]; then
    conf=true
    if declare -F agenda_window >/dev/null; then why="$(agenda_window "$e" | head -n 1)"; fi
  fi
  if [ "${json:-0}" = 1 ]; then
    printf '%s' "$rows" | jq -cRn --argjson e "$e" --arg h "$here" --arg l "$on $at" --argjson c "$conf" --arg w "$why" \
      '{at:$e, here:{zone:$h, local:$l}, zones:([inputs | select(length > 0) | split("\t") | {key:.[0], value:.[1]}] | from_entries),
        window:{configured:$c, closed:($w != ""), reason:(if $w == "" then null else $w end)}}'
    return 0
  fi
  echo "$on $at here ($here):"
  printf '%s' "$rows" | while IFS=$'\t' read -r z s; do printf '  %-24s %s\n' "$z" "$s"; done
  if [ "$conf" = false ]; then echo "  Deploy window: none set (deploys are allowed at any time)"
  elif [ -n "$why" ]; then echo "  Deploy window: CLOSED then ($why)"
  else echo "  Deploy window: open then"; fi
}

x_zones_main() {
  local zl="" days=7 wtz="" z="" rows="" first="" local_tz="" s="" e="" r="" cells="" hdr="" list=() at="" on=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --at) [[ "${2:-}" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || die_usage "--at takes a time: HH:MM"; at="$2"; shift ;;
      --date) [[ "${2:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die_usage "--date takes YYYY-MM-DD"; on="$2"; shift ;;
      --zones) [ -n "${2:-}" ] || die_usage "--zones takes names like Europe/Berlin,America/New_York"; zl="$2"; shift ;;
      --days) case "${2:-}" in ''|*[!0-9]*) die_usage "--days takes a number, 1 to 31" ;; esac; days="$2"; shift ;;
      *) die_usage "Usage: deploys zones [--zones <a,b,c>] [--days 7] [--json] | --at <HH:MM> [--date <YYYY-MM-DD>]" ;;
    esac
    shift
  done
  [ "$days" -ge 1 ] && [ "$days" -le 31 ] || die_usage "--days takes a number, 1 to 31"
  [ -n "$zl" ] || zl="$(jq -r 'if (.zones | type) == "array" then .zones | map(strings) | join(",") else empty end' "$CONFIG_DIR/zones.json" 2>/dev/null || true)"
  local_tz="${TZ:-}"
  if [ -z "$local_tz" ] && [ -L /etc/localtime ]; then local_tz="$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')"; fi
  [ -n "$local_tz" ] || local_tz=UTC
  [ -n "$zl" ] || { zl="$local_tz"; [ "$local_tz" = UTC ] || zl="$zl,UTC"; }
  IFS=',' read -r -a list <<<"$zl"
  [ "${#list[@]}" -le 6 ] || die_usage "At most 6 time zones side by side"
  for z in "${list[@]}"; do zones_valid "$z" || die_usage "\"$z\" is no time zone known here (like Europe/Berlin)"; done
  [ -z "$on" ] || [ -n "$at" ] || die_usage "--date goes with --at <HH:MM>"
  if [ -n "$at" ]; then zones_at "$local_tz" "$at" "$on" "${list[@]}"; return; fi
  if [ ! -f "$WINDOW" ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg z "$zl" '{configured:false, zones:($z | split(",")), closed:[]}'; else echo "No deploy window set ($WINDOW). Deploys are allowed at any time."; fi
    return 0
  fi
  jq -e 'type == "object"' "$WINDOW" >/dev/null 2>&1 || die "$WINDOW could not be read (see docs/SAFE-DEPLOY.md for the format)"
  wtz="$(jq -r '.tz // empty' "$WINDOW")"; [ -n "$wtz" ] || wtz="$local_tz"
  zones_valid "$wtz" || die "$WINDOW: \"tz\" must be a time zone like Europe/Berlin"
  first="$(now_parts "$wtz")"; first="${first##* }"
  rows="$(zones_rows "$wtz" "$first" "$days")" || die "Could not read the dates (date)"
  if [ "${json:-0}" = 1 ]; then
    printf '%s\n' "$rows" | while IFS=$'\t' read -r s e r; do
      [ -n "$s" ] || continue
      for z in "${list[@]}"; do printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$s" "$e" "$r" "$z" "$(zones_day "$z" "$s" '%Y-%m-%dT%H:%M')" "$(zones_day "$z" "$e" '%Y-%m-%dT%H:%M')"; done
    done | jq -cRn --arg z "$zl" --arg w "$wtz" --argjson d "$days" '[inputs | select(length > 0) | split("\t")]
      | {configured:true, windowZone:$w, days:$d, zones:($z | split(",")),
         closed:(group_by(.[0] + .[1]) | map({start:(.[0][0] | tonumber), end:(.[0][1] | tonumber), reason:.[0][2],
           local:(map({(.[3]):{from:.[4], to:.[5]}}) | add)}) | sort_by(.start))}'
    return 0
  fi
  echo "Closed times of the deploy window, next $days days (window.json read in $wtz):"
  [ -n "$rows" ] || { echo "  none: the window is open the whole time."; return 0; }
  {
    hdr=""; for z in "${list[@]}"; do hdr="$hdr$z"$'\t'; done; printf '%sreason\n' "$hdr"
    printf '%s\n' "$rows" | while IFS=$'\t' read -r s e r; do
      cells=""; for z in "${list[@]}"; do cells="$cells$(zones_cell "$z" "$s" "$e")"$'\t'; done
      printf '%s%s\n' "$cells" "$r"
    done
  } | table | sed 's/^/  /'
}
