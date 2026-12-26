# shellcheck shell=bash
# lib/x-calendar.sh — `deploys calendar`: the closed times of the deploy window as an .ics calendar file.
#
#   deploys calendar [--days 30] [--out <file>] [--freezes-only]
#   deploys calendar --month [YYYY-MM] [--project <name>] [--json]
#
# --month shows one month on the terminal (this one without YYYY-MM): per day F (a freeze of deploy-center.json), x (a rule
# of window.json closes some or all of it, or a shared window has no open time that day) and D (a planned deploy), then a
# line per marked day. Days are compared as dates, each rule in its own zone; team files are read from their cached copy.
# Planned are the deploy-at plans and the daily jobs of `deploys agenda` that may deploy (those at most 31 days ahead).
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
# x-command: calendar | the deploy window, freezes and planned deploys: a month on the terminal, or an .ics file for the next days | deploys calendar [--month [YYYY-MM] [--project <name>] [--json]] | [--days 30] [--out <file>] [--freezes-only]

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

# calendar_month_json <YYYY-MM> <project or ""> <deny rules> <team freezes> <team windows> <planned>: the month as
# {month, project, days:[{date, weekday (1 = Monday), freeze:[], closed:[], noWindow:[], planned:[]}]}.
calendar_month_json() {
  jq -nc --arg ym "$1" --arg p "$2" --argjson deny "$3" --argjson fz "$4" --argjson wins "$5" --argjson plan "$6" '
    def day: . * 86400 | strftime("%Y-%m-%d");
    def wd: ["mon","tue","wed","thu","fri","sat","sun"][(. + 3) % 7];
    def mine($l): $p == "" or $l == null or ($l | index($p)) != null;
    def on($r; $d): ($r.days == null or ($r.days | map(tostring | ascii_downcase | .[0:3]) | index($d | wd)) != null)
      and ($r.dates == null or ($r.dates | index($d | day)) != null);
    def open($w; $d): any($w[]; (.from // "00:00") as $f | (.to // "24:00") as $t
      | ($f != $t and on(.; $d)) or ($f > $t and $t > "00:00" and on(.; $d - 1)));
    # deploys compares the names of a local rule without case
    def denies($l): $p == "" or $l == null or ($l | map(ascii_downcase) | index($p | ascii_downcase)) != null;
    # what a rule closes on day $d; one over midnight also closes the morning after
    def shut($d): (.from // "00:00") as $f | (.to // "24:00") as $t | {reason:(.reason // null)} as $r
      | if $f <= $t then select($f < $t and on(.; $d)) | {from:$f, to:$t} + $r
        else (select(on(.; $d)) | {from:$f, to:"24:00"} + $r), (select($t > "00:00" and on(.; $d - 1)) | {from:"00:00", to:$t} + $r) end;
    ($ym + "-01T12:00:00Z" | fromdateiso8601 / 86400 | floor) as $first
    | {month:$ym, project:(if $p == "" then null else $p end),
       days:[range($first; $first + 31) as $d | ($d | day) as $date | select($date | startswith($ym))
         | {date:$date, weekday:((($d + 3) % 7) + 1),
            freeze:[$fz[] | select(mine(.projects) and ((.from // "0000-01-01") | tostring | .[0:10]) <= $date
                      and $date <= ((.to // "9999-12-31") | tostring | .[0:10]))],
            closed:[$deny[] | select(denies(.projects)) | shut($d)],
            noWindow:[$wins[] | select(mine([.project]) and (.excepted // 0) <= $d * 86400 and (open(.window; $d) | not)) | .project],
            planned:[$plan[] | select((.at | strflocaltime("%Y-%m-%d")) == $date and ($p == "" or ((if .only then (.only | index($p)) != null
                        else .name == $p or .name == null end) and ((.exclude // []) | index($p)) == null)))
                      | {time:(.at | strflocaltime("%H:%M")), what}]}]}'
}

# calendar_month_print: stdin is calendar_month_json's answer; a grid, then one line per marked day.
calendar_month_print() {
  jq -r '
    def clean: tostring | gsub("[\\x00-\\x1f]"; " ") | .[0:60];
    def pad($n): . + (" " * ($n - length));
    def names: (.[0:3] | join(", ")) + (if length > 3 then " and \(length - 3) more" else "" end);
    def marks: (if (.freeze | length) > 0 then "F" else "" end) + (if (.closed | length) + (.noWindow | length) > 0 then "x" else "" end)
      + (if (.planned | length) > 0 then "D" else "" end);
    . as $m | ($m.days[0].weekday - 1) as $lead
    | ([range(0; $lead) | ""] + [$m.days[] | "\(.date[8:10]) \(marks)"]) as $cells
    | "\($m.month)\(if $m.project then "  " + ($m.project | clean) else "" end)",
      (["Mon","Tue","Wed","Thu","Fri","Sat","Sun"] | map(pad(8)) | add | sub(" +$"; "")),
      (range(0; $cells | length; 7) as $i | $cells[$i:$i + 7] | map(pad(8)) | add | sub(" +$"; "")),
      "F freeze   x closed by a window   D planned deploy",
      "",
      ($m.incomplete // [] | .[] | "Incomplete, its freezes and windows are missing: \(clean)"),
      (if all($m.days[]; marks == "") then (if ($m.incomplete // []) == [] then "Nothing closed or planned in this month." else empty end)
       else $m.days[] | select(marks != "") | "\(.date) \(["Mon","Tue","Wed","Thu","Fri","Sat","Sun"][.weekday - 1])  "
         + ([ (.freeze[] | "freeze" + (if .reason then ": " + (.reason | clean) else "" end)
                + (if .projects and $m.project == null then " (" + (.projects | names | clean) + ")" else "" end)),
              (.closed[] | "closed \(.from)–\(.to)" + (if .reason then ": " + (.reason | clean) else "" end)),
              (if (.noWindow | length) > 0 then "no deploy window (\(.noWindow | names | clean))" else empty end),
              (.planned[] | "\(.time) \(.what | clean)") ] | unique | join("; ")) end)'
}

# calendar_month <YYYY-MM> <project>: reads the sources and shows the month.
calendar_month() {
  local ym="$1" p="$2" f deny='[]' eff='{}' fz='[]' wins='[]' plan='[]' raw at m
  f="${WINDOW:-$CONFIG_DIR/window.json}"
  if [ -s "$f" ]; then
    deny="$(jq -c 'if type == "object" then [(.deny // [])[] | select(type == "object")] else error("") end' "$f" 2>/dev/null)" \
      || die "$f is not a JSON object: deploys freeze shows what is wrong"
  fi
  if declare -F team_effective >/dev/null; then
    local TEAM_MONTH_YEAR="${ym%%-*}"   # holidays of the month asked for, not only of the years around today
    : "$TEAM_MONTH_YEAR"  # read by team_year in lib/teamholidays.sh (tells shellcheck it is used)
    eff="$(DEPLOYS_NO_GITHUB=1 team_effective)" || die "Could not work out the team config (see above), so its freezes are unknown"
    fz="$(jq -c '[.projects // {} | to_entries[] | .key as $k | (.value.freeze.value // [])[] | {k:$k} + del(.source)]
      | group_by(del(.k)) | map((.[0] | del(.k)) + {projects:(map(.k) | unique)})' <<<"$eff")" || die "The shared freezes could not be read"
    wins="$(jq -c "${POLICY_EXTRAS_JQ-}"' . as $all | [.projects // {} | to_entries[] | .key as $k | .value.window.value // empty | select((type == "object" and has("deny")) | not)
      | {project:$k, window:[if type == "array" then .[] else . end | select(type == "object")],
         excepted:([{exceptions:($all.projects[$k].exceptions.value // [] | arrays)} | ext($k; 0).exceptions[] | select(.rule == "window") | .end // 0] | max // 0)}]' <<<"$eff")" || die "The shared windows could not be read"
  fi
  if declare -F deployat_load >/dev/null; then
    plan="$(deployat_load | jq -c '[.[] | {at, name, what:"deploy \(.platform):\(.name)"}]')" || die "The planned deploys could not be read"
  fi
  if declare -F x_agenda_main >/dev/null; then
    if raw="$(json=1 x_agenda_main --days 31 2>/dev/null)" && m="$(jq -c '[.runs[]? | select(.deploys and (.skipped | not) and .kind != "deploy-at") | {at, name:null, what}
      + ([.what | scan("--only ([^ )]+)") | .[0]] as $o | if ($o | length) > 0 then {only:$o} else {} end)
      + {exclude:[.what | scan("--exclude ([^ )]+)") | .[0]]}]' <<<"$raw" 2>/dev/null)"; then
      plan="$(jq -c --argjson m "${m:-[]}" '. + $m' <<<"$plan")"
    else echo "Warning: the daily jobs could not be read (deploys agenda); only deploy-at plans are marked." >&2; fi
  fi
  at="$(calendar_month_json "$ym" "$p" "$deny" "$fz" "$wins" "$plan")" || die "The month could not be worked out"
  # A shared file that was never read leaves its freezes out: said, never shown as an open month.
  local unread; unread="$(jq -c '[.sources // [] | .[] | select((.found | not) and .error != null) | "\(.repo): \(.error)"]' <<<"$eff")" || unread='[]'
  at="$(jq -c --argjson u "$unread" '. + {incomplete:$u}' <<<"$at")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$at"; else calendar_month_print <<<"$at"; fi
}

x_calendar_main() {
  local days=30 out="" tz="" f src runs='[]' only="" now off sw='[]' raw got planned=31 month="" project="" ics=""
  local usage="Usage: deploys calendar [--month [YYYY-MM] [--project <name>] [--json]] | [--days 30] [--out <file>] [--freezes-only]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --month) month=now; case "${2:-}" in ''|--*) ;; *) month="$2"; shift ;; esac ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a name"; project="$2"; shift ;;
      --days) ics=1; case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --out) ics=1; [ -n "${2:-}" ] || die_usage "--out takes a file name"; out="$2"; shift ;;
      --freezes-only) ics=1; only=1 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  if [ -n "$month" ]; then
    [ -z "$ics" ] || die_usage "--month does not go with --days, --out or --freezes-only. $usage"
    [ "$month" != now ] || { month="$(now_parts | awk '{print $NF}')"; month="${month%-*}"; }
    [[ "$month" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || die_usage "--month takes YYYY-MM, such as 2027-05"
    calendar_month "$month" "${project#*:}"; return
  fi
  [ -z "$project" ] || die_usage "--project goes with --month. $usage"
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
