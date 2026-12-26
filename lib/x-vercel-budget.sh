# shellcheck shell=bash
# lib/x-vercel-budget.sh — `deploys vercel-budget`: Vercel's own Spend Management budget, shown and set.
#
#   deploys vercel-budget [<project>]                       the team's budget, or the project's, and the spend
#   deploys vercel-budget [<project>] --set <dollars> [--yes]
#
# Vercel CLI (`vercel billing budgets inspect|set`, https://vercel.com/docs/cli/budgets); its output is shown as it
# is. --set asks first (without a terminal it needs --yes) and only sets the amount: no --pause, no webhook. Deploy
# Center itself sets no budget.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, vercel_run, vercel_team.
# x-command: vercel-budget | show or set Vercel's Spend Management budget (team or project) | deploys vercel-budget [<project>] [--set <dollars>] [--yes]

x_vercel_budget_main() {
  [ "${json:-0}" != 1 ] || die_usage "vercel-budget has no --json output: run it without --json."
  local p="" amount="" yes="" team args=()
  local usage="Usage: deploys vercel-budget [<project>] [--set <dollars>] [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --set) amount="${2:-}"; [[ "$amount" =~ ^[0-9]+$ ]] || die_usage "--set takes whole dollars. $usage"; shift ;;
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  team="$(vercel_team)" || return 1
  [ -z "$p" ] || args+=(--project "$p")
  [ -z "$team" ] || args+=(--scope "$team")
  if [ -z "$amount" ]; then vercel_run billing budgets inspect ${args[@]+"${args[@]}"}; return; fi
  require_write "vercel-budget --set"
  confirm_live "Set Vercel's budget for ${p:-the whole team} to \$$amount?" "$yes" "deploys vercel-budget${p:+ $p} --set $amount" || return 1
  vercel_run billing budgets set --amount "$amount" ${args[@]+"${args[@]}"}
}
