# shellcheck shell=bash
# lib/x-bursts.sh — `deploys bursts [--days 90] [--factor 3] [--min 5] [--json]`: local days with far more deploys than
# usual, a deploy storm, with the failures and the projects of that day.
#
# The usual day is the median number of deploys on the days that had any in the period. A day is a burst when it had at
# least --factor times that and at least --min deploys (so one busy day in a quiet month is not a storm of two). Counted as
# `deploys digest` counts. `heatmap` shows every day; this names the outliers. Read-only. Sourced by deploys; uses
# journal_file, INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: bursts | days with far more deploys than usual (a deploy storm), with their failures and projects | deploys bursts [--days 90] [--factor 3] [--min 5] [--json]

# bursts_from <now> <days> <factor> <min>: stdin is the journal.
bursts_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson factor "$3" --argjson min "$4" "$INSIGHTS_JQ"'
    def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    [ lines($now; $days)[] | select(started or .result == "failed")
      | {day: (.t | strflocaltime("%Y-%m-%d")), d: started, f: (.result == "failed"), n: (.name // "" | clean)} ]
    | group_by(.day)
    | map({day: .[0].day, deploys: (map(select(.d)) | length), failures: (map(select(.f)) | length),
           projects: (map(select(.d) | .n) | unique)}) as $all
    | ($all | map(select(.deploys > 0) | .deploys) | med) as $usual
    | {days: $days, zone: ($now | zone), factor: $factor, min: $min, usualPerDay: $usual, activeDays: ($all | map(select(.deploys > 0)) | length),
       bursts: (if $usual == null then [] else
         [ $all[] | select(.deploys >= $min and .deploys >= $factor * $usual)
           | . + {projectCount: (.projects | length), projects: .projects[0:10]} ] | sort_by(.day) | reverse end)}'
}

bursts_print() {
  jq -r '
    "Deploy storms of the last \(.days) days (\(.zone)): \(.factor)x the usual day or more, at least \(.min) deploys",
    (if .usualPerDay == null then "  No deploys in the journal for this time."
     else "  Usually \(.usualPerDay) deploy(s) on a day with any (\(.activeDays) such days).",
       (if (.bursts | length) == 0 then "  No storm." else
         (.bursts[] | "  \(.day)  \(.deploys) deploy\(if .deploys == 1 then "" else "s" end), \(.failures) failure\(if .failures == 1 then "" else "s" end), \(.projectCount) project\(if .projectCount == 1 then "" else "s" end): \(.projects | join(", "))\(if .projectCount > 10 then " …" else "" end)") end) end)'
}

x_bursts_main() {
  local days=90 factor=3 min=5 jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --factor) case "${2:-}" in ''|*[!0-9]*|0|1) die_usage "--factor takes a whole number, 2 or more" ;; esac; [ $((10#$2)) -ge 2 ] || die_usage "--factor takes a whole number, 2 or more"; factor="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--min takes a number of deploys, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--min takes a number of deploys, 1 or more"; min="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys bursts [--days 90] [--factor 3] [--min 5] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "${#factor}" -le 3 ] && [ "${#min}" -le 5 ] || die_usage "--factor and --min: too large"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(bursts_from "$now" "$days" "$factor" "$min" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else bursts_print <<<"$out"; fi
}
