# shellcheck shell=bash
# lib/x-redeploy.sh — `deploys redeploy <project> [--wait] [--yes]`: build the commit that is live once more, without what
# was pushed since (a changed variable, a build that depends on data from outside). `deploy` would take the newest commit.
# Without --yes it only shows what it would build. The start itself is `deploys deploy <project> --sha <live commit>`, so the
# window, the locks, the approvals and the budget hold as for any deploy.
# Sourced by deploys; uses resolve, need_cap, SELF, forced, force_reason, die, die_usage, json.
# x-command: redeploy | build the live commit of a project once more, without newer commits (only with --yes) | deploys redeploy <project> [--wait [--timeout 30m]] [--force "why"] [--yes]

x_redeploy_main() {
  local p="" yes=0 args=() sha force=() u='Usage: deploys redeploy <project> [--wait [--timeout 30m]] [--force "why"] [--yes]'
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --wait) args+=(--wait) ;;
      --timeout) [ -n "${2:-}" ] || die_usage "$u"; args+=(--timeout "$2"); shift ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) [ -z "$p" ] || die_usage "$u"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$u"
  resolve "$p"; need_cap "$PLAT" sha "build a given commit ($PNAME)"
  sha="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -r --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0].lastSha // empty')" || sha=""
  [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "Which commit of $PNAME is live is not known, so it cannot be built again. The newest one: deploys deploy $PLAT:$PNAME"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$PLAT" --arg n "$PNAME" --arg s "$sha" '{platform:$p, name:$n, sha:$s, wouldDeploy:true}'
    else echo "Would build ${sha:0:7} of $PNAME ($PLAT) again, the commit that is live. It costs one build. Nothing was started; do it: deploys redeploy $p --yes"; fi
    return 0
  fi
  [ "${forced:-0}" != 1 ] || force=(--force "${force_reason:-}")
  [ "${json:-0}" != 1 ] || args+=(--json)
  exec "$SELF" deploy "$PLAT:$PNAME" --sha "$sha" ${args[@]+"${args[@]}"} ${force[@]+"${force[@]}"}
}
