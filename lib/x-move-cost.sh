# shellcheck shell=bash
# lib/x-move-cost.sh — `deploys move-cost`: what would the same month cost at another host?
#
#   deploys move-cost --minutes N --gb N --current-min R --current-gb R --target-min R --target-gb R
#                     [--current-flat R] [--target-flat R] [--json]
#
# Pure arithmetic on the numbers you give it: build minutes and traffic (GB) of a month, and each host's price per
# minute, per GB and a flat fee (the prices are yours: they change, and none is built in). Prints both totals, the
# difference and a warning when a flat fee or a free allowance is not part of the model. Reads nothing, changes
# nothing, no network. Exit 1 when the target costs more. Sourced by deploys; uses die_usage, json.
# x-command: move-cost | the same month's build minutes and traffic priced at another host from your own rates (exit 1: target costs more) | deploys move-cost --minutes N --gb N --current-min R --current-gb R --target-min R --target-gb R [--json]

# move_from <minutes> <gb> <cur min> <cur gb> <cur flat> <tgt min> <tgt gb> <tgt flat>
move_from() {
  jq -nc --argjson m "$1" --argjson g "$2" --argjson cm "$3" --argjson cg "$4" --argjson cf "$5" --argjson tm "$6" --argjson tg "$7" --argjson tf "$8" '
    def r: . * 100 | round / 100;
    (($m * $cm) + ($g * $cg) + $cf | r) as $cur | (($m * $tm) + ($g * $tg) + $tf | r) as $tgt
    | {minutes: $m, gb: $g, current: $cur, target: $tgt, difference: (($tgt - $cur) | r),
       cheaper: ($tgt < $cur), percent: (if $cur == 0 then null else ((($tgt - $cur) * 100 / $cur) | round) end)}'
}

x_move_cost_main() {
  local usage="Usage: deploys move-cost --minutes N --gb N --current-min R --current-gb R --target-min R --target-gb R [--current-flat R] [--target-flat R] [--json]"
  local m="" g="" cm="" cg="" tm="" tg="" cf=0 tf=0 out k v
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --minutes|--gb|--current-min|--current-gb|--target-min|--target-gb|--current-flat|--target-flat)
        k="$1"; v="${2:-}"; [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die_usage "$usage"; shift
        case "$k" in
          --minutes) m="$v" ;; --gb) g="$v" ;; --current-min) cm="$v" ;; --current-gb) cg="$v" ;;
          --target-min) tm="$v" ;; --target-gb) tg="$v" ;; --current-flat) cf="$v" ;; --target-flat) tf="$v" ;;
        esac ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ -n "$m" ] && [ -n "$g" ] && [ -n "$cm" ] && [ -n "$cg" ] && [ -n "$tm" ] && [ -n "$tg" ] || die_usage "$usage"
  out="$(move_from "$m" "$g" "$cm" "$cg" "$cf" "$tm" "$tg" "$tf")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '"Now:    \(.current)\nTarget: \(.target)  (\(if .difference <= 0 then "" else "+" end)\(.difference)\(if .percent == null then "" else ", \(.percent) %" end))\n" +
      (if .cheaper then "The target is cheaper for \(.minutes) minutes and \(.gb) GB." else "The target is not cheaper for \(.minutes) minutes and \(.gb) GB." end),
      "Free allowances, seats and overage tiers are not in this model: put them in as the flat fee."' <<<"$out"
  fi
  [ "$(jq '.difference <= 0' <<<"$out")" = true ] || return 1
}
