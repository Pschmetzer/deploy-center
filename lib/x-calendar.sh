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

# calendar_off <epoch> <tz>: minutes east of UTC at that moment.
calendar_off() {
  local z m
  z="$(TZ="$2" LC_ALL=C date -r "$1" '+%z' 2>/dev/null || TZ="$2" LC_ALL=C date -d "@$1" '+%z' 2>/dev/null)" || return 1
  [[ "$z" =~ ^[+-][0-9]{4}$ ]] || return 1
  m=$(( 10#${z:1:2} * 60 + 10#${z:3:2} )); [ "${z:0:1}" = - ] && m=$(( -m )); echo "$m"
}

# calendar_switches <tz> <offsets>: [[epoch, minutes before, minutes after]] of each change of the zone (summer time)
# between two of the noons of calendar_offsets, to the minute.
calendar_switches() {
  local d a b lo hi mid out=""
  while read -r d a b; do
    [ -n "$d" ] || continue
    lo=$(( d * 86400 - 43200 )); hi=$(( d * 86400 + 43200 ))
    while [ $(( hi - lo )) -gt 60 ]; do
      mid=$(( (lo + hi) / 120 * 60 ))
      if [ "$(calendar_off "$mid" "$1")" = "$a" ]; then lo=$mid; else hi=$mid; fi
    done
    out="${out}[$hi,$a,$b]"$'\n'
  done <<<"$(jq -r 'to_entries | sort_by(.key) as $e | range(1; $e | length) as $i | select($e[$i].value != $e[$i-1].value)
    | "\($e[$i].key + "T00:00:00Z" | fromdateiso8601 / 86400) \($e[$i-1].value) \($e[$i].value)"' <<<"$2")"
  printf '%s' "$out" | jq -sc .
}

# calendar_from <now> <days> <tz or ""> [runs] [offsets] [switches]: stdin is window.json (or empty); runs is the "runs" array of
# `deploys agenda --json` (default none). The calendar, lines separated by CR LF.
calendar_from() {
  jq -rs --argjson now "$1" --argjson days "$2" --arg tz "$3" --argjson runs "${4:-[]}" --argjson off "${5:-"{}"}" --argjson sw "${6:-[]}" '
    def esc: gsub("\\\\"; "\\\\") | gsub(";"; "\\;") | gsub(","; "\\,") | gsub("[\\r\\n]+"; " ");
    def hm($t): ($t | split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber));
    # the offset of that local time: the noon one of its day, or by the side of a change nearby
    def offat($d; $min): ($d * 86400 + $min * 60) as $t | $off[$d * 86400 | strftime("%Y-%m-%d")] as $noon
      | ([$sw[] | select((.[0] - $t | fabs) < 129600)][0]) as $s
      | if $s == null then $noon elif $t - $s[1] * 60 < $s[0] then $s[1] else $s[2] end;
    def stamp($d; $min): ($d * 86400 + $min * 60) as $t | offat($d; $min) as $o
      | if $tz != "" and ($o | type) == "number" then ($t - $o * 60 | strftime("%Y%m%dT%H%M%SZ")) else ($t | strftime("%Y%m%dT%H%M%S")) end;
    # the same moment as an epoch (floating times as UTC), to keep what has not ended yet
    def ep($d; $min): offat($d; $min) as $o | $d * 86400 + $min * 60 - (if $tz != "" and ($o | type) == "number" then $o * 60 else 0 end);
    # the uid comes from when the rule closes, not from its place in the list
    def hash: reduce (tojson | explode[]) as $c (0; (. * 31 + $c) % 1000000007);
    # RFC 5545: lines of 75 bytes at most, the rest on lines that start with a space
    def fold: reduce (explode[] | [.] | implode) as $c ({out: [], cur: "", n: 0};
        ($c | utf8bytelength) as $b | if .n + $b > 75 then {out: (.out + [.cur]), cur: (" " + $c), n: (1 + $b)} else .cur += $c | .n += $b end)
      | .out[], .cur;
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
        | { uid: "freeze-\([$r.from, $r.to, $r.days, $r.dates] | hash)-\($date)@deploy-center.invalid",
            start: stamp($d; $a), end: (if $b > $a then stamp($d; $b) else stamp($d + 1; $b) end),
            text: ($r.reason // "closed by the deploy window" | tostring) } ]
      # the same rule twice is one event
      | reduce .[] as $x ({seen: {}, list: []}; if .seen[$x.uid] then . else .seen[$x.uid] = true | .list += [$x] end) | .list as $ev
    | [ $runs[]? | select(type == "object" and (.at | type) == "number" and (.skipped | not))
        | { uid: "run-\(.kind)-\(.at)@deploy-center.invalid", start: (.at | strftime("%Y%m%dT%H%M%SZ")), end: (.at + 900 | strftime("%Y%m%dT%H%M%SZ")),
            kind: (.kind // "run" | tostring), text: ((.what // "" | tostring) + (if .windowClosed then " (the deploy window would refuse it: \(.windowClosed))" else "" end)) } ] as $rv
    | ( "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//deploys calendar//EN", "CALSCALE:GREGORIAN",
        ( $ev[] | "BEGIN:VEVENT", "UID:\(.uid)", "DTSTAMP:\($dtstamp)", "DTSTART:\(.start)", "DTEND:\(.end)",
          "SUMMARY:Deploys closed", "DESCRIPTION:\(.text | .[0:120] | esc)", "TRANSP:OPAQUE", "END:VEVENT" ),
        ( $rv[] | "BEGIN:VEVENT", "UID:\(.uid)", "DTSTAMP:\($dtstamp)", "DTSTART:\(.start)", "DTEND:\(.end)",
          "SUMMARY:Deploy Center: \(.kind | .[0:40] | esc)", "DESCRIPTION:\(.text | .[0:160] | esc)", "TRANSP:TRANSPARENT", "END:VEVENT" ),
        "END:VCALENDAR" ) | fold' | sed 's/$/\r/'
}

x_calendar_main() {
  local days=30 out="" tz="" f src runs='[]' only="" now off sw='[]' raw got planned=31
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
    [ "$days" -ge 31 ] || planned="$days"
    raw="$(json=1 x_agenda_main --days "$planned" 2>/dev/null)" || true
    got=""; [ -z "$raw" ] || got="$(jq -c '.runs // []' <<<"$raw" 2>/dev/null)" || got=""
    if [ -n "$got" ]; then runs="$got"; else echo "Warning: the planned runs could not be read (deploys agenda); only the closed times are in the calendar." >&2; fi
  fi
  now="$(date +%s)"; off='{}'
  [ "${DEPLOYS_TESTING:-}" != 1 ] || [ -z "${DEPLOYS_NOW:-}" ] || ! declare -F team_now >/dev/null || now="$(team_now)"   # a fixed clock in tests
  if [ -n "$tz" ]; then
    off="$(calendar_offsets "$((now - 86400))" "$((days + 3))" "$tz")"
    sw="$(calendar_switches "$tz" "$off")"
  fi
  if [ -n "$out" ]; then
    calendar_from "$now" "$days" "$tz" "$runs" "$off" "$sw" < "$src" | atomic_write "$out" || die "Could not write $out"
    echo "Wrote $out (the closed times of the next $days days$([ "$runs" = '[]' ] || { echo -n ' and the planned runs'; [ "$days" -le 31 ] || echo -n ' of the next 31'; }))."
  else
    calendar_from "$now" "$days" "$tz" "$runs" "$off" "$sw" < "$src"
  fi
}
