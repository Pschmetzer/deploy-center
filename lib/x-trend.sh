# shellcheck shell=bash
# lib/x-trend.sh — `deploys trend [<project>] [--days 30] [--json]`: one line per project, deploys a day as a sparkline
# (▁▂▃▄▅▆▇█), oldest day first, and a second line under it with ! on the days that had a failure.
#
# Counted as `deploys digest` counts (a "deploy" is a line with the result live or a journaled start; "failed" is a
# failure) and in UTC, as the journal writes it. Read-only: the journal is only read. Sourced by deploys; uses
# journal_file, INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: trend | deploys a day as a sparkline per project, failures marked below | deploys trend [<project>] [--days 30] [--json]

# trend_from <now> <days> <project>: stdin is the journal. {days, rows:[{platform, name, deploys, failures, perDay:[n…], failDays:[0|1…]}]}
# oldest day first; at most 20 rows, the busiest first.
trend_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    ($now / 86400 | floor) as $today | ($today - $days + 1) as $start
    | [ lines($now; $days + 1)[] | select($project == "" or ((.name // "") | tostring) == $project)
        | {p: (.platform // "" | clean), n: (.name // "" | clean), d: (.t / 86400 | floor), s: started, f: (.result == "failed")}
        | select(.d >= $start and (.s or .f)) ] as $ev
    | { days: $days,
        rows: ($ev | group_by([.p, .n]) | map(. as $g
              | {platform: $g[0].p, name: $g[0].n, deploys: ($g | map(select(.s)) | length), failures: ($g | map(select(.f)) | length),
                 perDay: [range($start; $today + 1) as $d | $g | map(select(.d == $d and .s)) | length],
                 failDays: [range($start; $today + 1) as $d | if ($g | map(select(.d == $d and .f)) | length) > 0 then 1 else 0 end]})
              | sort_by([-.deploys, .name]) | .[0:20]),
        hidden: ([($ev | group_by([.p, .n]) | length) - 20, 0] | max) }'
}

trend_print() {
  jq -r '
    def bar($n; $max): if $n == 0 then "·" else (["▁","▂","▃","▄","▅","▆","▇","█"] | .[((($n * 8 / $max) | ceil) - 1) | if . < 0 then 0 elif . > 7 then 7 else . end]) end;
    "Deploys a day, the last \(.days) days (UTC), oldest first",
    (if (.rows | length) == 0 then "  nothing in the journal for this time" else
      (.rows[] | . as $r | ($r.perDay | max) as $m
       | "  \($r.platform)/\($r.name)  \([$r.perDay[] | bar(.; $m)] | join(""))  \($r.deploys) deploy\(if $r.deploys == 1 then "" else "s" end), \($r.failures) failed",
         (if $r.failures > 0 then "  " + ((($r.platform + "/" + $r.name) | length) * " ") + "  " + ([$r.failDays[] | if . == 1 then "!" else " " end] | join("")) else empty end)) end),
    (if (.hidden // 0) > 0 then "  \(.hidden) more project(s) not shown: name one to see it (deploys trend <project>)." else empty end)'
}

x_trend_main() {
  local days=30 project="" jf now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys trend [<project>] [--days 30] [--json]" ;;
      *) [ -z "$project" ] || die_usage "Usage: deploys trend [<project>] [--days 30] [--json]"; project="$1" ;;
    esac
    shift
  done
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  # DEPLOYS_NOW stands in for tests, as in lib/x-since.sh.
  if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then now="$DEPLOYS_NOW"; else now="$(date +%s)"; fi
  if [ "${json:-0}" = 1 ]; then trend_from "$now" "$days" "$project" < "$jf" | jq .
  else trend_from "$now" "$days" "$project" < "$jf" | trend_print; fi
}
