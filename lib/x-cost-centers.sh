# shellcheck shell=bash
# lib/x-cost-centers.sh — `deploys cost-centers`: Vercel's build charges per cost center (IDEEN-12 E #42), for the
# person who splits the bill. A cost center is free text (a team, a client, a budget line) set per project.
#
#   deploys cost-centers [--days 30 | --month YYYY-MM] [--json | --csv]   the build cost of each center, with its share
#   deploys cost-centers --by deploys [--days 30] [--json | --csv]   shares by the deploys in the journal instead (Render, no
#                                                              price needed; IDEEN-74 M 966)
#   deploys cost-centers set <project> <center>                <project> is a name or a prefix with * (shop-*)
#   deploys cost-centers remove <project>
#   deploys cost-centers list [--json]
#
# The map lives in cost-centers.json ({"centers": {"shop-*": "marketing", "api": "platform"}}): the exact name wins, then
# the longest prefix. A project in no center is "(none)". Only Vercel has charges to read (as `deploys costs`); the
# share of each project is what Vercel bills for its builds in the period. Nothing is deployed. Sourced by deploys; uses
# SELF, CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: cost-centers | Vercel build charges per cost center (a team, a client) from cost-centers.json, with each share; or shares by deploys | deploys cost-centers [--by cost|deploys] [--days 30] [--json|--csv] | set <project> <center> | remove <project> | list

costc_file() { echo "$CONFIG_DIR/cost-centers.json"; }
costc_map() { jq -c '(.centers // {}) | if type == "object" then with_entries(select((.value | type) == "string")) else {} end' "$(costc_file)" 2>/dev/null || echo '{}'; }

# The jq definition of a project's center under the map $m (also for lib/x-clients.sh).
COSTC_CENTER_JQ='def center($n): $m[$n] // ([$m | to_entries[] | select(.key | endswith("*")) | select(.key[:-1] as $p | $n | startswith($p))]
      | max_by(.key | length) | .value?) // "(none)";'

