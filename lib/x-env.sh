# shellcheck shell=bash
# lib/x-env.sh — `deploys env <verb>`: the dispatcher. pull and push are lib/envfile.sh.
# Sourced by deploys; uses die_usage.
# x-command: env | a project's environment variables to a .env file (0600) and back; push changes nothing without --yes | deploys env pull <project> [--target preview] [--out <file>] | env push <project> <file> --target production|preview [--yes]

# shellcheck source=lib/envfile.sh
. "${BASH_SOURCE[0]%/*}/envfile.sh"

x_env_main() {
  case "${1:-}" in
    pull) shift; env_pull "$@" ;;
    push) shift; env_push "$@" ;;
    -h|--help) echo "$ENV_USAGE" ;;
    *) die_usage "$ENV_USAGE" ;;
  esac
}
