# shellcheck shell=bash
# lib/x-env.sh — `deploys env <project>`: which environment variables a project has, by name (Vercel, Render).
#
#   deploys env <project> [--json]     names and targets, never a value
#
# Reads only; the values are not even kept while reading. Comparing production with preview: deploys env-diff. How old they
# are: deploys env-age. Setting one stays with the host's own tool, which asks for it itself.
# Sourced by deploys; uses resolve, <p>_env_names, die, die_usage, json, table.
# x-command: env | the environment variables of a project by name and target; reads only, never shows a value | deploys env <project> [--json]

env_list() {
  local names; names="$("${PLAT}_env_names" "$PID")" || die "Could not read the variables of $PNAME"
  if [ "${json:-0}" = 1 ]; then jq -c --arg n "$PNAME" --arg p "$PLAT" '{project:$n, platform:$p, variables:(sort_by(.key))}' <<<"$names"; return 0; fi
  if [ "$(jq length <<<"$names")" = 0 ]; then echo "$PNAME has no variables of its own."; return 0; fi
  jq -r 'sort_by(.key)[] | [.key, (.targets | join(", "))] | @tsv' <<<"$names" | (printf 'NAME\tTARGETS\n'; cat) | table
}
x_env_main() {
  local p="" u='Usage: deploys env <project> [--json]   (names only; it sets nothing)'
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) [ -z "$p" ] || die_usage "$u"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$u"
  resolve "$p"
  declare -F "${PLAT}_env_names" >/dev/null || die "deploys cannot read the variables of $PLAT"
  env_list
}
