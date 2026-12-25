# shellcheck shell=bash
# lib/x-redeploy.sh — `deploys redeploy <project> [--json]`: how to build the commit that is live once more, without what
# was pushed since (after a changed variable, for example). It names the live commit and prints the command that builds it,
# `deploys deploy <platform>:<project> --sha <commit>`. It starts nothing itself: a start always goes through `deploy`, with
# the deploy window, locks, approvals and the question of the Claude permission gate.
# Sourced by deploys; uses resolve, need_cap, SELF, die, die_usage, json.
# x-command: redeploy | which commit is live, and the command that builds it once more without newer commits; starts nothing | deploys redeploy <project> [--json]

x_redeploy_main() {
  local p="" sha u='Usage: deploys redeploy <project> [--json]   (starts nothing; it prints the deploy command for the live commit)'
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) [ -z "$p" ] || die_usage "$u"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$u"
  resolve "$p"; need_cap "$PLAT" sha "build a given commit ($PNAME)"
  sha="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -r --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0].lastSha // empty')" || sha=""
  [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "Which commit of $PNAME is live is not known, so it cannot be built again. The newest one: deploys deploy $PLAT:$PNAME"
  if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$PLAT" --arg n "$PNAME" --arg s "$sha" '{platform:$p, name:$n, sha:$s, command:"deploys deploy \($p):\($n) --sha \($s)"}'
  else echo "${sha:0:7} is live for $PNAME ($PLAT). To build it once more (one build): deploys deploy $PLAT:$PNAME --sha $sha"; fi
}
