# shellcheck shell=bash
# lib/x-calendar.sh — `deploys calendar`: the closed times of the deploy window as an .ics calendar file.
#
#   deploys calendar [--days 30] [--out <file>] [--freezes-only]
#
# Reads the "deny" rules of window.json (the same file `deploys freeze` edits) and writes one event per closed
# period for the next --days days (default 30, at most 366): "Deploys closed" with the reason or the rule as its text.
# The times are the window's own local times: with a "tz" each is turned into UTC (offset of that zone on that day,
# so calendars that do not know the zone and a change to summer time on the way read them right); without one they are
# floating times. Import it
# into a calendar, or serve it, so a team sees the freezes next to its other plans. `deploys freeze import` reads
# such a file the other way. Without --out the file goes to the terminal; --out writes it atomically.
# The planned runs of `deploys agenda` (the daily deploy, prepare, deploy-at, the nightly check; at most the next 31 days)
# are events too, 15 minutes each in UTC, "Deploy Center: <kind>"; a skipped day is left out. --freezes-only leaves them out.
# Read-only for the deploy side: nothing is deployed or changed. Sourced by deploys; uses WINDOW, atomic_write, die.
# x-command: calendar | the closed times of the deploy window and the planned runs as an .ics file for the next days | deploys calendar [--days 30] [--out <file>] [--freezes-only]

# calendar_offsets <now> <days> <tz>: {"YYYY-MM-DD": minutes east of UTC} of the zone at noon of each day; {} when the
# zone is unknown to this Mac's date.
calendar_offsets() {
  local d=$(( $1 / 86400 )) i=0 t z out=""
  while [ "$i" -lt "$2" ]; do
    t=$(( (d + i) * 86400 + 43200 ))
    z="$(TZ="$3" LC_ALL=C date -r "$t" '+%F %z' 2>/dev/null || TZ="$3" LC_ALL=C date -d "@$t" '+%F %z' 2>/dev/null)" || { echo '{}'; return 0; }
    out="$out$z"$'\n'; i=$((i + 1))
  done
  printf '%s' "$out" | jq -Rn '[inputs | select(test("^[0-9-]{10} [+-][0-9]{4}$")) | split(" ") | {key: .[0],
    value: (((.[1][1:3] | tonumber) * 60 + (.[1][3:5] | tonumber)) * (if .[1][0:1] == "-" then -1 else 1 end))}] | from_entries'
}

