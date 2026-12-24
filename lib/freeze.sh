# shellcheck shell=bash
# lib/freeze.sh — `deploys freeze`: set and show the deploy window (window.json) without editing JSON.
#
#   deploys freeze [status] [--json]            the closed times, and whether deploys are closed now
#   deploys freeze add <days> <from> [<to>] [--reason "why"]   e.g.  freeze add fri 15:00
#   deploys freeze add <date>[,<date>] [<from> [<to>]]          e.g.  freeze add 2026-12-24 (the whole day)
#   deploys freeze remove <n> | --match "fri 15:00"   take away rule n (the numbers `freeze` shows), or the one that matches
#   deploys freeze import <calendar.ics> [--dry-run]   closed dates from a calendar (all-day and timed events)
#   deploys freeze clear                        no closed times at all
#   deploys freeze ics                          the closed times of window.json and the shared freezes of deploy-center.json
#                                               (quietDays too) as a calendar (.ics) to subscribe to or import; reads only
#
# <days>: mon..sun (also full names), a list (fri,sat), a range (mon-fri), weekend, weekdays or daily.
# <from>/<to>: 15, 15:00 or 9:30; <to> is 24:00 when left out. Only the "deny" list of window.json is
# written; its other keys (tz, ...) stay. Sourced by deploys; uses die, atomic_write, file_lock,
# window_json, WINDOW, WINDOW_LINT and json from there. Starts nothing: it only edits a file.

# freeze_time <t>: "9", "09", "9:30", "15:00" to HH:MM (24:00 is the end of the day); fails for anything else.
freeze_time() {
  local t="${1:-}" h m
  case "$t" in
    [0-9]|[0-9][0-9]) h="$t"; m=00 ;;
    [0-9]:[0-9][0-9]|[0-9][0-9]:[0-9][0-9]) h="${t%%:*}"; m="${t##*:}" ;;
    *) return 1 ;;
  esac
  h=$((10#$h)); m=$((10#$m))
  if [ "$h" -eq 24 ] && [ "$m" -eq 0 ]; then echo "24:00"; return 0; fi
  [ "$h" -le 23 ] && [ "$m" -le 59 ] || return 1
  printf '%02d:%02d\n' "$h" "$m"
}

# freeze_day <name>: mon..sun from a day's name (first three letters, any case); fails for anything else.
freeze_day() {
  local d; d="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
  case "$d" in
    mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday) echo "${d:0:3}" ;;
    *) return 1 ;;
  esac
}

# freeze_days <spec>: the days of a rule as a JSON array ([] means every day).
freeze_days() {
  local spec a b days="mon tue wed thu fri sat sun" list="" part
  spec="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
  case "$spec" in
    daily|all|every|everyday) echo '[]'; return 0 ;;
    weekend|weekends) echo '["sat","sun"]'; return 0 ;;
    weekday|weekdays) echo '["mon","tue","wed","thu","fri"]'; return 0 ;;
    "") return 1 ;;
  esac
  local parts=()
  IFS=, read -r -a parts <<<"$spec"
  for part in "${parts[@]}"; do
    case "$part" in
      *-*)
        a="$(freeze_day "${part%%-*}")" && b="$(freeze_day "${part#*-}")" || return 1
        # A range may wrap past Sunday (fri-mon).
        local seq=() started="" d
        for d in $days $days; do
          [ -n "$started" ] || [ "$d" = "$a" ] && started=1
          [ -z "$started" ] || seq+=("$d")
          [ -z "$started" ] || [ "$d" != "$b" ] || break
        done
        for d in "${seq[@]}"; do list="$list $d"; done ;;
      *) a="$(freeze_day "$part")" || return 1; list="$list $a" ;;
    esac
  done
  # In week order, once each.
  local picked=() d
  for d in $days; do case " $list " in *" $d "*) picked+=("$d") ;; esac; done
  [ "${#picked[@]}" -gt 0 ] || return 1
  printf '%s\n' "${picked[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))'
}

