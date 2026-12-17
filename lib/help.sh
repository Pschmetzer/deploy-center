# shellcheck shell=bash
# lib/help.sh — the short overview `deploys` prints without a command. All commands are in the header of deploys
# (`deploys --help`). Sourced by deploys.
help_overview() {
  cat <<'OVERVIEW'
Usage: deploys <command> [...]   the most used ones:
  Deploy    changed | deploy <project> | deploy-changed [--yes] | rollback <project> [<deploy>]
  Look      status | watch <project> | logs <project> | history <project> | open <project>
  Safety    doctor | verify <project> | freeze | risk <project>
  Costs     cost | simulate
  Sessions  sessions | local-sessions
  PRs/Repos prs | repos status
  Start     setup | doctor --text | tips | where
All commands: deploys --help   the extra ones: deploys more   one command: deploys <command> --help
OVERVIEW
}
