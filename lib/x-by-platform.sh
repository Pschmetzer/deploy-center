# shellcheck shell=bash
# lib/x-by-platform.sh — `deploys by-platform [--days 30] [--json]`: the journal per platform (Vercel, Render, Netlify …):
# projects, deploys, failures, failure rate and the median build time.
#
# Counted as `deploys digest` counts (a "deploy" is a line with the result live or a journaled start; "failed" is a
# failure); the build time is the median of the `seconds` of "live" lines. Lines the CLI wrote for itself (platform "cli":
# notes, refusals) are left out. `digest` and `weeks` count everything or per project; this shows which host fails more.
# Read-only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), table, die and die_usage.
# x-command: by-platform | the journal per platform: projects, deploys, failures, failure rate, median build time | deploys by-platform [--days 30] [--json]

# by_platform_from <now> <days>: stdin is the journal.
by_platform_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" "$INSIGHTS_JQ"'
    def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    [ lines($now; $days)[] | select((.platform // "" | tostring | ascii_downcase) as $p | $p != "" and $p != "cli")
      | select(started or .result == "failed") | . + {p: (.platform | clean)} ]
    | group_by(.p)
    | map({platform: .[0].p, projects: (map(.name // "" | tostring) | unique | length),
           deploys: (map(select(started)) | length), failures: (map(select(.result == "failed")) | length),
           medianSeconds: ([.[] | select(.result == "live" and (.seconds | type) == "number" and .seconds > 0) | .seconds] | med | if . == null then null else round end)}
         | . + {failureRate: (((.failures * 1000 / (.deploys + .failures)) | round) / 10)})
    | sort_by([-.deploys, .platform]) as $rows
    | {days: $days, platforms: $rows}'
}

by_platform_print() {
  # The title stays out of the table: else the first column is as wide as the title.
  local r; r="$(cat)"
  jq -r '"Deploys per platform, the last \(.days) days (from the journal)"' <<<"$r"
  if [ "$(jq '.platforms | length' <<<"$r")" = 0 ]; then echo "  Nothing in the journal for this time."; return 0; fi
  jq -r '
    def t: if . == null then "-" elif . < 120 then "\(.) s" else "\((. / 6 | round) / 10) min" end;
    (["  platform", "projects", "deploys", "failures", "failed", "median build"] | @tsv),
    (.platforms[] | ["  " + .platform, .projects, .deploys, .failures, "\(.failureRate)%", (.medianSeconds | t)] | @tsv)' <<<"$r" | table
}

x_by_platform_main() {
  local days=30 jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys by-platform [--days 30] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(by_platform_from "$now" "$days" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else by_platform_print <<<"$out"; fi
}
