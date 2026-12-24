# shellcheck shell=bash
# lib/x-host-compare.sh — `deploys host-compare`: what each project's builds would cost a month on each platform you
# have a price for (IDEEN-9 #39). The build minutes are the project's own (the `seconds` of the journal, scaled to 30
# days); the prices are yours: `deploys price set vercel 0.008` (prices.json), the DEPLOYS_*_USD_PER_MIN variables, or
# `--price <platform>=<usd a minute>` for a platform you only consider. An estimate: platforms build at different speeds
# and charge plans as well as minutes; this compares the minutes alone.
#
#   deploys host-compare [--days 30] [--price netlify=0.007]... [--json]
#
# Reads only. Sourced by deploys; uses journal_file, CONFIG_DIR, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: host-compare | each project's build minutes a month priced on every platform you have a price for (an estimate) | deploys host-compare [--days 30] [--price <platform>=<usd>]... [--json]

# host_compare_from <now> <days> <prices json {platform: usd a minute}>: stdin is the journal.
# {days, prices, projects:[{project, platform, builds, minutesPerMonth, costs:{platform: usd}, cheapest}]}
host_compare_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson prices "$3" "$INSIGHTS_JQ"'
    def r2: (. * 100 | round) / 100;
    [ lines($now; $days)[] | select(.result == "live" and (.seconds | type) == "number" and .seconds > 0) ]
    | group_by([.platform, .name])
    | map({project: "\(.[0].platform // "?")/\(.[0].name // "?")", platform: (.[0].platform // "?"), builds: length,
           minutesPerMonth: ((map(.seconds) | add) / 60 * 30 / $days | . * 10 | round / 10)}
        | . as $p
        | .costs = ($prices | with_entries(.value = ($p.minutesPerMonth * .value | r2)))
        | .cheapest = (if (.costs | length) < 2 then null else (.costs | to_entries | min_by(.value) | .key) end))
    | sort_by(-.minutesPerMonth)
    | {days: $days, prices: $prices, projects: .}'
}

host_compare_prices() {  # [<platform>=<usd>…]: the prices JSON, the given ones over prices.json and the variables
  local p='{}' v x
  v="$(jq -c 'with_entries(select(.key | endswith("UsdPerMinute")) | .key |= sub("UsdPerMinute$"; "")) | with_entries(select((.value | type) == "number" and .value > 0))' "$CONFIG_DIR/prices.json" 2>/dev/null)" || v=""
  [ -z "$v" ] || p="$v"
  while IFS='=' read -r x v; do   # DEPLOYS_<P>_USD_PER_MIN for every platform, the variables win over the file
    x="$(printf '%s' "${x#DEPLOYS_}" | sed 's/_USD_PER_MIN$//' | tr 'A-Z_' 'a-z-')"
    p="$(jq -c --arg k "$x" --arg v "$v" '. + ({($k): ($v | tonumber)}? // {})' <<<"$p")"
  done < <(printenv | grep -E '^DEPLOYS_[A-Z0-9_]+_USD_PER_MIN=.' || true)
  for x in "$@"; do p="$(jq -c --arg k "${x%%=*}" --argjson v "${x#*=}" '. + {($k): $v}' <<<"$p")"; done
  echo "$p"
}

x_host_compare_main() {
  local days=30 given=() prices j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --price) [[ "${2:-}" =~ ^[a-z][a-z0-9-]*=[0-9]+(\.[0-9]+)?$ ]] || die_usage "--price takes <platform>=<usd a build minute>, e.g. netlify=0.007"; given+=("$2"); shift ;;
      *) die_usage "Usage: deploys host-compare [--days 30] [--price <platform>=<usd>]... [--json]" ;;
    esac
    shift
  done
  prices="$(host_compare_prices ${given[@]+"${given[@]}"})" || die "Could not read the prices"
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(host_compare_from "$(date +%s)" "$days" "$prices" < "$j")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r '
    if (.prices | length) == 0 then "No price of a build minute is known. Set one: deploys price set vercel 0.008, or --price netlify=0.007"
    elif (.projects | length) == 0 then "No timed builds in the journal for the last \(.days) days."
    else "Build minutes a month (from the last \(.days) days) priced per platform, an estimate of the minutes alone:",
      (.projects[] | "  \(.project): \(.minutesPerMonth) min  " + (.costs | to_entries | map("\(.key) $\(.value)") | join("  ")) + (if .cheapest then "  (cheapest: \(.cheapest))" else "" end))
    end' <<<"$out"
}
