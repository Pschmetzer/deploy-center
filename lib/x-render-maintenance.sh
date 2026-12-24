# shellcheck shell=bash
# lib/x-render-maintenance.sh — `deploys render-maintenance`: maintenance Render has planned for your services and
# databases. Reads only.
#
#   deploys render-maintenance [--json]
#
# GET /v1/maintenance (https://api-docs.render.com/reference/list-maintenance): one list, no pages; runs that succeeded or
# were cancelled are left out here. Without --json the services and databases are read too, to name them. Exit 0 none,
# 1 some is open, 2 it could not be read.
# Sourced by deploys; uses die_usage, render_call, render_services, render_list (lib/x-render-expiry.sh).
# x-command: render-maintenance | maintenance Render has planned or running for your services and databases (reads only; exit 1 if any) | deploys render-maintenance [--json]

x_render_maintenance_main() {
  local usage="Usage: deploys render-maintenance [--json]" all out names='{}' s p
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --json) json=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  all="$( (render_call GET /maintenance) )" || return 2
  [ -n "$all" ] && jq -e 'type == "array" and all(.[]; type == "object")' <<<"$all" >/dev/null 2>&1 \
    || { echo "Render: the maintenance list could not be read" >&2; return 2; }
  out="$(jq -c 'def clean: if . == null then null else tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120] end;
    [.[] | select(.state != "succeeded" and .state != "cancelled")
      | {id: (.id | clean), resourceId: (.resourceId | clean), type: (.type | clean), state: (.state | clean),
         scheduledAt: (.scheduledAt | clean), pendingMaintenanceBy: (.pendingMaintenanceBy | clean)}]
    | sort_by(.scheduledAt // "9999")' <<<"$all")" || return 2
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    # Names are a help, not the answer: what cannot be read stays an id.
    if [ "$out" != '[]' ]; then
      s="$( (render_services) 2>/dev/null)" || s='[]'
      p="$(render_list '/postgres?limit=100' postgres 2>/dev/null)" || p='[]'
      names="$(printf '%s\n%s\n' "${s:-[]}" "${p:-[]}" | jq -cs '[add[] | objects | select(.id and .name) | {(.id): .name}] | add // {}' 2>/dev/null)" || names='{}'
    fi
    jq -r --argjson n "$names" 'def d: .[0:16] | sub("T"; " ") + " UTC";
      if length == 0 then "No maintenance planned or running at Render."
      else .[] | "\(if .resourceId then $n[.resourceId] // .resourceId else "resource not given" end): \(.type // "maintenance"), \(.state // "state not given")"
        + (if .scheduledAt then ", planned for \(.scheduledAt | d)" else ", time not given" end)
        + (if .pendingMaintenanceBy then ", due by \(.pendingMaintenanceBy | d)" else "" end) end' <<<"$out"
  fi
  [ "$out" = '[]' ]
}
