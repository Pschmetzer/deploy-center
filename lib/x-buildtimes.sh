# shellcheck shell=bash
# lib/x-buildtimes.sh — `deploys buildtimes [--days 30] [--project <p>] [--json]`: how long each project's builds take,
# as the median (p50), the 90th percentile (p90) and the longest, with the number of builds.
#
# From the `seconds` of the journal's "live" lines (the app writes them; a line without a time is left out). Percentiles
# are nearest-rank: p90 of 10 builds is the 9th fastest. `slowbuilds` warns when the newest builds got slower; this is the
# plain table, the slowest p90 first. Read-only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh),
# die and die_usage.
# x-command: buildtimes | build time per project: median, p90 and the longest, from the journal | deploys buildtimes [--days 30] [--project <p>] [--json]

# buildtimes_from <now> <days> [<project>]: stdin is the journal.
buildtimes_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg project "${3:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def rank($p): sort as $s | $s[(((($s | length) * $p / 100) | ceil) - 1) | if . < 0 then 0 else . end];
    [ lines($now; $days)[] | select(.result == "live" and (.seconds | type) == "number" and .seconds > 0)
      | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by(key)
    | map(map(.seconds) as $s
        | {project: (.[0] | key), builds: ($s | length), p50: ($s | rank(50) | round), p90: ($s | rank(90) | round), max: ($s | max | round)})
    | sort_by([-.p90, .project]) as $rows
    | {days: $days, project: (if $project == "" then null else $project end), projects: $rows}'
}

buildtimes_print() {
  jq -r '
    def t: if . < 120 then "\(.) s" else "\((. / 6 | round) / 10) min" end;
    "Build times of the last \(.days) days (from the journal), the slowest p90 first",
    (if (.projects | length) == 0 then "  No timed builds in the journal for this time."
     else (["  project", "builds", "p50", "p90", "longest"] | @tsv), (.projects[] | ["  " + .project, .builds, (.p50 | t), (.p90 | t), (.max | t)] | @tsv) end)' | table
}

x_buildtimes_main() {
  local days=30 project="" jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys buildtimes [--days 30] [--project <p>] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(set -o pipefail; insights_window "$now" "$days" < "$jf" | buildtimes_from "$now" "$days" "$project")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else buildtimes_print <<<"$out"; fi
}
