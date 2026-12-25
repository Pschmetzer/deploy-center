# shellcheck shell=bash
# lib/x-maintenance.sh — `deploys maintenance`: Render's maintenance mode of a web service, shown and switched.
#
#   deploys maintenance <service>                              on or off, and the page shown
#   deploys maintenance <service> on [--url <page>] [--yes]
#   deploys maintenance <service> off [--yes]
#
# PATCH /v1/services/{id} {serviceDetails:{maintenanceMode:{enabled, uri}}}
# (https://api-docs.render.com/reference/update-service); an empty uri is Render's own page. Switching asks first.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, render_id_of, render_call.
# x-command: maintenance | show or switch Render's maintenance mode of a web service | deploys maintenance <service> [on|off] [--url <page>] [--yes]

x_maintenance_main() {
  local s="" to="" url="" yes="" id on
  local usage="Usage: deploys maintenance <service> [on|off] [--url <page>] [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --url) url="${2:-}"; [[ "$url" == https://* ]] || die_usage "--url takes an https address. $usage"; shift ;;
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      on|off) if [ -z "$s" ]; then s="$1"; else to="$1"; fi ;;
      *) [ -z "$s" ] || die_usage "$usage"; s="$1" ;;
    esac
    shift
  done
  [ -n "$s" ] || die_usage "$usage"
  id="$(render_id_of "$s")" || exit 1
  case "$id" in *[!A-Za-z0-9_-]*) die "Not a service id: $id" ;; esac
  if [ -z "$to" ]; then
    local got; got="$(render_call GET "/services/$id")" || got=""
    jq -e 'type == "object"' <<<"${got:-x}" >/dev/null 2>&1 || die "Could not read the service $s from Render"
    jq -r --arg s "$s" '.serviceDetails.maintenanceMode
      | if . == null then "\($s): Render reports no maintenance mode (web services only)."
        else "\($s): maintenance mode is \(if .enabled then "on" else "off" end)\(if (.uri // "") != "" then ", page \(.uri)" else "" end)." end' <<<"$got"
    return
  fi
  require_write "maintenance $to"
  on=false; [ "$to" != on ] || on=true
  confirm_live "Switch maintenance mode $to for $s? $([ "$on" = true ] && echo 'Visitors see the maintenance page instead of the site.')" "$yes" "deploys maintenance $s $to" || return 1
  # Without --url the page set at Render goes along unchanged: an empty one could take it away.
  if [ -z "$url" ]; then
    url="$(render_call GET "/services/$id" | jq -er 'select(type == "object") | .serviceDetails.maintenanceMode.uri // ""')" || die "Could not read the service $s from Render; nothing was changed"
  fi
  render_call PATCH "/services/$id" "$(jq -nc --argjson on "$on" --arg u "$url" '{serviceDetails:{maintenanceMode:{enabled:$on, uri:$u}}}')" >/dev/null || return 1
  echo "Maintenance mode of $s is $to."
}
