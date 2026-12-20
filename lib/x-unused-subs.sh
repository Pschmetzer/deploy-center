# shellcheck shell=bash
# lib/x-unused-subs.sh — `deploys unused-subs`: paid services (deploys subs) whose project has not shipped for a while.
#
#   deploys unused-subs [--days 30] [--json]
#
# A subscription counts when a project has the same name (case ignored) and its last live deploy is at least --days old, or
# there is none. Subscriptions without a project of that name are listed as "no project of that name", not as unused.
# Shows the monthly cost (a year divided by 12) and the total. Reads $CONFIG_DIR/subscriptions.json and the project list;
# changes and cancels nothing. Sourced by deploys; uses die, die_usage, json, all_json, team_now, CONFIG_DIR.
# x-command: unused-subs | paid services (deploys subs) whose project of the same name has not shipped for 30 days, with the monthly cost | deploys unused-subs [--days 30] [--json]

# unused_subs_from <now> <days> <subs {name:{amount,per}}> <projects [{name,liveAt,lastAt}]>: {unused:[…], unmatched:[…], monthly}. Pure.
unused_subs_from() {
  jq -nc --argjson now "$1" --argjson d "$2" --argjson s "$3" --argjson p "$4" '
    ($p | map({key: (.name | ascii_downcase), value: (.liveAt // .lastAt)}) | from_entries) as $last
    | [$s | to_entries[] | (.key | ascii_downcase) as $k | {name: .key, month: (if .value.per == "year" then (.value.amount / 12) else .value.amount end),
        has: ($last | has($k)), last: $last[$k]}] as $r
    | {unused: [$r[] | select(.has and (.last == null or ($now - .last) >= $d * 86400))
          | {name, monthly: (.month * 100 | round / 100), days: (if .last then (($now - .last) / 86400 | floor) else null end)}] | sort_by(-.monthly, .name),
       unmatched: [$r[] | select(.has | not) | .name] | sort}
    | .monthly = ([.unused[].monthly] | add // 0 | . * 100 | round / 100)'
}

x_unused_subs_main() {
  local usage="Usage: deploys unused-subs [--days 30] [--json]" days=30 f subs="{}" projects now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) shift; days="${1:-}"; [[ "$days" =~ ^[0-9]{1,4}$ ]] && [ "$days" -ge 1 ] || die_usage "$usage" ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  f="$CONFIG_DIR/subscriptions.json"
  [ ! -s "$f" ] || subs="$(cat "$f")"
  jq -e 'type == "object" and length > 0' <<<"$subs" >/dev/null 2>&1 || die "No subscriptions yet: deploys subs add <name> <amount> month|year"
  projects="$(all_json | jq -c 'map({name, liveAt, lastAt})')" || die "The project list could not be read"
  now="$(date +%s)"
  [ "${DEPLOYS_TESTING:-}" != 1 ] || [ -z "${DEPLOYS_NOW:-}" ] || ! declare -F team_now >/dev/null || now="$(team_now)"
  out="$(unused_subs_from "$now" "$days" "$subs" "$projects")"
  if [ "${json:-0}" = 1 ]; then jq -c --argjson d "$days" '. + {days: $d}' <<<"$out"
  else
    jq -r --argjson d "$days" '
      if (.unused | length) == 0 then "No paid service idle for \($d) days or more."
      else (.unused[] | "  \(.name)  \(.monthly) a month, " + (if .days == null then "never shipped" else "last deploy \(.days) days ago" end)), "Total \(.monthly) a month" end,
      (if (.unmatched | length) > 0 then "No project of that name: \(.unmatched | join(", "))" else empty end)' <<<"$out"
  fi
}
