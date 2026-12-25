# shellcheck shell=bash
# lib/x-render-cost.sh — `deploys render-cost`: what the running Render instances cost, estimated from their instance
# type, how many run and how long. Reads only. Not an invoice: Render's API says no amounts.
#
#   deploys render-cost [--json]
#
# Per month: price of the instance type × instances (with autoscaling: its minimum). So far this month: the same for the
# share of the month since the service was created (or since the 1st). A suspended service counts 0 from now on; when it
# was suspended is not known. Cron jobs (billed by the minute of each run), databases, disks, bandwidth and the workspace
# plan are not in it. Static sites are free.
# Your own prices: DEPLOYS_RENDER_PRICES=<file> with {"starter": 7, ...} (USD per month and instance) replaces entries.
# Sourced by deploys; uses render_services (providers/render.sh), die, die_usage, json, table, DEPLOYS_NOW (tests).
# x-command: render-cost | what the running Render instances cost a month, estimated from instance type, count and time (read only) | deploys render-cost [--json]

# USD per month and instance. The date is when these were last checked, against third-party price pages (render.com/pricing
# was not read): check yours there. Plan names as Render's API has them.
RENDER_PRICE_DATE=2026-12-25
RENDER_PRICES='{"free":0,"starter":7,"standard":25,"pro":85,"pro_plus":175,"pro_max":225,"pro_ultra":450}'

# render_cost_from <now> <prices JSON>: stdin is the services as render_services gives them. Pure.
render_cost_from() {
  jq -c --argjson now "$1" --argjson prices "$2" --arg date "$RENDER_PRICE_DATE" '
    def r2: . * 100 | round / 100;
    ($now | gmtime) as $g
    | ([$g[0], $g[1], 1, 0, 0, 0, 0, 0] | mktime) as $from
    | ([$g[0], $g[1] + 1, 1, 0, 0, 0, 0, 0] | mktime) as $to
    | [ .[] | select(.type == "web_service" or .type == "private_service" or .type == "background_worker")
        | (.serviceDetails // {}) as $d | ($d.plan // "") as $plan | (.suspended == "suspended") as $off
        | (($d.autoscaling // {}).enabled == true) as $auto
        | (if $auto then ($d.autoscaling.min // 1) else ($d.numInstances // 1) end) as $n
        | (.createdAt // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null) as $born
        | ($prices[$plan]) as $price
        | (if $price == null then null elif $off then 0 else $price * $n end) as $month
        | {name, type, plan:$plan, instances:$n, autoscaling:$auto, suspended:$off, usdPerMonth:$month,
           usdSoFar:(if $month == null then null else ($month * ([$now - ([$from, ($born // $from)] | max), 0] | max) / ($to - $from) | r2) end)} ]
    | sort_by([-(.usdPerMonth // 0), .name]) as $rows
    | {priceDate:$date, month:($now | strftime("%Y-%m")), services:$rows,
       usdPerMonth:([$rows[].usdPerMonth // 0] | add // 0 | r2), usdSoFar:([$rows[].usdSoFar // 0] | add // 0 | r2),
       unpriced:([$rows[] | select(.usdPerMonth == null) | .name])}
  ' | jq -c --argjson crons "${3:-0}" '. + {cronJobsNotCounted:$crons}'
}

x_render_cost_main() {
  local usage="Usage: deploys render-cost [--json]" prices="$RENDER_PRICES" now list crons r
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  if [ -n "${DEPLOYS_RENDER_PRICES:-}" ]; then
    prices="$(jq -ce --argjson base "$prices" 'if type == "object" and all(.[]; type == "number" and . >= 0) then $base + . else error("bad") end' \
      "$DEPLOYS_RENDER_PRICES" 2>/dev/null)" || die "DEPLOYS_RENDER_PRICES: $DEPLOYS_RENDER_PRICES must be a JSON object of numbers, e.g. {\"starter\": 7}"
  fi
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  list="$(render_services)" || exit 1
  crons="$(jq '[.[] | select(.type == "cron_job")] | length' <<<"$list")" || die "Could not read the Render services"
  r="$(render_cost_from "$now" "$prices" "$crons" <<<"$list")" || die "Could not work out the Render costs"
  if [ "${json:-0}" = 1 ]; then echo "$r"; return 0; fi
  if [ "$(jq '.services | length' <<<"$r")" = 0 ]; then echo "No Render service runs an instance."
  else
    { printf 'SERVICE\tPLAN\tINSTANCES\tPER MONTH\tSO FAR\n'
      jq -r 'def money: if . == null then "?" else "$\(.)" end;
        .services[] | [.name, .plan, "\(.instances)\(if .autoscaling then "+ (autoscaling)" else "" end)\(if .suspended then " (suspended)" else "" end)",
          (.usdPerMonth | money), (.usdSoFar | money)] | @tsv' <<<"$r"; } | table
    jq -r '"Estimate: $\(.usdPerMonth) a month, $\(.usdSoFar) so far in \(.month). Prices of \(.priceDate), check render.com/pricing."' <<<"$r"
    jq -r 'if (.unpriced | length) > 0 then "No price for the plan of: \(.unpriced | join(", ")) (not in the sum; DEPLOYS_RENDER_PRICES adds one)." else empty end' <<<"$r"
  fi
  jq -r 'if .cronJobsNotCounted > 0 then "Cron jobs not counted: \(.cronJobsNotCounted) (billed by the minute of each run)." else empty end' <<<"$r"
  echo "Not in it: databases, disks, bandwidth and the workspace plan."
}
