# shellcheck shell=bash
# lib/forecast.sh — `deploys forecast [--json]`: the build cost of this month so far and where it ends, with a warning near
# the limit of `deploys budget`. An estimate: Vercel's billing says what was spent, the journal says who deployed how often,
# so the spend is shared by deploys and projected by the days left. Render has no billing API: its projects only get counts.
# Sourced by deploys; uses budget_spent, budget_json (lib/plan.sh), journal_file, table, die.

# forecast_from <now epoch> <spent usd or "null"> <limit usd or "null"> <warn percent>: stdin is the journal.
forecast_from() {
  jq -cRs --argjson now "$1" --argjson spent "$2" --argjson limit "$3" --argjson warn "$4" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    ($now | strftime("%Y-%m")) as $ym
    | ($now | strftime("%d") | tonumber) as $day
    | ($day - 1) as $cov   # the spend covers the complete days up to yesterday (deploys costs)
    | ($now | gmtime) as $g
    | (([$g[0], $g[1], 1, 0, 0, 0, 0, 0] | mktime) as $first
       | ((if $g[1] == 11 then [$g[0] + 1, 0, 1, 0, 0, 0, 0, 0] else [$g[0], $g[1] + 1, 1, 0, 0, 0, 0, 0] end) | mktime) as $next
       | (($next - $first) / 86400 | round)) as $dim
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now and (.t | strftime("%Y-%m")) == $ym and started) ] as $d
    | ($d | group_by([.platform, .name]) | map({platform:.[0].platform, name:.[0].name, deploys:length})) as $per
    | ($per | map(select(.platform | ascii_downcase == "vercel") | .deploys) | add // 0) as $vn
    | (if $spent == null or $cov == 0 then null else (($spent / $cov * $dim) * 100 | round) / 100 end) as $proj
    # The day the budget is reached at this pace (IDEEN-12 E #40): only when the forecast passes it; a past day means
    # it is already reached.
    | (if $limit == null or $spent == null or $proj == null or $proj <= $limit or $spent <= 0 then null
       else ([((($limit * $cov / $spent) | ceil)), $dim] | min) as $rd
         | ([$g[0], $g[1], $rd, 12, 0, 0, 0, 0] | mktime | strftime("%Y-%m-%d")) end) as $reach
    | { uncertain:($day <= 3), month:$ym, day:$day, daysInMonth:$dim, spentUsd:$spent, projectedUsd:$proj, limitUsd:$limit,
        budgetReachedOn:$reach,
        warning:(if $limit == null or $proj == null then null
                 elif $proj > $limit then "over"
                 elif $proj >= $limit * $warn / 100 then "near" else null end),
        projects:($per | map(. + {estimateUsd:(if ($spent != null and $cov > 0 and $vn > 0 and (.platform | ascii_downcase) == "vercel")
                                              then ((($spent / $vn * .deploys) / $cov * $dim) * 100 | round) / 100 else null end)})
                       | sort_by([-.deploys, .name])) }'
}

forecast_print() {  # stdin: forecast JSON
  jq -r '
    "Forecast for \(.month) (day \(.day) of \(.daysInMonth)), an estimate",
    "  Spent so far: \(if .spentUsd == null then "unknown (Vercel billing could not be read)" else "$\(.spentUsd)" end)",
    "  End of month: \(if .projectedUsd == null then "unknown\(if .day == 1 and .spentUsd != null then " (the first day of the month: no complete day to project from)" else "" end)" else "about $\(.projectedUsd)\(if .uncertain then " (still very uncertain: only \(.day) day(s) of the month)" else "" end)" end)\(if .limitUsd != null then " of the $\(.limitUsd) budget" else " (no budget set: deploys budget set 50)" end)",
    (if .warning == "over" then "  WARNING: the forecast is over the budget\(if .budgetReachedOn != null then (if (.budgetReachedOn[8:10] | tonumber) < .day then ": it is reached already" else "; at this pace it is reached on \(.budgetReachedOn)" end) else "" end)." elif .warning == "near" then "  Warning: the forecast is close to the budget." else empty end),
    # the reason with the warning (IDEEN-4 #89): the project with the most deploys this month, its share of them
    (if .warning != null and (.projects | length) > 0 then (.projects | map(.deploys) | add) as $all | .projects[0]
       | "  Mostly from \(.platform)/\(.name): \(.deploys) of \($all) deploy\(if $all == 1 then "" else "s" end) this month\(if .estimateUsd != null then ", about $\(.estimateUsd)" else "" end)." else empty end),
    "  Per project (deploys this month, share of the spend by deploys):",
    (.projects[] | "    \(.platform)/\(.name): \(.deploys) deploy\(if .deploys == 1 then "" else "s" end)\(if .estimateUsd != null then ", about $\(.estimateUsd)" else "" end)")'
}

forecast_main() {
  local warn=80 spent limit out j
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--warn takes a percent of the budget, 1 or more" ;; esac; warn="$2"; shift ;;
      *) die "Unknown option $1. Usage: deploys forecast [--warn 80] [--json]" ;;
    esac
    shift
  done
  # budget_spent lives in lib/plan.sh, which deploys loads only for the commands that put a price on builds.
  declare -F budget_spent >/dev/null || load_savings
  spent="$(budget_spent | jq -c '.spentUsd')"; [ -n "$spent" ] || spent=null
  limit=null; [ ! -f "$BUDGET" ] || limit="$(jq -c '.monthlyUsd | numbers' "$BUDGET" 2>/dev/null)" || die "$BUDGET could not be read (not JSON): fix it or set the budget again (deploys budget set 50)"; [ -n "$limit" ] || limit=null
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(forecast_from "$(date +%s)" "$spent" "$limit" "$warn" < "$j")"
  if [ "${json:-0}" = 1 ]; then echo "$out" | jq .; else echo "$out" | forecast_print; fi
  [ "$(echo "$out" | jq -r '.warning // ""')" != over ] || exit 1
}
