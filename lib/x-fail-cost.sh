# shellcheck shell=bash
# lib/x-fail-cost.sh — `deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]`: what the builds that failed cost.
#
# From the journal: every "failed" line with its build seconds, per project (platform and name), the most minutes first.
# Priced with your price of a build minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN) where one is set, and set against all
# builds that ended in the period (live, forced, failed, cancelled: the same lines count as in `deploys cost-per-pr`), so
# the share says how much of the build bill went into red builds. A failure without a build time is counted, but adds no
# minutes. --top shows that many projects (0: all). Reads only. Sourced by deploys; uses journal_file, sv_rate, die_usage,
# json, load_savings, DEPLOYS_NOW (tests).
# x-command: fail-cost | build minutes and cost of the builds that failed, per project, with their share of all build minutes | deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]

# failcost_from <now> <days> <project> <rates JSON {"vercel": usd/min}> <top>: stdin is the journal. Pure.
failcost_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg p "$3" --argjson rate "$4" --argjson top "$5" "$PRMERGE_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def r2: . * 100 | round / 100;
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def ended: (.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "forced" or .result == "failed" or .result == "cancelled");
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts}
        | select(.t != null and .t >= $since and .t <= $now and ended)
        | select($p == "" or ((.name // "") | tostring) == $p)
        | {platform: ((.platform // "") | clean | ascii_downcase), name: ((.name // "") | clean), failed: (.result == "failed"),
           sec: (if (.seconds | type) == "number" and .seconds > 0 then .seconds else 0 end)}] as $all
    | ($all | map(.sec) | add // 0) as $allsec
    | [ $all | group_by([.platform, .name])[] | . as $g | ($rate[$g[0].platform] // null) as $r
        | [$g[] | select(.failed)] as $f | select(($f | length) > 0)
        | ($f | map(.sec) | add // 0) as $s
        | {project: "\($g[0].platform)/\($g[0].name)", platform: $g[0].platform, builds: ($g | length), failed: ($f | length),
           minutes: ($s / 60 | r2), usd: (if $r == null then null else ($s / 60 * $r | r2) end)} ] as $rows
    | (if any($rows[]; .usd == null) then ($rows | sort_by([-.minutes, .project])) else ($rows | sort_by([-.usd, -.minutes, .project])) end) as $sorted
    | ($all | map(select(.failed)) | map(.sec) | add // 0) as $failsec
    | {days: $days, project: (if $p == "" then null else $p end), priced: (($rate | length) > 0),
       builds: ($all | length), failed: ($all | map(select(.failed)) | length),
       minutes: ($failsec / 60 | r2),
       usd: (if ($rows | length) == 0 or any($rows[]; .usd == null) then null else ($rows | map(.usd) | add | r2) end),
       share: (if $allsec > 0 then ($failsec * 100 / $allsec | round) else null end),
       projects: ($rows | length),
       list: (if $top > 0 then $sorted[0:$top] else $sorted end)}'
}

failcost_print() {
  local w="$1"
  if [ "$(jq .failed <<<"$w")" = 0 ]; then
    echo "No failed build in $(jq -r 'if .days == 1 then "the last day" else "the last \(.days) days" end' <<<"$w")."
    return 0
  fi
  jq -r '
    def money: if . == null then "" else " · $\(. * 100 | round / 100)" end;
    "Failed builds, \(if .days == 1 then "last day" else "last \(.days) days" end): \(.failed) of \(.builds) builds, \(.minutes) min\(.usd | money)\(if .share != null then ", \(.share)% of all build minutes" else "" end)",
    "",
    (.list[] | "  \(.project)  \(.minutes) min\(.usd | money)  \(.failed) of \(.builds) failed"),
    (if .projects > (.list | length) then "  … and \(.projects - (.list | length)) more (--top 0: all)" else empty end),
    (if .priced | not then "", "No price of a build minute is set: deploys price set vercel 0.008 (or DEPLOYS_VERCEL_USD_PER_MIN)." else empty end)' <<<"$w"
}

x_fail_cost_main() {
  local days=30 p="" top=10 jf now rates="{}" pl r w usage="Usage: deploys fail-cost [--days 30] [--project <p>] [--top 10] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "${#days}" -le 5 ] && [ "$days" -ge 1 ] && [ "$days" -le 3650 ] || die_usage "--days takes a number of days (1 to 3650)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --top) top="${2:-}"; [[ "$top" =~ ^[0-9]+$ ]] && [ "${#top}" -le 5 ] || die_usage "--top takes a number (0: all)"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  declare -F sv_rate >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null   # lib/savings.sh, loaded on demand
  if declare -F sv_rate >/dev/null; then
    for pl in vercel render; do
      r="$(sv_rate "$pl")"
      [[ "$r" =~ ^[0-9]+([.][0-9]+)?$ ]] || continue
      rates="$(jq -c --arg p "$pl" --argjson r "$r" '. + {($p): $r}' <<<"$rates")"
    done
  fi
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  jf="$(journal_all_file)"
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | failcost_from "$now" "$days" "$p" "$rates" "$top")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  failcost_print "$w"
}
