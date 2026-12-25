# shellcheck shell=bash
# lib/x-redeploy.sh — `deploys redeploy <project>`: the commit that is live, built and put live once more, without a push.
#
#   deploys redeploy <project> [--wait [--timeout 30m]] [--yes] [--dry-run]
#
# It asks first; without a terminal it needs --yes. The start itself is `deploys deploy <project> --sha <live commit>`, so
# the deploy window, locks, limits, approvals, hooks and the journal apply as for any other start.
# Sourced by deploys; uses resolve, need_cap, meta_str, confirm_live, die, die_usage, SELF, forced, force_reason, json.
# x-command: redeploy | build and put live the live commit once more, without a push (asks first) | deploys redeploy <project> [--wait] [--yes] [--dry-run]

x_redeploy_main() {
  local usage='Usage: deploys redeploy <project> [--wait [--timeout 30m]] [--yes] [--dry-run]'
  local p="" wait_="" yes="" dry="" wto="" row sha label args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --wait) wait_=1 ;;
      --timeout) [ -n "${2:-}" ] || die_usage "$usage"; wto="$2"; shift ;;
      --yes) yes=1 ;;
      --dry-run|-n) dry=1 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  safe_name "$p"
  resolve "$p"; label="$(meta_str "$PLAT" label)"
  need_cap "$PLAT" sha "deploy a given commit, so the live one cannot be built again from here"
  row="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')" || row=""
  [ -n "$row" ] || die "$PNAME could not be read from $label"
  sha="$(jq -r '.lastSha // empty' <<<"$row")"
  [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "The live commit of $PNAME is not known, so there is nothing to build again."
  if [ -n "$dry" ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$PLAT" --arg n "$PNAME" --arg s "$sha" '{platform:$p, name:$n, wouldDeploy:true, sha:$s}'
    else echo "Would deploy $label: $PNAME again at ${sha:0:7}. Nothing was started."; fi
    return 0
  fi
  confirm_live "Build ${sha:0:7}, the live commit of $PNAME, once more and put it live?" "$yes" "deploys redeploy $p" || return 1
  [ -z "$wait_" ] || args+=(--wait)
  [ -z "$wto" ] || args+=(--timeout "$wto")
  [ "${forced:-0}" != 1 ] || args+=(--force "${force_reason:-}")
  [ "${json:-0}" != 1 ] || args+=(--json)
  "$SELF" deploy "$PLAT:$PNAME" --sha "$sha" ${args[@]+"${args[@]}"}
}
