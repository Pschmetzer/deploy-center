# shellcheck shell=bash
# lib/confirm.sh — the yes before a change to a live service. Sourced by deploys; uses die.

# confirm_live <question> <yes: 1 or ""> <command to repeat>: before a change to a live service: --yes, or "y" on a
# terminal; without one nothing is changed. Returns 1 on "no".
confirm_live() {
  local ans
  [ -z "${2:-}" ] || return 0
  [ -t 0 ] && [ -t 1 ] || die "Nothing was changed. To go ahead: $3 --yes"
  printf '%s [y/N] ' "$1"
  read -r ans || ans=""
  case "$ans" in y|Y|yes|YES) ;; *) echo "Nothing was changed."; return 1 ;; esac
}
