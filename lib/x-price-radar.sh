# shellcheck shell=bash
# lib/x-price-radar.sh — `deploys price-radar`: did the host change its prices? Compares the price of one Vercel build
# minute that the billing says (billed dollars over billed build minutes, last 7 days) with the price you set
# (`deploys price set vercel 0.008`, prices.json or DEPLOYS_VERCEL_USD_PER_MIN).
#
#   deploys price-radar [--days 30] [--json]
#
# Reads only (the same reads as `deploys simulate`; nothing is written). "changed" when the two differ by 5 percent or more:
# the host changed its prices, or yours is out of date. Exit 0 same or nothing to compare, 1 changed. Sourced by deploys.
# x-command: price-radar | has the host changed its prices? billed price per build minute against the one you set (exit 1: it differs) | deploys price-radar [--days 30] [--json]

# price_radar_from <facts json>: {platform, billed, set, changePct, status: same|changed|no-billing|no-price}
price_radar_from() {
  jq -c "$SV_JQ_LIB"'
    def rd: if . == null then null else (. * 100000 | round) / 100000 end;
    teamrate(.) as $b | .rates.vercelUsdPerMinute as $s
    | (if $b != null and $s != null and $s > 0 then (($b - $s) / $s * 100 | r1) else null end) as $pct
    | {platform:"vercel", billed:($b | rd), set:$s, changePct:$pct,
       status:(if $b == null then "no-billing" elif $s == null then "no-price"
               elif ($pct | fabs) >= 5 then "changed" else "same" end)}'
}

x_price_radar_main() {
  local usage="Usage: deploys price-radar [--days 30] [--json]" days=30 facts out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) shift; days="${1:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "$usage" ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  declare -F sv_facts >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null   # lib/savings.sh, on demand
  declare -F sv_facts >/dev/null || die "price-radar needs lib/savings.sh next to deploys"
  facts="$(sv_facts simulate "$days")" || die "Could not read the builds and charges."
  out="$(price_radar_from <<<"$facts")" || die "Could not work out the price."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '"vercel: " + (if .status == "no-billing" then "no billing data to read the price from (Vercel off, or no finished builds with charges)."
      elif .status == "no-price" then "billed \(.billed) USD a minute; you have set no price (deploys price set vercel \(.billed))."
      elif .status == "changed" then "CHANGED: billed \(.billed) USD a minute, you set \(.set) (\(if .changePct > 0 then "+" else "" end)\(.changePct) %). The host changed its prices, or yours is out of date."
      else "billed \(.billed) USD a minute, as you set it (\(.set))." end)' <<<"$out"
  fi
  [ "$(jq -r .status <<<"$out")" != changed ]
}
