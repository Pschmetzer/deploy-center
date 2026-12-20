# shellcheck shell=bash
# lib/x-quota-pace.sh — `deploys quota-pace`: how fast a monthly quota is used, and where it ends at the end of the month.
#
#   deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]
#
# Pure arithmetic on the numbers you give (bandwidth, function calls, image optimisations …): percent used, a straight-line
# projection to the end of the month from the day of the month, and a status: ok, warn (used ≥ --warn, default 80 %, or the
# projection reaches the limit) or over (used ≥ limit). Calls no provider. Exit 1 on warn or over (--exit-zero: 0).
# Sourced by deploys; uses die, die_usage, json, team_now.
# x-command: quota-pace | percent used and the projection to month end for quotas you name (bandwidth, calls, images); exit 1 on warn or over | deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]

# quota_pace_from <day> <days in month> <warn percent> <rows [{name,used,limit}]>: rows with percent, projected, status. Pure.
quota_pace_from() {
  jq -c --argjson d "$1" --argjson m "$2" --argjson w "$3" 'map(
    (.used / .limit * 100) as $p | (.used / $d * $m) as $proj
    | . + {percent: ($p * 10 | round / 10), projected: ($proj | round), projectedPercent: ($proj / .limit * 100 | round),
        status: (if .used >= .limit then "over" elif $p >= $w or $proj >= .limit then "warn" else "ok" end)})' <<<"$4"
}

x_quota_pace_main() {
  local usage="Usage: deploys quota-pace <name>=<used>/<limit>... [--warn <percent>] [--exit-zero] [--json]" zero=0 warn=80 rows="[]" a n u l now day dim bad
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --exit-zero) zero=1 ;;
      --warn) shift; warn="${1:-}"; [[ "$warn" =~ ^[0-9]{1,3}$ ]] || die_usage "$usage" ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "$usage" ;;
      *=*/*)
        a="$1"; n="${a%%=*}"; u="${a#*=}"; l="${u#*/}"; u="${u%%/*}"
        [[ "$n" =~ ^[A-Za-z0-9._-]{1,40}$ ]] || die_usage "$usage"
        [[ "$u" =~ ^[0-9]+(\.[0-9]+)?$ ]] && [[ "$l" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "$a: used and limit must be numbers"
        [ "$(jq -n "$l > 0")" = true ] || die "$a: the limit must be above 0"
        rows="$(jq -c --arg n "$n" --argjson u "$u" --argjson l "$l" '. + [{name: $n, used: $u, limit: $l}]' <<<"$rows")" ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ "$(jq length <<<"$rows")" -gt 0 ] || die_usage "$usage"
  now="$(date +%s)"
  [ "${DEPLOYS_TESTING:-}" != 1 ] || [ -z "${DEPLOYS_NOW:-}" ] || ! declare -F team_now >/dev/null || now="$(team_now)"
  day="$(date -u -r "$now" +%-d 2>/dev/null || date -u -d "@$now" +%-d)"
  dim="$(jq -n --argjson t "$now" '($t | gmtime) as $g | [31,28,31,30,31,30,31,31,30,31,30,31][$g[1]] + (if $g[1] == 1 and ($g[0] % 4 == 0 and ($g[0] % 100 != 0 or $g[0] % 400 == 0)) then 1 else 0 end)')"
  rows="$(quota_pace_from "$day" "$dim" "$warn" "$rows")"
  if [ "${json:-0}" = 1 ]; then jq -c --argjson d "$day" --argjson m "$dim" '{day: $d, daysInMonth: $m, quotas: .}' <<<"$rows"
  else
    echo "Day $day of $dim"
    jq -r '.[] | "  \(.status | ascii_upcase | .[0:5])  \(.name)  \(.used)/\(.limit) (\(.percent) %), month end about \(.projected) (\(.projectedPercent) %)"' <<<"$rows"
  fi
  bad="$(jq '[.[] | select(.status != "ok")] | length' <<<"$rows")"
  [ "$zero" = 1 ] || [ "$bad" = 0 ]
}
