# shellcheck shell=bash
# lib/confirm.sh — the yes before a change to a live service. Sourced by deploys; uses die.

# confirm_live <question> <yes: 1 or ""> <command to repeat>: before a change to a live service: --yes, or "y" on a
# terminal; without one nothing is changed. Returns 1 on "no".
# The question goes to stderr and the answer is read from the terminal (/dev/tty), so `deploys deploy p | tee log` and --json
# output keep working with a person typing. It waits DEPLOYS_CONFIRM_TIMEOUT seconds (default: no limit; a hung SSH session
# then ends with "nothing was changed").
# go_question <deploy|rollback|cancel> <project>: what confirm_live asks before one of them.
go_question() { case "$1" in deploy) echo "Start a deploy of $2?" ;; rollback) echo "Roll back $2?" ;; *) echo "Stop the build of $2?" ;; esac; }

confirm_live() {
  local ans="" tty="" t="${DEPLOYS_CONFIRM_TIMEOUT:-}"
  [ -z "${2:-}" ] || return 0
  # stdin a terminal (the usual case), or else the terminal itself when stdin is a pipe but a person sits at it.
  if [ -t 0 ]; then tty=/dev/stdin
  elif [ -t 2 ] && [ -r /dev/tty ] && { : < /dev/tty; } 2>/dev/null; then tty=/dev/tty; fi
  [ -n "$tty" ] && [ -t 2 ] || die "Nothing was changed. To go ahead: $3 --yes"
  printf '%s [y/N] ' "$1" >&2
  case "$t" in ''|*[!0-9]*) read -r ans < "$tty" || ans="" ;; *) read -r -t "$t" ans < "$tty" || ans="" ;; esac
  case "$ans" in y|Y|yes|YES) ;; *) echo "Nothing was changed." >&2; return 1 ;; esac
}
