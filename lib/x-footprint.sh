# shellcheck shell=bash
# lib/x-footprint.sh — `deploys footprint [--days 30] [--project <p>] [--json]`: a rough energy and CO2 estimate of the
# builds in the journal (IDEEN-NEU #164): build minutes (the `seconds` of "live" and "failed" lines) times an energy
# factor per minute and a grid factor per kWh. Failed builds count: they burned the same minutes.
#
# The two factors are assumptions, not measurements: DEPLOYS_KWH_PER_MIN (default 0.01 kWh, a shared build machine) and
# DEPLOYS_G_CO2_PER_KWH (default 400 g, a world-average grid). Set your runner's own and the numbers follow; the output
# always says which factors it used. Read-only. Sourced by deploys; uses journal_file, INSIGHTS_JQ, die_usage, table.
# x-command: footprint | a rough energy (kWh) and CO2 estimate of the builds in the journal, per project (the factors are assumptions you can set) | deploys footprint [--days 30] [--project <p>] [--json]

# footprint_from <now> <days> <kwh per min> <g per kwh> [<project>]: stdin is the journal.
footprint_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson k "$3" --argjson g "$4" --arg project "${5:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    [ lines($now; $days)[] | select((.result == "live" or .result == "failed") and (.seconds | type) == "number" and .seconds > 0)
      | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by(key)
    | map((map(.seconds) | add / 60) as $m
        | {project: (.[0] | key), builds: length, minutes: ($m * 10 | round / 10), kWh: ($m * $k * 1000 | round / 1000),
           co2Kg: ($m * $k * $g / 1000 * 1000 | round / 1000)})
    | sort_by([-.minutes, .project]) as $rows
    | {days: $days, kWhPerMinute: $k, gramsCo2PerKWh: $g, estimate: true,
       totals: {builds: ($rows | map(.builds) | add // 0), minutes: ($rows | map(.minutes) | add // 0 | . * 10 | round / 10),
                kWh: ($rows | map(.kWh) | add // 0 | . * 1000 | round / 1000), co2Kg: ($rows | map(.co2Kg) | add // 0 | . * 1000 | round / 1000)},
       projects: $rows}'
}

footprint_print() {
  jq -r '
    "Footprint of the builds of the last \(.days) days (a rough estimate: \(.kWhPerMinute) kWh per build minute, \(.gramsCo2PerKWh) g CO2 per kWh)",
    (if (.projects | length) == 0 then "  No timed builds in the journal for this time."
     else (["  project", "builds", "minutes", "kWh", "kg CO2"] | @tsv), (.projects[] | ["  " + .project, .builds, .minutes, .kWh, .co2Kg] | @tsv),
       "  Total: \(.totals.builds) builds, \(.totals.minutes) minutes, \(.totals.kWh) kWh, about \(.totals.co2Kg) kg CO2" end)' | table
}

x_footprint_main() {
  local days=30 project="" jf now out k="${DEPLOYS_KWH_PER_MIN:-0.01}" g="${DEPLOYS_G_CO2_PER_KWH:-400}"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys footprint [--days 30] [--project <p>] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [[ "$k" =~ ^[0-9]{1,4}(\.[0-9]{1,6})?$ ]] && [[ "$g" =~ ^[0-9]{1,5}(\.[0-9]{1,3})?$ ]] || die_usage "DEPLOYS_KWH_PER_MIN and DEPLOYS_G_CO2_PER_KWH take plain numbers"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(set -o pipefail; insights_window "$now" "$days" < "$jf" | footprint_from "$now" "$days" "$k" "$g" "$project")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else footprint_print <<<"$out"; fi
}
