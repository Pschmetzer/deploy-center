# shellcheck shell=bash
# lib/x-maintenance.sh — `deploys maintenance`: Render's maintenance mode of a web service, shown and switched.
#
#   deploys maintenance <service>                              on or off, and the page shown
#   deploys maintenance <service> on [--url <page> | --render-page] [--yes]
#   deploys maintenance <service> off [--yes]
#
# PATCH /v1/services/{id} {serviceDetails:{maintenanceMode:{enabled, uri}}}
# (https://api-docs.render.com/reference/update-service); an empty uri is Render's own page. Switching asks first.
# Without --url the page set now is sent back, so a switch never drops a page set in the dashboard.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, render_id_of, render_call.
# x-command: maintenance | show or switch Render's maintenance mode of a web service | deploys maintenance <service> [on|off] [--url <page> | --render-page] [--yes]

x_maintenance_main() {
  local s="" to="" url="" own="" yes="" id on got=""
  local usage="Usage: deploys maintenance <service> [on|off] [--url <page> | --render-page] [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --url) url="${2:-}"; [[ "$url" == https://* ]] || die_usage "--url takes an https address. $usage"; shift ;;
      --render-page) own=1 ;;
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      on|off) if [ -z "$s" ]; then s="$1"; else to="$1"; fi ;;
      *) [ -z "$s" ] || die_usage "$usage"; s="$1" ;;
    esac
    shift
  done
  [ -n "$s" ] || die_usage "$usage"
  [ -z "$own" ] || [ -z "$url" ] || die_usage "--url and --render-page are opposites. $usage"
  id="$(render_id_of "$s")" || exit 1
  case "$id" in *[!A-Za-z0-9_-]*) die "Not a service id: $id" ;; esac
  if [ -z "$to" ]; then
    got="$(render_call GET "/services/$id")" || got=""
    jq -e 'type == "object"' <<<"${got:-x}" >/dev/null 2>&1 || die "Could not read the service $s from Render"
    jq -r --arg s "$s" '.serviceDetails.maintenanceMode
      | if . == null then "\($s): Render reports no maintenance mode (web services only)."
        else "\($s): maintenance mode is \(if .enabled then "on" else "off" end)\(if (.uri // "") != "" then ", page \(.uri)" else "" end)." end' <<<"$got"
    return
  fi
  require_write "maintenance $to"
  on=false; [ "$to" != on ] || on=true
  confirm_live "Switch maintenance mode $to for $s? $([ "$on" = true ] && echo 'Visitors see the maintenance page instead of the site.')" "$yes" "deploys maintenance $s $to" || return 1
  if [ -z "$url" ] && [ -z "$own" ]; then
    got="$(render_call GET "/services/$id")" || got=""
    url="$(jq -er 'if type == "object" and (.serviceDetails | type) == "object" then .serviceDetails.maintenanceMode.uri // "" else empty end' <<<"${got:-x}" 2>/dev/null)" \
      || die "Could not read the page set for $s, so nothing was switched. Name it with --url <page>, or take Render's own with --render-page."
  fi
  render_call PATCH "/services/$id" "$(jq -nc --argjson on "$on" --arg u "$url" '{serviceDetails:{maintenanceMode:{enabled:$on, uri:$u}}}')" >/dev/null || return 1
  echo "Maintenance mode of $s is $to."
}