# freeze_dates <spec>: "2026-12-24" or a list of dates as {"dates":[...]}; fails for anything that is no date.
freeze_dates() {
  jq -nce --arg s "${1:-}" '($s | split(",") | map(select(. != ""))) as $d
    | if ($d | length) > 0 and ($d | all(. as $x | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") and ((($x + "T12:00:00Z") | fromdateiso8601 | strftime("%Y-%m-%d")) == $x)))
      then {dates:($d | unique)} else empty end' 2>/dev/null
}

# freeze_add_json <window.json text> <days json> <from> <to> <reason>: the file with one more deny rule.
# <days json>: the weekdays as an array ([] is every day), or {"dates":[...]}.
freeze_add_json() {
  jq -c --argjson days "$2" --arg from "$3" --arg to "$4" --arg reason "$5" '
    (if type == "object" then . else error("not an object") end)
    | .deny = ((.deny // []) + [ ({from:$from, to:$to}
        + (if ($days | type) == "object" then $days elif ($days | length) > 0 then {days:$days} else {} end)
        + (if $reason != "" then {reason:$reason} else {} end)) ])' <<<"$1"
}

# freeze_remove_json <window.json text> <n>: the file without rule n (1-based); fails when there is none.
freeze_remove_json() {
  jq -c --argjson n "$2" '
    if (.deny // [] | length) < $n or $n < 1 then error("no such rule") else .deny |= (to_entries | map(select(.key != ($n - 1)) | .value)) end' <<<"$1"
}

# freeze_view <window.json text or empty> <window_json answer>: status as JSON.
freeze_view() {
  local file="${1:-}" w="$2"
  [ -n "$file" ] || file='{}'
  jq -nc --argjson f "$file" --argjson w "$w" --arg path "$WINDOW" '
    {file:$path, configured:($w.configured // false), closedNow:($w.denied // false), reason:($w.reason // null),
     now:($w.now // null), tz:($f.tz // null),
     rules:(($f.deny // []) | to_entries | map({n:(.key + 1), days:(.value.days // null), from:(.value.from // "00:00"),
        to:(.value.to // "24:00"), reason:(.value.reason // null)} + (if .value.dates then {dates:.value.dates} else {} end)
        + (if .value.projects then {projects:.value.projects} else {} end)))}'
}

# freeze_ics_events <file>: "<start>\t<end>\t<summary>\t<repeats 0|1>\t<start TZID>\t<end TZID>" per event. Folded lines
# are joined, CRLF dropped.
freeze_ics_events() {
  awk '
    { sub(/\r$/, "") }
    /^[ \t]/ { if (n > 0) line[n] = line[n] substr($0, 2); next }
    { line[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        l = line[i]; u = toupper(l)
        if (u == "BEGIN:VEVENT") { s = ""; e = ""; t = ""; r = 0; sz = ""; ez = ""; inev = 1; continue }
        if (u == "END:VEVENT") { if (inev && s != "") printf "%s\t%s\t%s\t%d\t%s\t%s\n", s, e, t, r, sz, ez; inev = 0; continue }
        if (!inev) continue
        c = index(l, ":"); if (c == 0) continue
        key = toupper(substr(l, 1, c - 1)); val = substr(l, c + 1)
        z = ""; if (match(key, /;TZID=[^;]*/)) { z = substr(l, RSTART + 6, RLENGTH - 6); gsub(/"/, "", z) }
        sub(/;.*/, "", key)
        if (key == "DTSTART") { s = val; sz = z } else if (key == "DTEND") { e = val; ez = z }
        else if (key == "SUMMARY") { gsub(/\\[nN,;]/, " ", val); gsub(/\t/, " ", val); t = val }
        else if (key == "RRULE" || key == "RDATE") r = 1
      }
    }' "$1"
}

# freeze_ics_conv <YYYYMMDDTHHMMSS> <from zone> <to zone or "" for this Mac>: the same moment in the other zone,
# YYYYMMDDTHHMMSS; nothing when a zone is unknown to date.
freeze_ics_conv() {
  local v="$1" e d="${1:0:4}-${1:4:2}-${1:6:2} ${1:9:2}:${1:11:2}:${1:13:2}"
  [[ "$v" =~ ^[0-9]{8}T[0-9]{6}$ ]] && [[ "$2" =~ ^[A-Za-z0-9_+/-]{1,64}$ ]] || return 0
  [ -z "$3" ] || [[ "$3" =~ ^[A-Za-z0-9_+/-]{1,64}$ ]] || return 0
  # An unknown zone falls back to UTC without a word in date: such a zone is not converted.
  [ "$2" = UTC ] || [ -e "/usr/share/zoneinfo/$2" ] || return 0
  e="$(TZ="$2" date -j -f '%Y-%m-%d %H:%M:%S' "$d" '+%s' 2>/dev/null || TZ="$2" date -d "$d" '+%s' 2>/dev/null)" || return 0
  if [ -n "$3" ]; then TZ="$3" date -r "$e" '+%Y%m%dT%H%M%S' 2>/dev/null || TZ="$3" date -d "@$e" '+%Y%m%dT%H%M%S' 2>/dev/null || true
  else date -r "$e" '+%Y%m%dT%H%M%S' 2>/dev/null || date -d "@$e" '+%Y%m%dT%H%M%S' 2>/dev/null || true; fi
}

# freeze_ics_localize <events TSV> <window zone or "">: timed events in UTC (Z) or in another TZID than the window's are
# moved into the window's zone (New York 20:00 is Berlin 02:00 the next day), so they close their own hours there.
freeze_ics_localize() {
  local s e t r sz ez s2 e2
  # \x1f, not a tab: read joins two tabs in a row, and an event without an end would shift its fields.
  while IFS=$'\x1f' read -r s e t r sz ez; do
    [ -n "$s" ] || continue
    case "$s" in *Z) sz=UTC; s="${s%Z}" ;; esac
    case "$e" in *Z) ez=UTC; e="${e%Z}" ;; esac
    s2=""; e2=""
    if [ -n "$sz" ] && [ "$sz" != "$2" ]; then
      s2="$(freeze_ics_conv "$s" "$sz" "$2")"
      [ -z "$e" ] || e2="$(freeze_ics_conv "$e" "${ez:-$sz}" "$2")"
    fi
    if [ -n "$s2" ] && { [ -z "$e" ] || [ -n "$e2" ]; }; then s="$s2"; e="$e2"
    else
      # A zone this Mac does not know (an Outlook name) stays as written and would close the wrong hours: say so.
      [ -z "$sz" ] || [ "$sz" = UTC ] || [ "$sz" = "$2" ] || echo "Warning: the calendar zone \"$sz\" is not known here; \"$t\" is read in the window's own zone." >&2
      [ "$sz" != UTC ] || s="${s}Z"; [ "$ez" != UTC ] || e="${e}Z"; fi   # not converted: as before
    printf '%s\t%s\t%s\t%s\n' "$s" "$e" "$t" "$r"
  done < <(tr '\t' '\037' <<<"$1")
}

# freeze_ics_rules <events TSV> <today YYYY-MM-DD>: deny rules (JSON array). All-day events close their days (the end is
# exclusive); a timed event of one day closes those hours; a longer one, or one in UTC (Z) that could not be moved into
# the window's zone (freeze_ics_localize), closes whole days: the safe side wins. Events that ended before today and repeating events are left out.
freeze_ics_rules() {
  jq -Rsc --arg today "$2" '
    def iso: "\(.[0:4])-\(.[4:6])-\(.[6:8])";
    def days($a; $b): [range(($a + "T00:00:00Z" | fromdateiso8601); ($b + "T00:00:00Z" | fromdateiso8601); 86400) | strftime("%Y-%m-%d")];
    [split("\n")[] | select(. != "") | split("\t")
     | select((.[3] // "0") == "0" and (.[0] | test("^[0-9]{8}(T[0-9]{6}Z?)?$")))
     | (.[0]) as $s | (.[1] // "") as $e | (.[2] // "") as $t
     | ($s | length > 8) as $timed | ($s | endswith("Z")) as $utc
     | ($s[0:8] | iso) as $sd
     | (if ($e | test("^[0-9]{8}")) then ($e[0:8] | iso) else "" end) as $ed0
     | (if $timed and $ed0 > $sd and ($e | test("^[0-9]{8}T0000[0-9]{2}Z?$")) then (($ed0 + "T00:00:00Z" | fromdateiso8601 - 86400) | strftime("%Y-%m-%d")) else $ed0 end) as $ed
     | ($ed != $ed0) as $midnight
     | (if $timed then
          (if $ed == "" or $ed <= $sd then [$sd] else days($sd; $ed) + [$ed] end)
        else (if $ed > $sd then days($sd; $ed) else [$sd] end) end) as $d
     | ($d | .[0:366]) as $dd
     | select(($dd | last) >= $today)
     | {dates:$dd}
       + (if $timed and ($utc | not) and ($dd | length) == 1 then {from:"\($s[9:11]):\($s[11:13])", to:(if $ed == $sd and ($midnight | not) then "\($e[9:11]):\($e[11:13])" else "24:00" end)} else {} end)
       + (if ($t | gsub("[\u0000-\u001f]"; "") | .[0:120]) != "" then {reason:($t | gsub("[\u0000-\u001f]"; "") | .[0:120])} else {} end)
     | select((.from // "") != (.to // "") or .from == null)]' <<<"$1"
}

freeze_print() {  # stdin: freeze_view JSON
  jq -r '
    def days: if .days == null then "every day" else (.days | join(",")) end;
    (if (.rules | length) == 0 then "No closed times set. Deploys are allowed at any time.\nClose one: deploys freeze add fri 15:00"
     else "Closed times (\(.file)):",
          (.rules[] | "  \(.n). \(if .dates then (.dates | if length > 3 then "\(.[0]) … \(.[-1]) (\(length) days)" else join(",") end) else days end) \(.from)-\(.to)\(if .projects then "  only \(.projects | join(", "))" else "" end)\(if .reason then "  (\(.reason))" else "" end)"),
          (if .closedNow then "Closed now: \(.reason). Deploys need --force \"why\"." else "Open now." end) end)'
}

freeze_main() {
  local sub="${1:-status}" cur="" w
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    status|show|list)
      [ "$#" -eq 0 ] || die "Usage: deploys freeze [status] [--json]"
      [ -f "$WINDOW" ] && { cur="$(jq -c . "$WINDOW" 2>/dev/null)" || die "$WINDOW could not be read (see docs/SAFE-DEPLOY.md for the format)"; }
      w="$(window_json)" || exit 2
      if [ "${json:-0}" = 1 ]; then freeze_view "$cur" "$w"; else freeze_view "$cur" "$w" | freeze_print; fi ;;
    add)
      local spec="${1:-}" from="" to="" reason="" allday="" days f t
      local usage="Usage: deploys freeze add <days|date> <from> [<to>] [--all-day] [--reason \"why\"]  (for example: freeze add fri 15:00, freeze add 2026-12-24)"
      [ -n "$spec" ] || die "$usage"
      shift
      if [ "$#" -gt 0 ] && [ "${1:0:1}" != - ]; then from="$1"; shift; fi
      if [ "$#" -gt 0 ] && [ "${1:0:1}" != - ]; then to="$1"; shift; fi
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --all-day) allday=1 ;;
          --reason) [ "$#" -ge 2 ] || die_usage "--reason needs the reason"; reason="$2"; shift ;;
          --reason=*) reason="${1#--reason=}" ;;
          *) die "Unknown option $1. $usage" ;;
        esac
        shift
      done
      [ -z "$allday" ] || [ -z "$from" ] || die "--all-day goes without a time"
      case "$spec" in
        # A date closes the whole day unless a time is given.
        [0-9][0-9][0-9][0-9]-*) days="$(freeze_dates "$spec")" || die "\"$spec\" is no date: use YYYY-MM-DD, or a list of them"; [ -n "$from" ] || from=0 ;;
        *) [ -z "$allday" ] || from=0
           [ -n "$from" ] || die "$usage"
           days="$(freeze_days "$spec")" || die "\"$spec\" is no day: use mon..sun, a list (fri,sat), a range (mon-fri), weekend, weekdays, daily or a date" ;;
      esac
      f="$(freeze_time "$from")" || die "\"$from\" is no time: use 15, 15:00 or 9:30"
      t="24:00"; [ -z "$to" ] || t="$(freeze_time "$to")" || die "\"$to\" is no time: use 15, 15:00 or 9:30"
      [ "$f" != "24:00" ] || die "24:00 is the end of a day: as <from> it would close nothing. Use 00:00 of the next day."
      [ "$f" != "$t" ] || die "from and to are the same time: that closes nothing (or everything). Leave <to> out to close until midnight."
      reason="$(printf '%s' "$reason" | tr -d '\000-\037' | jq -Rrs '.[0:120]')"   # whole characters in any locale, as import does
      freeze_write add "$days" "$f" "$t" "$reason"
      freeze_main status ;;
    import)
      local ics="${1:-}" dry=0 tsv rules before
      [ -n "$ics" ] || die "Usage: deploys freeze import <calendar.ics> [--dry-run]"
      shift; [ "${1:-}" != --dry-run ] || { dry=1; shift; }
      [ "$#" -eq 0 ] || die "Usage: deploys freeze import <calendar.ics> [--dry-run]"
      [ -f "$ics" ] && [ -r "$ics" ] || die "Usage: deploys freeze import <calendar.ics>: $ics was not found"
      [ "$(wc -c < "$ics")" -le 5000000 ] || die "$ics is too big for a calendar of closed days (5 MB at most)"
      grep -qi '^BEGIN:VCALENDAR' "$ics" || die "$ics is no calendar (.ics): no BEGIN:VCALENDAR. Nothing was changed."
      tsv="$(freeze_ics_localize "$(freeze_ics_events "$ics")" "$( [ -f "$WINDOW" ] && jq -r '.tz // "" | if type == "string" then . else "" end' "$WINDOW" 2>/dev/null || true)")"
      rules="$(freeze_ics_rules "$tsv" "$(now_parts | cut -d' ' -f3)")" || die "$ics could not be read as a calendar. Nothing was changed."
      before="$( [ -f "$WINDOW" ] && jq -c '.deny // []' "$WINDOW" 2>/dev/null || echo '[]')"
      rules="$(jq -c --argjson b "$before" '[.[] | select(. as $r | ($b | map(del(.reason)) | index($r | del(.reason))) == null)] | reduce .[] as $r ([]; if (map(del(.reason)) | index($r | del(.reason))) == null then . + [$r] else . end)' <<<"$rules")"
      local nrep; nrep="$(printf '%s\n' "$tsv" | awk -F'\t' '$4 == 1' | wc -l | tr -d ' ')"
      [ "$nrep" = 0 ] || echo "Left out: $nrep repeating event(s) (RRULE): add those days by hand with deploys freeze add."
      echo "$(jq length <<<"$rules") new closed time(s) from $ics."
      if [ "$dry" = 1 ] || [ "$(jq length <<<"$rules")" = 0 ]; then jq -r '.[] | "  \(.dates | join(",")) \(.from // "")-\(.to // "")  \(.reason // "")"' <<<"$rules"; return 0; fi
      freeze_write import "$rules"
      freeze_main status ;;
    remove|rm)
      if [ "${1:-}" = --match ]; then
        local m="${2:-}" md mf=""
        [ "$#" -eq 2 ] && [ -n "$m" ] || die "Usage: deploys freeze remove --match \"fri 15:00\"  (the days or date, and the start if several rules share them)"
        case "$m" in *\ *) mf="$(freeze_time "${m#* }")" || die "\"${m#* }\" is no time: use 15, 15:00 or 9:30" ;; esac
        case "${m%% *}" in
          [0-9][0-9][0-9][0-9]-*) md="$(freeze_dates "${m%% *}")" || die "\"${m%% *}\" is no date (YYYY-MM-DD)" ;;
          *) md="$(freeze_days "${m%% *}")" || die "\"${m%% *}\" is no day" ;;
        esac
        [ -f "$WINDOW" ] || die "No closed times set ($WINDOW)."
        freeze_write match "$md" "$mf" "$m"
        freeze_main status; return 0
      fi
      case "${1:-}" in ''|*[!0-9]*) die "Usage: deploys freeze remove <n> | --match \"fri 15:00\"  (the numbers deploys freeze shows)" ;; esac
      [ -f "$WINDOW" ] || die "No closed times set ($WINDOW)."
      freeze_write remove "$1"
      freeze_main status ;;
    clear)
      [ "$#" -eq 0 ] || die "Usage: deploys freeze clear"
      if [ ! -f "$WINDOW" ]; then echo "No closed times set."; return 0; fi
      freeze_write clear
      freeze_main status ;;
    ics) [ "$#" -eq 0 ] || die "Usage: deploys freeze ics  (prints a calendar; > freezes.ics)"; freeze_ics ;;
    *) die "Usage: deploys freeze [status] [--json] | add <days|date> <from> [<to>] [--reason \"why\"] | import <calendar.ics> [--dry-run] | remove <n> | clear | ics" ;;
  esac
}

