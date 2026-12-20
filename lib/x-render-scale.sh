# shellcheck shell=bash
# lib/x-render-scale.sh — `deploys render-scale`: set the instance count of a Render service.
#
#   deploys render-scale <service> <instances> [--yes]
#
# POST /v1/services/{id}/scale {numInstances} (https://api-docs.render.com/reference/scale-service). Render ignores it
# while autoscaling is on. Every instance is billed. Asks first.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, render_id_of, render_call, journal_cli.
# x-command: render-scale | set how many instances a Render service runs | deploys render-scale <service> <instances> [--yes]

x_render_scale_main() {
  local s="" n="" yes="" id
  local usage="Usage: deploys render-scale <service> <instances> [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) if [ -z "$s" ]; then s="$1"; elif [ -z "$n" ]; then n="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$s" ] && [[ "$n" =~ ^[1-9][0-9]*$ ]] || die_usage "$usage (instances: 1 or more)"
  require_write "render-scale"
  id="$(render_id_of "$s")" || exit 1
  case "$id" in *[!A-Za-z0-9_-]*) die "Not a service id: $id" ;; esac
  confirm_live "Run $s on $n instance$([ "$n" = 1 ] || echo s)? Render bills each instance." "$yes" "deploys render-scale $s $n" || return 1
  render_call POST "/services/$id/scale" "$(jq -nc --argjson n "$n" '{numInstances:$n}')" >/dev/null || return 1
  # "other", not "live": no deploy, so it counts in no deploy number and ends no outage.
  journal_cli render "$s" other "Set to $n instance$([ "$n" = 1 ] || echo s) from the terminal"
  echo "$s is set to $n instance$([ "$n" = 1 ] || echo s) (ignored while autoscaling is on)."
}
