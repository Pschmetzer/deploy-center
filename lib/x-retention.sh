# shellcheck shell=bash
# lib/x-retention.sh — `deploys retention`: how long Vercel keeps each project's deployments. Reads only.
#
#   deploys retention [<project>...] [--json]
#
# `deploymentExpiration` of each project (GET /v9/projects, https://vercel.com/docs/rest-api/projects/update-an-existing-project,
# response). It is changed in the project's settings at Vercel: PATCH /v9/projects takes no such field.
# Sourced by deploys; uses die_usage, json, vercel_projects.
# x-command: retention | how long Vercel keeps each project's deployments (retention settings, reads only) | deploys retention [<project>...] [--json]

# ret_from <projects> <names JSON>: [{project, production, preview, errored, canceled, keep}] (days; null: not set). Pure.
ret_from() {
  jq -c --argjson n "$2" '[.[] | select(($n | length) == 0 or (.name as $x | $n | index($x)))
    | (.deploymentExpiration // {}) as $e | {project:.name, production:($e.expirationDaysProduction // null), preview:($e.expirationDays // null),
       errored:($e.expirationDaysErrored // null), canceled:($e.expirationDaysCanceled // null), keep:($e.deploymentsToKeep // null)}]
    | sort_by(.project)' <<<"$1"
}

x_retention_main() {
  local names=() all out usage="Usage: deploys retention [<project>...] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("${1#vercel:}") ;;
    esac
    shift
  done
  all="$(vercel_projects)" || return 1
  # A typo is named, not answered with "no project".
  local n
  for n in ${names[@]+"${names[@]}"}; do
    jq -e --arg n "$n" 'any(.[]; .name == $n)' <<<"$all" >/dev/null || die "No Vercel project named $n. The projects: deploys list"
  done
  out="$(ret_from "$(jq -c '.' <<<"$all")" "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'def d: if . == null then "-" else "\(.) d" end;
    if length == 0 then "No Vercel project found." else "Deployments are removed after (days); keep: production deployments kept anyway.",
      (.[] | "  \(.project): production \(.production | d), preview \(.preview | d), errored \(.errored | d), canceled \(.canceled | d), keep \(.keep // "-")") end' <<<"$out"
}
