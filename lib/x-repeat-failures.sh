# shellcheck shell=bash
# lib/x-repeat-failures.sh — `deploys repeat-failures [--times 3] [--days 7] [--json]`: the projects whose newest builds
# failed the same way again and again (IDEEN-NEU #203). "The same way" is the same failure text in the journal, in a row,
# with no successful deploy between: another start will most likely cost another build for the same result.
#
# Exit 1 when a project is at --times or more, so a script can ask before it starts something. Digits in the text (build
# numbers, times, ids) are ignored when comparing. Read-only. Sourced by deploys; uses journal_file, INSIGHTS_JQ
# (lib/insights.sh), die_usage and table.
# x-command: repeat-failures | the projects whose newest builds failed the same way N times in a row (do not start it a fourth time); exit 1 when there is one | deploys repeat-failures [--times 3] [--days 7] [--json]

# repeat_from <now> <days> <times>: stdin is the journal.
repeat_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson times "$3" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def norm: ((.detail // "") | tostring | gsub("[0-9]+"; "#") | gsub("\\s+"; " ") | .[0:200]);
    def lead(f): . as $a | (([range(0; length) | select(($a[.] | f) | not)] | first) // length) as $n | $a[0:$n];
    [ lines($now; $days)[] | select(.result == "failed" or .result == "live") ] | group_by(key)
    | map(sort_by(.t) | reverse | . as $r
        | ($r | lead(.result == "failed")) as $run
        | select(($run | length) > 0)
        | ($run[0] | norm) as $n
        | ($run | lead(norm == $n)) as $same
        | select(($same | length) >= $times)
        | {project: ($r[0] | key), times: ($same | length), since: ($same | last | .at), last: ($same | first | .at),
           detail: ($same[0].detail // "" | tostring | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:160])})
    | sort_by(-.times) as $rows
    | {days: $days, times: $times, count: ($rows | length), projects: $rows}'
}

repeat_print() {
  jq -r '
    if .count == 0 then "No project failed the same way \(.times) times in a row in the last \(.days) days."
    else "\(.count) project(s) failed the same way \(.times) times or more in a row (starting again will most likely cost another build):",
      (.projects[] | "  \(.project)  \(.times) times, since \(.since[0:16] | sub("T"; " "))  \(.detail)") end'
}

x_repeat_failures_main() {
  local times=3 days=7 jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --times) [[ "${2:-}" =~ ^[2-9]$|^[1-9][0-9]$ ]] || die_usage "--times takes a number from 2 to 99"; times="$2"; shift ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--days takes a number of days, 1 to 9999"; days="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys repeat-failures [--times 3] [--days 7] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(set -o pipefail; insights_window "$now" "$days" < "$jf" | repeat_from "$now" "$days" "$times")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else repeat_print <<<"$out"; fi
  [ "$(jq .count <<<"$out")" = 0 ]
}