# freeze_ics: window.json's rules (a weekly or daily repeat for days, one event per date) and the freezes of the team
# config (each once, with the projects it holds), as an iCalendar file on stdout (CRLF lines, RFC 5545). Writes nothing.
freeze_ics() {
  local w='{}' team='[]' today
  [ ! -f "$WINDOW" ] || w="$(jq -c 'if type == "object" then . else {} end' "$WINDOW" 2>/dev/null)" || die "$WINDOW could not be read"
  if declare -F team_effective >/dev/null; then
    team="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null | jq -c '[.projects | to_entries[] | .key as $p | (.value.freeze.value // [])[] | {p:$p} + .]
      | group_by(del(.p, .source)) | map(.[0] + {projects:(map(.p) | unique)} | del(.p))' 2>/dev/null)" || team='[]'
    [ -n "$team" ] || team='[]'
  fi
  today="$(now_parts | cut -d' ' -f3)"
  jq -rn --argjson w "$w" --argjson team "$team" --arg today "$today" --arg stamp "$(date -u +%Y%m%dT%H%M%SZ)" '
    def esc: tostring | gsub("[\\\\]"; "\\\\") | gsub("(?<c>[;,])"; "\\\(.c)") | gsub("[\\r\\n]+"; " ") | .[0:200];
    def d8: gsub("-"; "");
    def addday: (. + "T00:00:00Z" | fromdateiso8601 + 86400 | gmtime | strftime("%Y-%m-%d"));
    def hm: gsub(":"; "") + "00";
    def zone($tz): if $tz == null or $tz == "" then "" else ";TZID=" + $tz end;
    def ev($uid; $lines): "BEGIN:VEVENT", "UID:" + $uid + "@deploycenter.app", "DTSTAMP:" + $stamp, $lines[], "END:VEVENT";
    def span($d; $from; $to; $tz):
      if ($from // "00:00") == "00:00" and ($to // "24:00") == "24:00" then ["DTSTART;VALUE=DATE:" + ($d | d8), "DTEND;VALUE=DATE:" + ($d | addday | d8)]
      else ["DTSTART" + zone($tz) + ":" + ($d | d8) + "T" + (($from // "00:00") | hm),
            (if ($to // "24:00") == "24:00" then "DTEND" + zone($tz) + ":" + ($d | addday | d8) + "T000000"
             elif $to < ($from // "00:00") then "DTEND" + zone($tz) + ":" + ($d | addday | d8) + "T" + ($to | hm)
             else "DTEND" + zone($tz) + ":" + ($d | d8) + "T" + ($to | hm) end)] end;
    def byday: {"mon":"MO","tue":"TU","wed":"WE","thu":"TH","fri":"FR","sat":"SA","sun":"SU"};
    def first($days): [range(0; 7) as $i | ($today + "T00:00:00Z" | fromdateiso8601 + $i * 86400 | gmtime) | (strftime("%a") | ascii_downcase | .[0:3]) as $wd
      | select(($days | length) == 0 or ($days | index($wd))) | strftime("%Y-%m-%d")][0];
    ($w.tz // null) as $tz
    | "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//deploys freeze ics//EN", "CALSCALE:GREGORIAN", "X-WR-CALNAME:Deploy freezes",
      (($w.deny // []) | to_entries[] | .key as $i | .value as $r
        | ("Deploys closed" + (if $r.reason then ": " + ($r.reason | esc) else "" end) + (if $r.projects then " (" + ($r.projects | join(", ") | esc) + ")" else "" end)) as $sum
        | if ($r.dates // null) != null then ($r.dates[] as $d | ev("window-\($i)-\($d)"; span($d; $r.from; $r.to; $tz) + ["SUMMARY:" + $sum]))
          else ev("window-\($i)"; span(first($r.days // []); $r.from; $r.to; $tz)
            + [if (($r.days // []) | length) == 0 then "RRULE:FREQ=DAILY" else "RRULE:FREQ=WEEKLY;BYDAY=" + ([$r.days[] | byday[.]] | join(",")) end, "SUMMARY:" + $sum]) end),
      ($team | to_entries[] | .key as $i | .value as $f
        | ($f.from | tostring) as $a | ($f.to // $f.from | tostring) as $b
        | ("Deploy freeze" + (if $f.reason then ": " + ($f.reason | esc) else "" end) + " (" + ($f.projects | join(", ") | esc) + ")") as $sum
        | ev("team-\($i)-\($a | d8 | gsub("[^0-9T]"; ""))";
            (if ($a | length) == 10 then ["DTSTART;VALUE=DATE:" + ($a | d8)] else ["DTSTART" + zone($f.tz // "UTC") + ":" + ($a[0:10] | d8) + "T" + ($a[11:16] | hm)] end)
            + (if ($b | length) == 10 then ["DTEND;VALUE=DATE:" + ($b | addday | d8)] else ["DTEND" + zone($f.tz // "UTC") + ":" + ($b[0:10] | d8) + "T" + ($b[11:16] | hm)] end)
            + ["SUMMARY:" + $sum])),
      "END:VCALENDAR"' | awk '{ printf "%s\r\n", $0 }'
}

# freeze_same_rule <window.json text> <days json> <from> <to>: the number of a rule that closes exactly those times
# for every project (whatever its reason), or nothing. A rule with "projects" closes only those: it is another rule.
freeze_same_rule() {
  jq -r --argjson w "$2" --arg from "$3" --arg to "$4" '
    ($w | if type == "object" then [[], (.dates | sort)] else [sort, []] end) as $k
    | [(.deny // []) | to_entries[] | select([((.value.days // []) | sort), ((.value.dates // []) | sort)] == $k
      and (.value.from // "00:00") == $from and (.value.to // "24:00") == $to and .value.projects == null) | .key + 1][0] // empty' <<<"$1" 2>/dev/null
}

# freeze_match <window.json text> <days json> <from or "">: the numbers of the rules of those days (from that time on).
freeze_match() {
  jq -r --argjson w "$2" --arg from "$3" '
    ($w | if type == "object" then [[], (.dates | sort)] else [sort, []] end) as $k
    | (.deny // []) | to_entries[] | select([((.value.days // []) | sort), ((.value.dates // []) | sort)] == $k
      and ($from == "" or (.value.from // "00:00") == $from)) | .key + 1' <<<"$1" 2>/dev/null
}

# freeze_write add <days json> <from> <to> <reason> | remove <n> | clear | import <rules>: window.json under a lock.
# The work runs in a subshell, so that the lock is given back on every way out, a die included.
freeze_write() {
  local locked="" rc=0
  config_lock "$WINDOW"; locked=1
  ( freeze_write_locked "$@" ) || rc=$?
  [ -z "$locked" ] || file_unlock "$WINDOW"
  [ "$rc" = 0 ] || exit "$rc"
}

freeze_write_locked() {
  local op="$1" cur='{}' new="" what="" n
  if [ -f "$WINDOW" ]; then
    cur="$(jq -c . "$WINDOW" 2>/dev/null)" || die "$WINDOW could not be read: not changed (see docs/SAFE-DEPLOY.md for the format)"
  fi
  case "$op" in
    add)
      what="$(jq -r 'if type == "object" then .dates | join(",") elif length == 0 then "every day" else join(",") end' <<<"$2") $3-$4"
      # A script that runs twice must not pile up rules and shift the numbers `remove` takes.
      n="$(freeze_same_rule "$cur" "$2" "$3" "$4")" || n=""
      if [ -n "$n" ]; then echo "Already closed: $what is rule $n. Nothing was added."; return 0; fi
      # `|| new=""`: a jq error must reach the message below, not end the script under set -e.
      new="$(freeze_add_json "$cur" "$2" "$3" "$4" "$5" 2>/dev/null)" || new="" ;;
    remove) new="$(freeze_remove_json "$cur" "$2" 2>/dev/null)" || new="" ;;
    # Looked up under the same lock as it is removed: the numbers cannot move in between.
    match)
      n="$(freeze_match "$cur" "$2" "$3")" || n=""
      case "$n" in
        '') die "No rule matches \"$4\" (deploys freeze shows the rules)" ;;
        *$'\n'*) die "Several rules match \"$4\" (numbers ${n//$'\n'/, }): name the start time too, or remove by number" ;;
      esac
      new="$(freeze_remove_json "$cur" "$n" 2>/dev/null)" || new="" ;;
    clear) new="$(jq -c '.deny = []' <<<"$cur" 2>/dev/null)" || new="" ;;
    import) new="$(jq -c --argjson r "$2" '(if type == "object" then . else error("not an object") end) | .deny = ((.deny // []) + $r)' <<<"$cur" 2>/dev/null)" || new="" ;;
  esac
  if [ -z "$new" ]; then
    case "$op" in remove) die "There is no rule $2 (deploys freeze shows the numbers)" ;; *) die "$WINDOW is not a JSON object: not changed" ;; esac
  fi
  jq . <<<"$new" | atomic_write "$WINDOW" || die "Could not write $WINDOW"
  # Opening a closed time leaves a line in the team journal: who, how many rules before and after. [dc-task:3121039225]
  case "$op" in remove|match|clear) ! declare -F rule_trace >/dev/null || rule_trace "freeze $op" "$(jq '.deny // [] | length' <<<"$cur") rule(s)" "$(jq '.deny // [] | length' <<<"$new") rule(s)" ;; esac
  [ "$op" != add ] || echo "Closed: $what${5:+ ($5)}"
}

# window_test_main <when> [--json]: `deploys window test "fri 16:00"` — would the deploy window be open then, and which
# rule closes it. <when>: "fri 16:00" (the next Friday, today included; "next fri" leaves today out), "16:00" or
# "today 16:00", "tomorrow 16:00", or "2026-12-24 16:00". The time is
# read in the window's own "tz" when it has one, as the window reads the clock. Exit 1 when closed (--json: always 0).
window_test_main() {
  local when="" tz np today d t day w
  while [ "$#" -gt 0 ]; do
    case "$1" in -*) die_usage "Usage: deploys window test \"fri 16:00\" | \"16:00\" | \"2026-12-24 16:00\" [--json]" ;; *) [ -z "$when" ] || die_usage "The time goes in quotes: deploys window test \"fri 16:00\""; when="$1" ;; esac
    shift
  done
  [ -n "$when" ] || die_usage "Usage: deploys window test \"fri 16:00\" | \"16:00\" | \"2026-12-24 16:00\" [--json]"
  tz=""; [ ! -f "$WINDOW" ] || tz="$(jq -r '.tz // empty' "$WINDOW" 2>/dev/null || true)"
  [[ -z "$tz" || "$tz" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || die "$WINDOW: \"tz\" must be a time zone like Europe/Berlin"
  np="$(now_parts "$tz")"; today="${np##* }"
  w="$(printf '%s' "$when" | tr '[:upper:]' '[:lower:]' | sed 's/^ *//; s/ *$//')"
  local skip=0
  case "$w" in next\ *) w="${w#next }"; skip=1 ;; esac
  case "$w" in
    today\ *) d="$today"; t="${w#* }" ;;
    tomorrow\ *) d="$(jq -nr --arg t "$today" '(($t + "T12:00:00Z") | fromdateiso8601) + 86400 | strftime("%Y-%m-%d")')"; t="${w#* }" ;;
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\ *) d="${w%% *}"; t="${w#* }" ;;
    [a-z][a-z][a-z]*\ *) day="$(printf '%s' "${w%% *}" | cut -c1-3)"; t="${w#* }"
      case "$day" in mon|tue|wed|thu|fri|sat|sun) ;; *) die_usage "\"${w%% *}\" is no day (mon to sun)" ;; esac
      d="$(jq -nr --arg t "$today" --arg day "$day" --argjson s "$skip" '[range($s; $s + 7) | (($t + "T12:00:00Z") | fromdateiso8601) + . * 86400
        | select(strftime("%a") | ascii_downcase == $day) | strftime("%Y-%m-%d")][0]')" ;;
    *) d="$today"; t="$w" ;;
  esac
  t="$(freeze_time "$t")" || die_usage "\"$when\": the time is HH:MM (fri 16:00, 16:00 or 2026-12-24 16:00)"
  [ "$t" != "24:00" ] || die_usage "24:00 is the end of a day: use 00:00 of the next one"
  day="$(jq -nr --arg d "$d" '($d + "T12:00:00Z") | fromdateiso8601? // empty | strftime("%a") | ascii_downcase')"
  [ -n "$day" ] || die_usage "\"$d\" is no date (YYYY-MM-DD)"
  local r='{"denied":false,"configured":false}'
  if [ -f "$WINDOW" ]; then
    r="$(jq -c --arg day "$day" --arg time "$t" --arg date "$d" "$WINDOW_RULE" "$WINDOW" 2>/dev/null)" || die "$WINDOW could not be read (see docs/SAFE-DEPLOY.md for the format)"
  fi
  r="$(jq -c --arg at "$d $t" --arg tz "$tz" '. + {at:$at, tz:(if $tz == "" then null else $tz end)} | del(.now)' <<<"$r")"
  if [ "${json:-0}" = 1 ]; then echo "$r"; return 0; fi
  if [ "$(jq -r .configured <<<"$r")" != true ]; then echo "Open at $day $d $t: no deploy window set ($WINDOW)."
  elif [ "$(jq -r .denied <<<"$r")" = true ]; then echo "Closed at $day $d $t${tz:+ ($tz)}: $(jq -r .reason <<<"$r"). A deploy then needs --force \"why\"."
  else echo "Open at $day $d $t${tz:+ ($tz)}: no rule in $WINDOW applies."; fi
  [ "$(jq -r .denied <<<"$r")" != true ]
}

# name_denied <name> [<reason the window for all is closed>]: why this project must not start now, or nothing:
# the shared window of deploy-center.json, a window.json rule that names projects (not asked when the
# window for all is closed: said already), or a lock. Fails when window.json cannot be read.
name_denied() {
  local why w
  why="$(team_window_denied "$1")"
  if [ -z "$why" ] && [ -z "${2:-}" ]; then
    w="$(window_json "$1")" || return 1
    [ "$(echo "$w" | jq -r .denied)" != true ] || why="the deploy window says \"$(echo "$w" | jq -r .reason)\" for it"
  fi
  [ -n "$why" ] || why="$(lock_denied "$1")"
  [ -z "$why" ] || echo "$why"
}
