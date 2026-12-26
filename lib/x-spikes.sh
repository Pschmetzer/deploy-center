# shellcheck shell=bash
# lib/x-spikes.sh — `deploys spikes`: days on which one project built far more often than it usually does (IDEEN-4 #94,
# cost outliers per project). `deploys bursts` looks at all projects of a day together; this looks at each one against
# its own normal, so a quiet project that suddenly built twelve times shows even when the total looks harmless.
#
#   deploys spikes [--days 30] [--factor 3] [--min 4] [--json]
#
# From the journal: a project's starts per local day. A day is a spike when it has at least --min starts and at least
# --factor times the project's median of the days it built at all. Exit 1 when there is one (for cron). Reads only.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: spikes | days on which one project built far more often than its own normal (journal; exit 1 when found) | deploys spikes [--days 30] [--factor 3] [--min 4] [--json]

# spikes_from <now> <days> <factor> <min>: stdin is the journal.
# {days, factor, min, spikes:[{project, day, starts, median}]}
spikes_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson factor "$3" --argjson min "$4" "$INSIGHTS_JQ"'
    def median: sort | if length == 0 then 0 elif length % 2 == 1 then .[length / 2 | floor] else ((.[length / 2 - 1] + .[length / 2]) / 2) end;
    [ lines($now; $days)[] | select(started) | {project: "\((.platform // "?"))/\((.name // "?"))", day: (.t | strflocaltime("%Y-%m-%d"))} ]
    | group_by(.project)
    | map(group_by(.day) | map({project: .[0].project, day: .[0].day, starts: length}) as $d
        | ($d | map(.starts) | median) as $m
        | $d[] | select(.starts >= $min and .starts >= $factor * $m) | . + {median: $m})
    | sort_by([-.starts, .day])
    | {days: $days, zone: ($now | zone), factor: $factor, min: $min, spikes: .}'
}

x_spikes_main() {
  local days=30 factor=3 min=4 j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --factor) case "${2:-}" in ''|*[!0-9]*|0|1) die_usage "--factor takes a whole number, 2 or more" ;; esac; factor="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--min takes a number of starts, 1 or more" ;; esac; min="$2"; shift ;;
      *) die_usage "Usage: deploys spikes [--days 30] [--factor 3] [--min 4] [--json]" ;;
    esac
    shift
  done
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(spikes_from "$(date +%s)" "$days" "$factor" "$min" < "$j")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r '
    if (.spikes | length) == 0 then "No project built more than \(.factor) times its usual in a day (last \(.days) days, \(.zone))."
    else "Days a project built far more than usual (last \(.days) days, \(.zone)):",
      (.spikes[] | "  \(.day)  \(.project): \(.starts) starts, usually \(.median) a day it builds")
    end' <<<"$out"; fi
  [ "$(jq '.spikes | length' <<<"$out")" = 0 ]
}
