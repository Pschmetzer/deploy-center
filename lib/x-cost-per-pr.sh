# shellcheck shell=bash
# lib/x-cost-per-pr.sh — `deploys cost-per-pr`: what the builds behind each pull request cost.
#
#   deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--json]
#
# A start that names its pull requests in the journal (`deploys shipped`) is followed by its result line with the
# build seconds; those seconds (failed builds too: they cost the same) are split evenly over the pull requests it
# took along, and priced with your price of a build minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN) where one is
# set. Builds that name no pull request are counted apart. The dearest pull requests first (by minutes without a
# price); --top shows that many (0: all). Reads only. Sourced by deploys; uses journal_file, sv_rate, die_usage, json,
# load_savings, DEPLOYS_NOW (tests).
# x-command: cost-per-pr | build minutes and cost behind each pull request, the dearest first, from the journal | deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--json]

# cpp_from <now> <days> <project> <rates JSON {"vercel": usd/min}> <top>: stdin is the journal. Pure.
cpp_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg p "$3" --argjson rate "$4" --argjson top "$5" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def r2: . * 100 | round / 100;
    def ended: .result == "live" or .result == "forced" or .result == "failed" or .result == "cancelled" or .result == "preview";
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
        | select($p == "" or ((.name // "") | tostring) == $p)] | sort_by(.t) as $all
    | [$all[] | select(.t >= $since)] as $in
    # each build that ended with seconds, and the start before it (same project) with its pull requests
    | [$in[] | select(ended and (.seconds | type) == "number" and .seconds > 0) | . as $e
        | ($all | map(select(.name == $e.name and .t <= $e.t and .t >= $e.t - 6 * 3600 and (.detail // "" | tostring | test("^Started")))) | last) as $s
        | {name: $e.name, platform: ($e.platform // "" | ascii_downcase), seconds: $e.seconds, failed: ($e.result == "failed"),
           repo: ($s.repo // null), prs: (($s.prs // []) | map({n, title: (.title // "")}))}] as $builds
    | [$builds[] | . as $b | ($rate[$b.platform] // null) as $r
        | ($b.prs | length) as $k | select($k > 0 and $b.repo != null)
        | $b.prs[] | {key: "\($b.repo)#\(.n)", repo: $b.repo, n, title, minutes: ($b.seconds / 60 / $k),
                      usd: (if $r == null then null else ($b.seconds / 60 / $k * $r) end), failed: $b.failed, project: $b.name}] as $parts
    | ($parts | group_by(.key) | map({repo: .[0].repo, number: .[0].n, title: (map(.title) | map(select(. != "")) | .[0] // ""),
        builds: length, failedBuilds: (map(select(.failed)) | length), projects: (map(.project) | unique),
        minutes: (map(.minutes) | add | r2), usd: (if any(.usd == null) then null else (map(.usd) | add | r2) end)})
        # a price for only some platforms would put every priced one on top: then by minutes
        | if any(.[]; .usd == null) then sort_by(-.minutes) else sort_by([-.usd, -.minutes]) end) as $prs
    | [$builds[] | select((.prs | length) == 0 or .repo == null)] as $loose
    | {days: $days, project: (if $p == "" then null else $p end), priced: (($rate | length) > 0),
       pullRequests: ($prs | length),
       minutes: ($prs | map(.minutes) | add // 0 | r2),
       usd: (if ($prs | length) == 0 or any($prs[]; .usd == null) then null else ($prs | map(.usd) | add | r2) end),
       perPullRequest: {minutes: (if ($prs | length) == 0 then null else (($prs | map(.minutes) | add) / ($prs | length) | r2) end),
                        usd: (if ($prs | length) == 0 or any($prs[]; .usd == null) then null else (($prs | map(.usd) | add) / ($prs | length) | r2) end)},
       withoutPullRequest: {builds: ($loose | length), minutes: ($loose | map(.seconds / 60) | add // 0 | r2)},
       list: (if $top > 0 then $prs[0:$top] else $prs end)}'
}

cpp_print() {
  local w="$1" n; n="$(jq .pullRequests <<<"$w")"
  if [ "$n" = 0 ]; then
    echo "No build in $(jq -r 'if .days == 1 then "the last day" else "the last \(.days) days" end' <<<"$w") names a pull request (deploy and deploy-changed write them into the journal)."
    return 0
  fi
  jq -r '
    def money: if . == null then "" else " · $\(. * 100 | round / 100)" end;
    "Builds behind \(.pullRequests) pull request\(if .pullRequests == 1 then "" else "s" end), \(if .days == 1 then "last day" else "last \(.days) days" end): \(.minutes) min\(.usd | money)",
    "  per pull request: \(.perPullRequest.minutes) min\(.perPullRequest.usd | money)",
    (if .withoutPullRequest.builds > 0 then "  builds that name no pull request: \(.withoutPullRequest.builds), \(.withoutPullRequest.minutes) min" else empty end),
    "",
    (.list[] | "  \(.repo)#\(.number)  \(.minutes) min\(.usd | money)  \(.builds) build\(if .builds == 1 then "" else "s" end)\(if .failedBuilds > 0 then " (\(.failedBuilds) failed)" else "" end)  \(.title)"),
    (if .priced | not then "", "No price of a build minute is set: deploys price set vercel 0.008 (or DEPLOYS_VERCEL_USD_PER_MIN)." else empty end)' <<<"$w"
}

x_cost_per_pr_main() {
  local days=30 p="" top=10 jf now rates="{}" pl r w usage="Usage: deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --top) top="${2:-}"; [[ "$top" =~ ^[0-9]+$ ]] || die_usage "--top takes a number (0: all)"; shift ;;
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
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | cpp_from "$now" "$days" "$p" "$rates" "$top")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  cpp_print "$w"
}
