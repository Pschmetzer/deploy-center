# shellcheck shell=bash
# lib/x-groups.sh — `deploys groups`: the short way to `deploys group list`. Reads only.
# Sourced by deploys; uses groups_main (lib/groups.sh), die, die_usage, json.
# x-command: groups | your deploy groups and those of deploy-center.json; --graph draws the order | deploys groups [--graph] [--json]

x_groups_main() {
  declare -F groups_main >/dev/null || die "lib/groups.sh is not next to deploys."
  groups_main list "$@"
}
