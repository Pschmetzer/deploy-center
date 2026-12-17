# shellcheck shell=bash
# lib/x-cost-centers.sh — `deploys cost-centers`: Vercel's build charges per cost center (IDEEN-12 E #42), for the
# person who splits the bill. A cost center is free text (a team, a client, a budget line) set per project.
#
#   deploys cost-centers [--days 30] [--json | --csv]          the build cost of each center (from `deploys costs`)
#   deploys cost-centers set <project> <center>                <project> is a name or a prefix with * (shop-*)
#   deploys cost-centers remove <project>
#   deploys cost-centers list [--json]
#
# The map lives in cost-centers.json ({"centers": {"shop-*": "marketing", "api": "platform"}}): the exact name wins, then
# the longest prefix. A project in no center is "(none)". Only Vercel has charges to read (as `deploys costs`); the
# share of each project is what Vercel bills for its builds in the period. Nothing is deployed. Sourced by deploys; uses
# SELF, CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: cost-centers | Vercel build charges per cost center (a team, a client) from cost-centers.json | deploys cost-centers [--days 30] [--json|--csv] | set <project> <center> | remove <project> | list

costc_file() { echo "$CONFIG_DIR/cost-centers.json"; }
costc_map() { jq -c '(.centers // {}) | if type == "object" then with_entries(select((.value | type) == "string")) else {} end' "$(costc_file)" 2>/dev/null || echo '{}'; }

# costc_from <map JSON> <days>: stdin is the JSON of `deploys costs --json`; prints {days, centers:[{center, usd, projects}]}.
costc_from() {
  jq -c --argjson m "$1" --argjson days "$2" '
    def center($n): $m[$n] // ([$m | to_entries[] | select(.key | endswith("*")) | select(.key[:-1] as $p | $n | startswith($p))]
      | max_by(.key | length) | .value?) // "(none)";
    def r2: . * 100 | round / 100;
    {days:$days, currency:(.currency // "USD"),
     centers:([(.projects // [])[] | {name, usd:(.build // 0), center:center(.name)}] | group_by(.center)
       | map({center:.[0].center, usd:(map(.usd) | add | r2), projects:(map(.name) | sort)}) | sort_by(-.usd, .center))}
    | .totalUsd = ([.centers[].usd] | add // 0 | r2)'
}

costc_print() {  # stdin: costc_from JSON
  jq -r '"Vercel build charges per cost center, last \(.days) days (projects share by their builds):",
    (if (.centers | length) == 0 then "  No charges in this time." else (.centers[] | "  \(.center): $\(.usd) (\(.projects | join(", ")))") end),
    "  Together: $\(.totalUsd)"'
}

costc_csv() {  # stdin: costc_from JSON; a leading = + - @ is defused for spreadsheets
  jq -r 'def cell: tostring | (if test("^[=+@-]") then "'"'"'" + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
    "center,usd,projects", (.centers[] | [(.center | cell), .usd, (.projects | join(" ") | cell)] | join(","))'
}

cc_check_name() { [ -n "$1" ] && [ "${#1}" -le 60 ] && [[ "$1" =~ ^[^[:cntrl:]]+$ ]] || die_usage "$2 must be 1 to 60 characters without control characters"; }

x_cost_centers_main() {
  local days=30 fmt=text m
  case "${1:-}" in
    set)
      [ $# = 3 ] || die_usage "Usage: deploys cost-centers set <project> <center>"
      cc_check_name "$2" "The project"; cc_check_name "$3" "The cost center"
      m="$(costc_map)"; jq -n --argjson m "$m" --arg p "$2" --arg c "$3" '{centers: ($m + {($p): $c})}' | atomic_write "$(costc_file)" \
        || die "Could not write $(costc_file)."
      echo "$2 belongs to cost center $3."; return 0 ;;
    remove)
      [ $# = 2 ] || die_usage "Usage: deploys cost-centers remove <project>"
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
      --csv) fmt=csv ;;
      --json) fmt=json ;;
      *) die_usage "Unknown option $1. Usage: deploys cost-centers [--days 30] [--json|--csv] | set <project> <center> | remove <project> | list" ;;
    esac
    shift
  done
  [ "${json:-0}" != 1 ] || fmt=json
  local costs out
  costs="$("$SELF" --json costs "$days" 2>/dev/null)" && jq -e '.projects | type == "array"' >/dev/null 2>&1 <<<"$costs" \
    || die "Could not read Vercel's charges (deploys costs $days)."
  out="$(costc_from "$(costc_map)" "$days" <<<"$costs")"
  case "$fmt" in json) jq . <<<"$out" ;; csv) costc_csv <<<"$out" ;; *) costc_print <<<"$out" ;; esac
}