# calendar_from <now> <days> <tz or ""> [runs] [offsets]: stdin is window.json (or empty); runs is the "runs" array of
# `deploys agenda --json` (default none). The calendar, lines separated by CR LF.
calendar_from() {
  jq -rs --argjson now "$1" --argjson days "$2" --arg tz "$3" --argjson runs "${4:-[]}" --argjson off "${5:-"{}"}" '
    def esc: gsub("\\\\"; "\\\\") | gsub(";"; "\\;") | gsub(","; "\\,") | gsub("[\\r\\n]+"; " ");
    def hm($t): ($t | split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber));
    def stamp($d; $min): ($d * 86400 + $min * 60) as $t | ($d * 86400 | strftime("%Y-%m-%d")) as $k
      | if $tz != "" and ($off[$k] | type) == "number" then ($t - $off[$k] * 60 | strftime("%Y%m%dT%H%M%SZ")) else ($t | strftime("%Y%m%dT%H%M%S")) end;
    # the same moment as an epoch (floating times as UTC), to keep what has not ended yet
    def ep($d; $min): ($d * 86400 | strftime("%Y-%m-%d")) as $k | $d * 86400 + $min * 60 - (if $tz != "" and ($off[$k] | type) == "number" then $off[$k] * 60 else 0 end);
    ["mon","tue","wed","thu","fri","sat","sun"] as $wn
    | (.[0] // {}) as $w | ($w.deny // []) as $deny | ($now / 86400 | floor) as $today
    | ($now | strftime("%Y%m%dT%H%M%SZ")) as $dtstamp
    # One day either side: "today" is the local day of the window, which west of UTC is often the UTC day before.
    | [ range(-1; $days + 1) as $o | ($today + $o) as $d | ($d * 86400 | strftime("%Y-%m-%d")) as $date | $wn[($d + 3) % 7] as $wd
        | $deny | to_entries[] | . as $e | $e.value as $r
        | select(($r | type) == "object")
        | select(if ($r.dates // null) != null then (($r.dates | index($date)) != null) else true end)
        # as WINDOW_RULE: "Sat" is sat, and an empty list is no day
        | select(if ($r.days // null) != null then (($r.days | map(tostring | ascii_downcase | .[0:3]) | index($wd)) != null) else true end)
        | (hm($r.from // "00:00")) as $a | (hm($r.to // "24:00")) as $b
        # from what ended within the last day (sat 22:00-06:00 still shows on Sunday) to what starts within the days asked
        | (if $b > $a then ep($d; $b) else ep($d + 1; $b) end) as $endT
        | select($endT > $now - 86400 and ep($d; $a) < $now + $days * 86400)
        | { uid: "freeze-\($e.key + 1)-\($date)@deploy-center.invalid",
            start: stamp($d; $a), end: (if $b > $a then stamp($d; $b) else stamp($d + 1; $b) end),
            text: ($r.reason // "closed by the deploy window") } ] as $ev
    | [ $runs[]? | select(type == "object" and (.at | type) == "number" and (.skipped | not))
        | { uid: "run-\(.kind)-\(.at)@deploy-center.invalid", start: (.at | strftime("%Y%m%dT%H%M%SZ")), end: (.at + 900 | strftime("%Y%m%dT%H%M%SZ")),
            kind: (.kind // "run" | tostring), text: ((.what // "" | tostring) + (if .windowClosed then " (the deploy window would refuse it: \(.windowClosed))" else "" end)) } ] as $rv
    | ( "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//deploys calendar//EN", "CALSCALE:GREGORIAN",
        ( $ev[] | "BEGIN:VEVENT", "UID:\(.uid)", "DTSTAMP:\($dtstamp)", "DTSTART:\(.start)", "DTEND:\(.end)",
          "SUMMARY:Deploys closed", "DESCRIPTION:\(.text | esc | .[0:120])", "TRANSP:OPAQUE", "END:VEVENT" ),
        ( $rv[] | "BEGIN:VEVENT", "UID:\(.uid)", "DTSTAMP:\($dtstamp)", "DTSTART:\(.start)", "DTEND:\(.end)",
          "SUMMARY:Deploy Center: \(.kind | esc | .[0:40])", "DESCRIPTION:\(.text | esc | .[0:160])", "TRANSP:TRANSPARENT", "END:VEVENT" ),
        "END:VCALENDAR" )' | sed 's/$/\r/'
}

x_calendar_main() {
  local days=30 out="" tz="" f src runs='[]' only="" now off
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file name"; out="$2"; shift ;;
      --freezes-only) only=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys calendar [--days 30] [--out <file>] [--freezes-only]" ;;
    esac
    shift
  done
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  f="${WINDOW:-$CONFIG_DIR/window.json}"; src=/dev/null
  if [ -s "$f" ]; then
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 || die "$f is not a JSON object: deploys freeze shows what is wrong"
    src="$f"; tz="$(jq -r '.tz // "" | if test("^[A-Za-z0-9_+/-]{1,64}$") then . else "" end' "$f")"
  fi
  if [ -z "$only" ] && declare -F x_agenda_main >/dev/null; then
    runs="$(json=1 x_agenda_main --days "$([ "$days" -le 31 ] && echo "$days" || echo 31)" 2>/dev/null | jq -c '.runs // []' 2>/dev/null)" || runs='[]'
    [ -n "$runs" ] || runs='[]'
  fi
  now="$(date +%s)"; off='{}'
  [ -z "$tz" ] || off="$(calendar_offsets "$((now - 86400))" "$((days + 2))" "$tz")"
  if [ -n "$out" ]; then
    calendar_from "$now" "$days" "$tz" "$runs" "$off" < "$src" | atomic_write "$out" || die "Could not write $out"
    echo "Wrote $out (the closed times of the next $days days$([ "$runs" = '[]' ] || echo ' and the planned runs'))."
  else
    calendar_from "$now" "$days" "$tz" "$runs" "$off" < "$src"
  fi
}
