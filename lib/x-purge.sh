# shellcheck shell=bash
# lib/x-purge.sh — `deploys purge`: empty a Vercel project's CDN and Data cache without a deploy.
#
#   deploys purge <project> [--type cdn|data] [--yes]
#
# Vercel CLI `vercel cache purge --project <p>` (https://vercel.com/docs/cli/cache): without --type the CDN, Runtime and
# Data caches. Vercel notes that on some plans a shared cache is emptied for every project of the team. Asks first.
# Sourced by deploys; uses die_usage, require_write, confirm_live, vercel_run, vercel_team, journal_cli.
# x-command: purge | empty a Vercel project's CDN and Data cache without a deploy | deploys purge <project> [--type cdn|data] [--yes]

x_purge_main() {
  [ "${json:-0}" != 1 ] || die_usage "purge has no --json output: run it without --json."
  local p="" type="" yes="" team args=()
  local usage="Usage: deploys purge <project> [--type cdn|data] [--yes]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --type) type="${2:-}"; case "$type" in cdn|data) ;; *) die_usage "--type is cdn or data" ;; esac; shift ;;
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  require_write "purge"
  team="$(vercel_team)" || return 1
  args=(--project "$p" --yes); [ -z "$type" ] || args+=(--type "$type"); [ -z "$team" ] || args+=(--scope "$team")
  confirm_live "Empty the ${type:-CDN, Runtime and Data} cache of $p? The first requests afterwards are slower; on some plans a shared cache is emptied for the whole team." "$yes" "deploys purge $p${type:+ --type $type}" || return 1
  vercel_run cache purge "${args[@]}" || return 1
  # "other", not "live": no deploy, so it counts in no deploy number and ends no outage.
  journal_cli vercel "$p" other "Cache emptied (${type:-all}) from the terminal"
}
