# shellcheck shell=bash
# lib/x-quiet-hours.sh — `deploys quiet-hours`: the hours of the week when nobody deployed in the last weeks, as
# `deploys freeze add` lines to copy (IDEEN-13 #6). Closing what is never used costs nothing and catches the one tired
# deploy at 2 a.m. Only shown: nothing is written to window.json.
#
#   deploys quiet-hours [--days 60] [--min-hours 3] [--json]
#   deploys quiet-hours --apply [--yes]      write them as closed times (deploys freeze add); without --yes only shown
#
# From the journal: every start and failure is put in its weekday and hour, read in the clock of window.json (its "tz")
# or this Mac's. Runs of at least --min-hours hours without one, per weekday (not across midnight), are the suggestions;
# the same run on several days becomes one line (mon,tue,wed). Fewer than 20 starts in the window: too little history,
# nothing is suggested. Sourced by deploys; uses journal_file, WINDOW, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: quiet-hours | the hours nobody deployed in the last weeks, as freeze add lines to copy (only shown) | deploys quiet-hours [--days 60] [--min-hours 3] [--apply [--yes]] [--json]

# quiet_hours_from <now> <days> <min hours>: stdin is the journal; times are read in the TZ of the environment.
# {days, samples, enough, runs:[{days:["mon",…], from:"01:00", to:"06:00", hours}]}
quiet_hours_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson min "$3" "$INSIGHTS_JQ"'
    ["mon","tue","wed","thu","fri","sat","sun"] as $wn
    | def hh: tostring | if length < 2 then "0" + . else . end;
    [ lines($now; $days)[] | select(started or .result == "failed")
      | (.t | strflocaltime("%u %H") | split(" ") | map(tonumber)) | {wd: .[0], h: .[1]} ] as $ev
    | ($ev | length) as $n
    | [ range(1; 8) as $d
        | ([ $ev[] | select(.wd == $d) | .h ] | unique) as $used
        # runs of free hours in this day: walk 0..24 and cut where an hour is used (24 closes the last run)
        | (reduce (range(0; 25)) as $h ({start: null, runs: []};
            if $h < 24 and ($used | index($h)) == null then (if .start == null then .start = $h else . end)
            elif .start != null then .runs += [{from: .start, to: $h}] | .start = null
            else . end)).runs[]
        | select(.to - .from >= $min)
        | {day: $wn[$d - 1], from: .from, to: .to} ]
    | group_by([.from, .to])
    | map({days: map(.day), from: (.[0].from | hh + ":00"), to: (.[0].to | hh + ":00"), hours: (.[0].to - .[0].from)})
    | sort_by([-(.days | length), -.hours, .from])
    | {days: $days, samples: $n, enough: ($n >= 20), runs: (if $n >= 20 then . else [] end)}'
}

quiet_hours_print() {  # stdin: quiet_hours_from's JSON; $1 the clock it was read in
  jq -r --arg clock "$1" '
    if .enough | not then "Too little history: \(.samples) start(s) in \(.days) days, 20 are needed for a suggestion."
    elif (.runs | length) == 0 then "No quiet hours: in the last \(.days) days something was deployed in every stretch of the week."
    else "Hours without a deploy in the last \(.days) days (\(.samples) starts; \($clock)). To close them, copy a line:",
      (.runs[] | "  deploys freeze add \(.days | join(",")) \(.from) \(.to) --reason \"quiet hours\"   # \(.hours) h")
    end'
}

x_quiet_hours_main() {
  local days=60 min=3 tz="" j out apply=0 yes=0 d fr to added=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --min-hours) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--min-hours takes 1 to 24" ;; esac; [ "$2" -le 24 ] || die_usage "--min-hours takes 1 to 24"; min="$2"; shift ;;
      --apply) apply=1 ;;
      --yes) yes=1 ;;
      *) die_usage "Usage: deploys quiet-hours [--days 60] [--min-hours 3] [--apply [--yes]] [--json]" ;;
    esac
    shift
  done
  [ ! -f "${WINDOW:-}" ] || tz="$(jq -r '.tz // empty | strings' "$WINDOW" 2>/dev/null)" || tz=""
  case "$tz" in *[!A-Za-z0-9/_+-]*) tz="" ;; esac
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  if [ -n "$tz" ]; then out="$(TZ="$tz" quiet_hours_from "$(date +%s)" "$days" "$min" < "$j")"
  else out="$(quiet_hours_from "$(date +%s)" "$days" "$min" < "$j")"; fi
  [ -n "$out" ] || die "Could not read the journal"
  if [ "$apply" = 1 ]; then
    [ "$(jq -r '.runs | length' <<<"$out")" != 0 ] || { quiet_hours_print "" <<<"$out"; return 0; }
    if [ "$yes" != 1 ]; then
      quiet_hours_print "$([ -n "$tz" ] && echo "the clock of window.json, $tz" || echo "this Mac's clock")" <<<"$out"
      echo "Write them all: deploys quiet-hours --apply --yes (a closed time makes deploys rarer, never more frequent)"
      return 0
    fi
    while IFS=$'\t' read -r d fr to; do
      # the same rule twice would only clutter window.json
      if [ -f "${WINDOW:-}" ] && jq -e --arg d "$d" --arg f "$fr" --arg t "$to" '(.deny // []) | any(((.days // []) | join(",")) == $d and .from == $f and (.to // "24:00") == $t)' "$WINDOW" >/dev/null 2>&1; then
        echo "Already closed: $d $fr-$to"; continue
      fi
      "$SELF" freeze add "$d" "$fr" "$to" --reason "quiet hours" >/dev/null || die "deploys freeze add $d $fr $to did not work; nothing more was written"
      echo "Closed: $d $fr-$to"; added=$((added + 1))
    done < <(jq -r '.runs[] | [(.days | join(",")), .from, .to] | @tsv' <<<"$out")
    echo "$added closed time(s) written to window.json (deploys freeze shows them, deploys freeze remove <n> takes one away)."
    return 0
  fi
  if [ "${json:-0}" = 1 ]; then jq -c --arg tz "$tz" '. + {tz:(if $tz == "" then null else $tz end)}' <<<"$out"
  else quiet_hours_print "$([ -n "$tz" ] && echo "the clock of window.json, $tz" || echo "this Mac's clock")" <<<"$out"; fi
}
