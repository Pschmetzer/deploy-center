# shellcheck shell=bash
# lib/x-comments.sh — `deploys comments`: the open Vercel preview comments of a project, to read before shipping.
#
#   deploys comments <project> [--branch <git branch>]
#
# Vercel CLI `vercel comments --project <p>` (https://vercel.com/docs/cli/comments): unresolved threads, of all branches
# unless --branch names one. Its output is shown as it is. Reads only; nothing is resolved or stopped.
# Sourced by deploys; uses die_usage, vercel_run, vercel_team.
# x-command: comments | open Vercel preview comments of a project, to read before shipping | deploys comments <project> [--branch <name>]

x_comments_main() {
  [ "${json:-0}" != 1 ] || die_usage "comments has no --json output: run it without --json."
  local p="" branch="" team args=()
  local usage="Usage: deploys comments <project> [--branch <name>]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --branch) branch="${2:-}"; [ -n "$branch" ] && [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ && "$branch" != -* ]] || die_usage "--branch takes a branch name. $usage"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  team="$(vercel_team)" || return 1
  args=(--project "$p"); if [ -n "$branch" ]; then args+=(--git-branch "$branch"); else args+=(--all-branches); fi
  [ -z "$team" ] || args+=(--scope "$team")
  vercel_run comments "${args[@]}"
}
