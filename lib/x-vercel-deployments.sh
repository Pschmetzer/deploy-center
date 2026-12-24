# shellcheck shell=bash
# lib/x-vercel-deployments.sh — `deploys vercel-deployments`: how many Vercel deployments were made in the last 24 hours,
# next to the plan's documented limit (https://vercel.com/docs/limits: Deployments Created per Day, Hobby 100, Pro 6000).
#
#   deploys vercel-deployments [--json]
#
# Counts what Vercel lists for the chosen team, all pages, so the number is approximate (a deleted deployment is gone
# from the list). The plan is the team's billing.plan; when it is another one or cannot be read, the count stands alone.
# Reads only, exit 0 whatever the number. Sourced by deploys; uses die, die_usage, json, vercel_call, vercel_team.
# x-command: vercel-deployments | Vercel deployments in the last 24 hours next to the plan's daily limit (approximate) | deploys vercel-deployments [--json]

x_vercel_deployments_main() {
  local usage="Usage: deploys vercel-deployments [--json]" since page next="" prev="" count=0 n team plan="" limit=null
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  team="$(vercel_team)" || return 1
  since=$(( ($(date +%s) - 86400) * 1000 ))
  while :; do
    page="$(vercel_call "/v6/deployments?limit=100&since=$since${next:+&until=$next}")" || die "Could not list the Vercel deployments"
    n="$(jq -e '.deployments | if type == "array" then length else empty end' <<<"$page" 2>/dev/null)" \
      || die "Could not list the Vercel deployments: the answer has no deployment list"
    count=$((count + n))
    prev="$next"; next="$(jq -r '.pagination.next // empty' <<<"$page")"
    [ -n "$next" ] || break
    [ "$next" != "$prev" ] || die "Could not list all Vercel deployments: the page cursor does not move"
  done
  [ -z "$team" ] || plan="$(vercel_call "/v2/teams/$team" 2>/dev/null | jq -r '.billing.plan // empty' 2>/dev/null)" || plan=""
  case "$plan" in hobby) limit=100 ;; pro) limit=6000 ;; *) plan="" ;; esac
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson c "$count" --arg p "$plan" --argjson l "$limit" '{last24h: $c, plan: (if $p == "" then null else $p end), limitPerDay: $l, approximate: true}'
  elif [ -n "$plan" ]; then
    echo "About $count Vercel deployments in the last 24 hours; the documented limit of the $plan plan is $limit a day."
  else
    echo "About $count Vercel deployments in the last 24 hours."
  fi
}
