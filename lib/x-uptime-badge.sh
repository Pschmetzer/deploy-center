# shellcheck shell=bash
# lib/x-uptime-badge.sh — `deploys uptime-badge <project>`: a week's "99.98 %" for a project, from its own journal.
#
#   deploys uptime-badge <project> [--days 7] [--json]
#
# The share of the last days (7 unless --days) in which the project had no failed deploy open: an outage runs from the
# first failure until the next deploy (the same spans as `deploys outages`). It is the availability of the deploys, not
# a probe of the site: say so when you show it. A name the journal has no deploy or failed deploy for (a typo, a
# project never deployed) is "no data" and ends 1, not 100 %. Reads the journal only; nothing is sent or published. Sourced by
# deploys; uses outages_from, journal_file, safe_name, die, die_usage, json.
# x-command: uptime-badge | the share of the last days with no failed deploy open, as 99.98 % for a project (journal only, not a site probe) | deploys uptime-badge <project> [--days 7] [--json]

# badge_from <outages JSON> <days>
badge_from() {
  jq -c --argjson d "$2" '(([.outages[].seconds] | add // 0) as $s | ($d * 86400) as $w
    | ((([$s, $w] | min) as $x | (1 - $x / $w) * 10000 | round / 100)) as $p
    | {project, days: $d, outages: (.outages | length), downSeconds: ([$s, $w] | min), percent: $p, label: "\($p) %"})' <<<"$1"
}

# badge_outages <now> <days> <project>: stdin the whole journal. Like outages_from, but the spans are built from ALL the
# entries (a failure before the window still holds the project down at its start) and clipped to the window.
badge_outages() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    ($now - $days * 86400) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
        | select(started or .result == "failed") | select(((.name // "") | tostring) == $project) ] as $l
    | ($l | group_by([(.platform // ""), (.name // "")])
    | map(sort_by(.t) | outage_spans as $r
        | ($r.done + (if $r.open == null then [] else [{from: $r.open, to: null}] end))[]
        | {from: ([.from, $since] | max), to: ([(.to // $now), $now] | min)}
        | select(.to > .from) | {seconds: (.to - .from)})) as $o
    | {project: $project, lines: ($l | length), outages: $o}'
}

x_uptime_badge_main() {
  local usage="Usage: deploys uptime-badge <project> [--days 7] [--json]" p="" days=7 jf now o out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[0-9]{1,3}$ ]] && [ "$2" -gt 0 ] || die_usage "$usage"; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  safe_name "$p"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then o="$(badge_outages "$now" "$days" "$p" < "$jf")"; else o="$(badge_outages "$now" "$days" "$p" < /dev/null)"; fi
  if [ "$(jq -r .lines <<<"$o" 2>/dev/null)" = 0 ]; then
    if [ "${json:-0}" = 1 ]; then jq -c --argjson d "$days" '{project, days: $d, outages: null, downSeconds: null, percent: null, label: "no data"}' <<<"$o"
    else echo "$p: no data (the journal has no deploy or failed deploy of it; check the name: deploys list)"; fi
    return 1
  fi
  out="$(badge_from "$o" "$days")" || die "The journal could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else jq -r '"\(.project): \(.label) in \(.days) day(s), \(.outages) outage(s), \(.downSeconds) s with a failed deploy open (deploys, not a site probe)"' <<<"$out"; fi
}
