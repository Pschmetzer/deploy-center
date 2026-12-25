# shellcheck shell=bash
# lib/x-preview-cost.sh — `deploys preview-cost`: what the previews cost since each project last went to production.
#
#   deploys preview-cost [--project <p>] [--json]
#
# From the journal: per project on a host, the preview builds (result "preview", with their build seconds) after its
# newest line "live", with their build minutes, priced with your price of a build minute (`deploys price`)
# where one is set. A project without a production deploy in the journal counts every preview and says so. A preview
# that failed is journaled as "failed" like any other build and is not in it (`deploys fail-cost`). Reads only.
# Sourced by deploys; uses journal_all_file, sv_rates_by_host, load_savings, die, die_usage, json, table, DEPLOYS_NOW (tests).
# x-command: preview-cost | build minutes and cost of the previews since each project's last production deploy (journal) | deploys preview-cost [--project <p>] [--json]

# pvc_from <now> <project> <rates JSON {"vercel": usd/min}>: stdin is the journal. Pure.
pvc_from() {
  jq -cRs --argjson now "$1" --arg p "$2" --argjson rate "$3" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def r2: . * 100 | round / 100;
    [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
      | select(.followUp != true) | select($p == "" or ((.name // "") | tostring) == $p)
      | .platform |= (. // "" | tostring) | select(.platform | ascii_downcase | IN("cli", "claude", "disk") | not)]
    | group_by([(.platform | ascii_downcase), .name])
    | [ .[] | . as $all
        | ([$all[] | select(.result == "live") | .t] | max) as $last
        | [$all[] | select(.result == "preview" and ($last == null or .t > $last))] as $pv
        | select($pv | length > 0)
        | ([$pv[] | .seconds | numbers | select(. > 0)]) as $secs
        | ($rate[$all[0].platform | ascii_downcase]) as $r
        | {platform: $all[0].platform, name: ($all[0].name // "" | tostring),
           lastDeployAt: (if $last == null then null else ($last | todate) end),
           previews: ($pv | length), withoutTime: (($pv | length) - ($secs | length)),
           minutes: (($secs | add // 0) / 60 | r2),
           usd: (if $r == null then null else (($secs | add // 0) / 60 * $r | r2) end)} ]
    | sort_by([-.minutes, .name]) as $rows
    | {projects: $rows, previews: ([$rows[].previews] | add // 0), minutes: ([$rows[].minutes] | add // 0 | r2),
       usd: (if ($rows | length) == 0 or any($rows[]; .usd == null) then null else ([$rows[].usd] | add | r2) end),
       priced: (($rate | length) > 0)}'
}

x_preview_cost_main() {
  local p="" jf now rates="{}" w usage="Usage: deploys preview-cost [--project <p>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  declare -F sv_rates_by_host >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
  ! declare -F sv_rates_by_host >/dev/null || rates="$(sv_rates_by_host)"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  jf="$(journal_all_file)"
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | pvc_from "$now" "$p" "$rates")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  if [ "$(jq '.projects | length' <<<"$w")" = 0 ]; then echo "No preview in the journal since the last production deploy."; return 0; fi
  { printf 'PROJECT\tHOST\tSINCE\tPREVIEWS\tMINUTES\tCOST\n'
    jq -r '.projects[] | [.name, .platform, (if .lastDeployAt then .lastDeployAt[0:10] else "no deploy in the journal" end),
      .previews, .minutes, (if .usd == null then "?" else "$\(.usd)" end)] | @tsv' <<<"$w"; } | table
  jq -r '"Previews since the last production deploy: \(.previews), \(.minutes) min\(if .usd == null then "" else " · $\(.usd)" end)",
    (([.projects[].withoutTime] | add) as $n | if $n > 0 then "Without a build time (not in the minutes): \($n)." else empty end),
    (if .priced | not then "No price of a build minute is set: deploys price set vercel 0.008 (or DEPLOYS_VERCEL_USD_PER_MIN)." else empty end)' <<<"$w"
}
