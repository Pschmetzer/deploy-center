# shellcheck shell=bash
# lib/x-traffic.sh — `deploys traffic`: page views of a project since its live deploy, next to the time before. Reads only.
#
#   deploys traffic <project>
#
# Vercel CLI `vercel metrics vercel.analytics.page_view.count --project <p> --since … --until …`
# (https://vercel.com/docs/cli/metrics), twice: from the live deploy until now, and the same length just before it.
# Needs Web Analytics on for the project. The CLI's own output is shown; nothing is computed from it.
# Sourced by deploys; uses die, die_usage, vercel_run, vercel_team, vercel_call, DEPLOYS_NOW (tests).
# x-command: traffic | page views since the live deploy and in the same time before it (Vercel Web Analytics, reads only) | deploys traffic <project>

x_traffic_main() {
  local p="" team at now len args=() usage="Usage: deploys traffic <project>"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  # A project that could not be read is not "no live deploy": two messages.
  local pj; pj="$(vercel_call "/v9/projects/$p")" && jq -e 'type == "object"' <<<"$pj" >/dev/null 2>&1 || die "Vercel: could not read the project $p"
  at="$(jq -r '.targets.production.createdAt // empty | . / 1000 | floor' <<<"$pj")" || at=""
  [ -n "$at" ] || die "Vercel: $p has no live deploy to measure from"
  team="$(vercel_team)" || return 1
  args=(vercel.analytics.page_view.count --project "$p" --environment production); [ -z "$team" ] || args+=(--scope "$team")
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  len=$((now - at)); [ "$len" -ge 1 ] || len=1   # the time before is exactly as long as the time since
  iso() { jq -rn --argjson t "$1" '$t | todate'; }
  echo "Page views of $p since the live deploy ($(jq -rn --argjson t "$at" '$t | strflocaltime("%Y-%m-%d %H:%M")')):"
  vercel_run metrics "${args[@]}" --since "$(iso "$at")" --until "$(iso "$now")" || die "Vercel: no page views for $p (is Web Analytics on?)"
  echo "The same time before it:"
  vercel_run metrics "${args[@]}" --since "$(iso "$((at - len))")" --until "$(iso "$at")" || return 1
}
