# shellcheck shell=bash
# lib/x-overdue.sh — `deploys overdue [--days 180] [--factor 3] [--min 4] [--project <p>] [--json]`: projects that
# usually deploy at a steady pace and now have not for much longer than usual.
#
# From the journal: the usual gap of a project is the median time between its deploys in the period (a "deploy" is a
# line with the result live or a journaled start, as `deploys digest` counts). A project with at least --min deploys is
# overdue when the time since its newest deploy is more than --factor times its usual gap. `idle` asks "no deploy for N
# days" with one limit for all; this asks each project against its own pace. Exit 1 when one is overdue (a gate for
# scripts, like `slowbuilds`). Read-only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die and
# die_usage.
# x-command: overdue | projects that deploy at a steady pace and now have not for much longer than usual | deploys overdue [--days 180] [--factor 3] [--min 4] [--project <p>] [--json]

# overdue_from <now> <days> <factor> <min> [<project>]: stdin is the journal.
overdue_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson factor "$3" --argjson min "$4" --arg project "${5:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    [ lines($now; $days)[] | select(started) | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by(key)
    | map(sort_by(.t) as $e | ($e | map(.t)) as $ts
        | ([range(1; $ts | length) as $i | $ts[$i] - $ts[$i - 1]] | med) as $gap
        | ($now - $ts[-1]) as $since
        | {project: ($e[0] | key), deploys: ($ts | length), last: $e[-1].at,
           usualHours: (if $gap == null then null else ($gap / 360 | round) / 10 end),
           sinceHours: (($since / 360 | round) / 10),
           ratio: (if $gap == null or $gap <= 0 then null else (($since / $gap) * 10 | round) / 10 end),
           overdue: (($ts | length) >= $min and $gap != null and $gap > 0 and $since > $factor * $gap)})
    | sort_by([(if .overdue then 0 else 1 end), -(.ratio // 0), .project]) as $rows
    | {days: $days, factor: $factor, min: $min, overdue: ($rows | map(select(.overdue)) | length), projects: $rows}'
}

overdue_print() {
  jq -r '
    def dur: if . == null then "-" elif . < 48 then "\(.) h" else "\((. / 24 * 10 | round) / 10) days" end;
    .min as $min
    | "Deploy pace of the last \(.days) days: overdue when the time since the newest deploy is more than \(.factor)x the usual gap (\(.min) deploys or more)",
    (if (.projects | length) == 0 then "  No deploys in the journal for this time." else
      (.projects[] | if .overdue then "  OVERDUE \(.project): \(.sinceHours | dur) since the last deploy, usually every \(.usualHours | dur)"
        elif .deploys < $min then "          \(.project): too few deploys to know its pace (\(.deploys))"
        else "  ok      \(.project): \(.sinceHours | dur) since the last deploy, usually every \(.usualHours | dur)" end) end),
    (if .overdue > 0 then "\(.overdue) project(s) overdue: deploys changed shows what waits." else empty end)'
}

x_overdue_main() {
  local days=180 factor=3 min=4 project="" jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --factor) case "${2:-}" in ''|*[!0-9]*|0|1) die_usage "--factor takes a whole number, 2 or more" ;; esac; factor="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0|1|2) die_usage "--min takes a number of deploys, 3 or more" ;; esac; min="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys overdue [--days 180] [--factor 3] [--min 4] [--project <p>] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "${#factor}" -le 3 ] && [ "${#min}" -le 5 ] || die_usage "--factor and --min: too large"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(overdue_from "$now" "$days" "$factor" "$min" "$project" < "$jf")" || die "Could not read the journal"
  if declare -F ignored_list >/dev/null; then
    out="$(jq -c --argjson i "$(ignored_list)" '.projects |= map(select(((.project | index("/")) as $c | .project[0:$c] as $pf | .project[$c + 1:] as $n
        | ($i | index($n)) or ($i | index(($pf | ascii_downcase) + ":" + $n))) | not)) | .overdue = (.projects | map(select(.overdue)) | length)' <<<"$out")" || die "Could not read the journal"
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else overdue_print <<<"$out"; fi
  [ "$(jq -r .overdue <<<"$out")" = 0 ]
}
