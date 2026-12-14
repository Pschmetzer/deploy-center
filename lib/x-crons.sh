# shellcheck shell=bash
# lib/x-crons.sh — `deploys crons`: the Vercel cron jobs of the projects. Reads only.
#
#   deploys crons [<project>...] [--json]
#
# `crons` of each project (GET /v9/projects, https://vercel.com/docs/rest-api/projects/update-an-existing-project,
# response): definitions (path, schedule), and disabledAt when they are off. Switching them off is in the project's
# settings at Vercel: no documented request does it from here.
# Sourced by deploys; uses die_usage, json, vercel_projects.
# x-command: crons | the Vercel cron jobs of your projects, with schedule and on/off (reads only) | deploys crons [<project>...] [--json]

# cron_from <projects> <names JSON>: [{project, enabled, crons:[{path, schedule}]}] of the projects that have any. Pure.
cron_from() {
  jq -c --argjson n "$2" '[.[] | select(($n | length) == 0 or (.name as $x | $n | index($x)))
    | select((.crons.definitions // []) | length > 0)
    | {project:.name, enabled:(.crons.disabledAt == null), crons:[.crons.definitions[] | {path, schedule}]}] | sort_by(.project)' <<<"$1"
}

x_crons_main() {
  local names=() all out usage="Usage: deploys crons [<project>...] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  all="$(vercel_projects)" || return 1
  out="$(cron_from "$all" "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'if length == 0 then "No Vercel cron jobs found." else .[] | "\(.project)\(if .enabled then "" else " (switched off)" end):", (.crons[] | "  \(.schedule)  \(.path)") end' <<<"$out"
}
