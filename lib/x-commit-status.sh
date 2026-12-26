# shellcheck shell=bash
# lib/x-commit-status.sh — `deploys commit-status <project> [--yes]`: the commit status "deploy-center/live" on the commit
# the newest deploy of a project took live (IDEEN-NEU #166). A branch rule ("require status checks") and other tools can
# read it, which a tag or a comment does not give them. The deploy comes from the journal (live_last, lib/x-tag-live.sh).
# Without --yes it only says what it would set; observer mode refuses --yes. Setting the same state twice changes nothing
# on GitHub. Sourced by deploys; uses live_last_or_die, require_write, die, die_usage.
# x-command: commit-status | the status "deploy-center/live" on the commit the newest deploy took live (only with --yes) | deploys commit-status <project> [--context <name>] [--yes]

x_commit_status_main() {
  [ "${json:-0}" != 1 ] || die_usage "commit-status has no --json output: run it without --json."
  local p="" ctx="deploy-center/live" yes=0 l repo sha full platform
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --context) [ -n "${2:-}" ] || die_usage "--context takes a name"; ctx="$2"; shift ;;
      --yes) yes=1 ;;
      -*) die_usage "Usage: deploys commit-status <project> [--context <name>] [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys commit-status <project> [--context <name>] [--yes]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys commit-status <project> [--context <name>] [--yes]"
  [[ "$ctx" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]{0,99}$ ]] || die_usage "Not a status name: $ctx"
  l="$(live_last_or_die "$p" live)" || exit 1
  repo="$(jq -r .repo <<<"$l")"; sha="$(jq -r .sha <<<"$l")"; platform="$(jq -r .platform <<<"$l")"
  if [ "$yes" != 1 ]; then
    echo "Would set the status $ctx (success) on $repo at ${sha:0:7} (live on $platform/$p)."
    echo "Do it: deploys commit-status $p --yes"
    return 0
  fi
  require_write "commit-status"
  command -v gh >/dev/null 2>&1 || die "commit-status needs the GitHub CLI (gh) and its login"
  full="$sha"
  [ "${#full}" = 40 ] || full="$(gh api "repos/$repo/commits/$sha" --jq .sha 2>/dev/null)" || full=""
  [[ "$full" =~ ^[0-9a-f]{40}$ ]] || die "GitHub did not name the commit ${sha:0:7} of $repo"
  gh api -X POST "repos/$repo/statuses/$full" -f state=success -f "context=$ctx" -f "description=Live on $platform" >/dev/null 2>&1 \
    || die "GitHub did not set the status on ${full:0:7} (may this login write statuses of $repo?)"
  echo "Set $ctx (success) on $repo at ${full:0:7}."
}
