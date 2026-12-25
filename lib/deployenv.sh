# shellcheck shell=bash
# lib/deployenv.sh — `deploys deploy <project> --env <name>`: the custom environments of a Vercel project (staging and the like).
# Sourced by deploys; uses vercel_project_ok, vercel_call, die, die_usage.

# env_word_ok <name>: `deploy --env <name>` is for custom environments only; production has its own rules and is never reached here.
env_word_ok() {
  case "${1:-}" in
    production|prod) die_usage "--env is for a custom environment such as staging. Production: deploys deploy <project>. Nothing was started." ;;
    preview|development) die_usage "A preview: deploys deploy <project> --preview. Nothing was started." ;;
    ''|-*|*[!A-Za-z0-9._-]*) die_usage "--env takes the name of a custom environment, such as staging" ;;
  esac
}
# vercel_custom_env <project> <name>: the environment's id. Vercel's answer decides that it is a custom one (its type is not production).
vercel_custom_env() {
  local all id; vercel_project_ok "$1"
  all="$(vercel_call "/v9/projects/$1/custom-environments" | jq -ce '.environments | arrays')" || die "Could not read the environments of $1. Nothing was started."
  id="$(jq -r --arg n "$2" '[.[] | select((.slug == $n or .id == $n) and .type != "production")][0].id // empty' <<<"$all")"
  [ -n "$id" ] || die "$1 has no custom environment \"$2\"$(jq -r 'map(.slug) | if length > 0 then " (there: " + join(", ") + ")" else "" end' <<<"$all"). Nothing was started."
  printf '%s' "$id"
}
