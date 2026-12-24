# shellcheck shell=bash
# lib/x-ci-rerun.sh — `deploys ci-rerun`: start the failed jobs of the newest failed GitHub Actions run again.
#
#   deploys ci-rerun <project> [--yes]
#
# The project's repo and branch (deploys list); `gh run list --status failure` then `gh run rerun <id> --failed`
# (https://cli.github.com/manual/gh_run_rerun). Only the newest failed run of that branch. Actions minutes are billed
# by GitHub; asks first. Nothing runs this by itself.
# Sourced by deploys; uses all_json, die, die_usage, require_write, confirm_live.
# x-command: ci-rerun | run the failed jobs of a project's newest failed GitHub Actions run again | deploys ci-rerun <project> [--yes]

x_ci_rerun_main() {
  local p="" yes="" all row repo ref run id title
  local usage="Usage: deploys ci-rerun <project> [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  require_write "ci-rerun"
  command -v gh >/dev/null 2>&1 || die "deploys ci-rerun needs the gh CLI"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  row="$(jq -r --arg n "$p" '[.[]? | select(.name == $n or "\(.platform | ascii_downcase):\(.name)" == $n)][0] | select(.) | "\(.repo // "")\t\(.ref // "")"' <<<"$all")"
  [ -n "$row" ] || die "No project $p. See: deploys list"
  IFS=$'\t' read -r repo ref <<<"$row"
  [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "$p has no GitHub repo"
  # No branch in the list: the repo's default branch (master on older repos), not "main".
  [ -n "$ref" ] || ref="$(default_branch "$repo")"
  run="$(gh run list --repo "$repo" --branch "$ref" --limit 50 --json databaseId,displayTitle,workflowName,conclusion)" || die "Could not read the runs of $repo"
  # newest first: each workflow is judged by its newest run alone. One that still runs, was cancelled or went green
  # hides its older failures: running those again would build an old commit over the newer one.
  run="$(jq -c 'reduce .[] as $r ([]; if any(.[]; .workflowName == $r.workflowName) then . else . + [$r] end)
    | map(select(.conclusion == "failure" or .conclusion == "timed_out"))' <<<"$run")" || die "Could not read the runs of $repo"
  id="$(jq -r '.[0].databaseId // empty' <<<"$run")"
  [ -n "$id" ] || { echo "No failed run of $repo on $ref."; return 0; }
  title="$(jq -r '.[0].displayTitle // ""' <<<"$run")"
  confirm_live "Run the failed jobs of \"$title\" ($repo, run $id) again?" "$yes" "deploys ci-rerun $p" || return 1
  gh run rerun "$id" --failed --repo "$repo" || die "Could not start run $id again"
  echo "Started the failed jobs of run $id again."
}