# costc_from <map JSON> <days> [<YYYY-MM>]: stdin is the JSON of `deploys costs --json`; prints {days, month?,
# centers:[{center, usd, projects}]}.
costc_from() {
  jq -c --argjson m "$1" --argjson days "$2" --arg month "${3:-}" "$COSTC_CENTER_JQ"'
    def r2: . * 100 | round / 100;
    {days:$days, currency:(.currency // "USD"),
     centers:([(.projects // [])[] | {name, usd:(.build // 0), center:center(.name)}] | group_by(.center)
       | map({center:.[0].center, usd:(map(.usd) | add | r2), projects:(map(.name) | sort)}) | sort_by(-.usd, .center))}
    | .totalUsd = ([.centers[].usd] | add // 0 | r2)
    | .totalUsd as $t | .centers |= map(.share = (if $t > 0 then (.usd * 1000 / $t | round) / 10 else null end))
    | if $month == "" then . else . + {month: $month} end'
}

# costc_deploys_from <map JSON> <days> <now epoch>: stdin is the journal; {days, by:"deploys", centers:[{center, deploys,
# share, projects}], total}: the deploys (live, failed, forced) of each center, for a split without prices (Render).
costc_deploys_from() {
  jq -cRs --argjson m "$1" --argjson days "$2" --argjson now "$3" --arg month "${4:-}" "$COSTC_CENTER_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    [split("\n")[] | fromjson? | objects | select((.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "failed" or .result == "forced"))
      | select((.name | type) == "string") | ts as $t | select($t != null and $t <= $now)
      | select(if $month == "" then $t > $now - $days * 86400 else ($t | strftime("%Y-%m")) == $month end) | .name] as $d
    | ($d | length) as $total
    | {days: $days, by: "deploys", total: $total,
       centers: ($d | group_by(center(.)) | map({center: center(.[0]), deploys: length, projects: (unique)})
         | map(.share = (if $total > 0 then (.deploys * 1000 / $total | round) / 10 else null end)) | sort_by(-.deploys, .center))}
    | if $month == "" then . else . + {month: $month} end'
}

costc_print() {  # stdin: costc_from or costc_deploys_from JSON
  jq -r '(if .month then "in \(.month)" else "last \(.days) days" end) as $when | if .by == "deploys" then
      "Deploys per cost center, \($when) (a split by deploys, without prices):",
      (if (.centers | length) == 0 then "  No deploys in this time." else (.centers[] | "  \(.center): \(.deploys) deploy(s), \(.share) % (\(.projects | join(", ")))") end),
      "  Together: \(.total) deploy(s)"
    else
      "Vercel build charges per cost center, \($when) (projects share by their builds):",
      (if (.centers | length) == 0 then "  No charges in this time." else (.centers[] | "  \(.center): $\(.usd), \(.share) % (\(.projects | join(", ")))") end),
      "  Together: $\(.totalUsd)"
    end'
}

costc_csv() {  # stdin: costc_from JSON; a leading = + - @ is defused for spreadsheets
  jq -r 'def cell: tostring | (if test("^[=+@-]") then "'"'"'" + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
    if .by == "deploys" then "center,deploys,share,projects", (.centers[] | [(.center | cell), .deploys, .share, (.projects | join(" ") | cell)] | join(","))
    else "center,usd,share,projects", (.centers[] | [(.center | cell), .usd, (.share // ""), (.projects | join(" ") | cell)] | join(",")) end'
}

# costc_month_costs <YYYY-MM>: {currency, projects:[{name, build, total}], unassigned} (total: every service; unassigned: charged without a project) of that month's complete days, read a day at a time as
# `deploys costs` does; a day that cannot be read fails it, so a month is never silently short.
costc_month_costs() {
  local days team tmp n
  days="$(jq -rn --arg m "$1" '($m + "-01T00:00:00Z" | fromdateiso8601) as $s | range($s; $s + 31 * 86400; 86400)
    | select(strftime("%Y-%m") == $m and . + 86400 <= now) | "\(strftime("%Y-%m-%d")) \(. + 86400 | strftime("%Y-%m-%d"))"')" || return 1
  [ -n "$days" ] || return 1
  team="$(vercel_team)"; tmp="$(mktemp -d)" || return 1
  xargs_par -r -P 4 -n 2 bash -c 'cost_day "$2" "$3" "$0" "$1"' "$team" "$tmp" <<<"$days"
  n="$(wc -l <<<"$days")"
  if [ "$(find "$tmp" -name '*.json' -size +0c | wc -l)" -ne "$n" ]; then rm -rf "$tmp"; return 1; fi
  cat "$tmp"/*.json | jq -sc '(map(.projects[]) | group_by(.name) | map({key: .[0].name, value: (map(.build) | add)}) | from_entries) as $b
    | (map((.items // [])[]) | group_by(.project)) as $i   # a build without a project is "?" in projects and null in items
    | ([$i[] | select(.[0].project != null) | {key: .[0].project, value: (map(.cost) | add)}] | from_entries) as $t
    | {currency: ([.[].currency // empty] | unique | if length == 1 then .[0] else "USD" end), projects: [($b + $t | keys[]) as $n | {name: $n, build: ($b[$n] // 0), total: ([$t[$n] // 0, $b[$n] // 0] | max)}],
       unassigned: ([$i[] | select(.[0].project == null) | .[].cost] | add // 0)}'
  rm -rf "$tmp"
}

cc_check_name() { [ -n "$1" ] && [ "${#1}" -le 60 ] && [[ "$1" =~ ^[^[:cntrl:]]+$ ]] || die_usage "$2 must be 1 to 60 characters without control characters"; }

x_cost_centers_main() {
  local days=30 fmt=text m by=cost month=""
  case "${1:-}" in
    set)
      [ $# = 3 ] || die_usage "Usage: deploys cost-centers set <project> <center>"
      cc_check_name "$2" "The project"; cc_check_name "$3" "The cost center"
      json_keep "$(costc_file)"
      m="$(costc_map)"; jq -n --argjson m "$m" --arg p "$2" --arg c "$3" '{centers: ($m + {($p): $c})}' | atomic_write "$(costc_file)" \
        || die "Could not write $(costc_file)."
      echo "$2 belongs to cost center $3."; return 0 ;;
    remove)
      [ $# = 2 ] || die_usage "Usage: deploys cost-centers remove <project>"
      json_keep "$(costc_file)"
      m="$(costc_map)"; jq -e --arg p "$2" 'has($p)' <<<"$m" >/dev/null || die "$2 has no cost center."
      jq -n --argjson m "$m" --arg p "$2" '{centers: ($m | del(.[$p]))}' | atomic_write "$(costc_file)" || die "Could not write $(costc_file)."
      echo "$2 has no cost center now."; return 0 ;;
    list)
      [ $# -le 1 ] || die_usage "Usage: deploys cost-centers list [--json]"
      if [ "${json:-0}" = 1 ]; then costc_map; else costc_map | jq -r 'if length == 0 then "No cost centers yet: deploys cost-centers set <project> <center>" else to_entries[] | "\(.key)\t\(.value)" end'; fi
      return 0 ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*) die_usage "--days takes 1 to 90" ;; esac; days="$((10#$2))"; shift
              [ "$days" -ge 1 ] && [ "$days" -le 90 ] || die_usage "--days takes 1 to 90" ;;
      --month) [[ "${2:-}" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || die_usage "--month wants a month like 2026-11"; month="$2"; shift ;;
      --by) case "${2:-}" in cost|deploys) by="$2" ;; *) die_usage "--by takes cost or deploys" ;; esac; shift ;;
      --csv) fmt=csv ;;
      --json) fmt=json ;;
      *) die_usage "Unknown option $1. Usage: deploys cost-centers [--by cost|deploys] [--days 30|--month YYYY-MM] [--json|--csv] | set <project> <center> | remove <project> | list" ;;
    esac
    shift
  done
  [ "${json:-0}" != 1 ] || fmt=json
  local costs out jf
  if [ "$by" = deploys ]; then
    jf="$(journal_all_file)"
    out="$( { [ ! -s "$jf" ] || cat "$jf"; } | costc_deploys_from "$(costc_map)" "$days" "$(date +%s)" "$month")" || die "The journal could not be read."
    case "$fmt" in json) jq . <<<"$out" ;; csv) costc_csv <<<"$out" ;; *) costc_print <<<"$out" ;; esac
    return 0
  fi
  if [ -n "$month" ]; then
    is_enabled vercel || die "cost-centers reads Vercel's charges, and Vercel is off here (deploys providers enable vercel)."
    costs="$(costc_month_costs "$month")" || die "Could not read every day of $month from Vercel's charges."
  else
    costs="$("$SELF" --json costs "$days" 2>/dev/null)" && jq -e '.projects | type == "array"' >/dev/null 2>&1 <<<"$costs" \
      || die "Could not read Vercel's charges (deploys costs $days)."
  fi
  out="$(costc_from "$(costc_map)" "$days" "$month" <<<"$costs")"
  case "$fmt" in json) jq . <<<"$out" ;; csv) costc_csv <<<"$out" ;; *) costc_print <<<"$out" ;; esac
}
