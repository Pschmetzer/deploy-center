# shellcheck shell=bash
# lib/netbound.sh — time limits for git calls that go to the network. A connection that dropped without a reset (a VPN,
# a proxy, a Mac that slept) leaves git waiting for ever; in a background run that blocked every later one behind its lock.
#   git_net <git args...>   git, with a limit when the command talks to a remote: fetch, pull, push, ls-remote and submodule
#                           DEPLOYS_GIT_NET_SECS seconds (900), clone DEPLOYS_GIT_CLONE_SECS (14400: a big repo takes
#                           hours). Past it git and what it started end, exit 124, with a line on stderr. 0 = no limit.
#                           Every other git command runs as it is.
# A push that ran out of time may have gone through: callers report it as failed and never delete anything after it.

declare -F with_timeout >/dev/null || with_timeout() { local s="$1"; shift; if [ "$s" = 0 ]; then command "$@"; else perl -e 'alarm shift; exec @ARGV' "$s" "$@"; fi; }

git_net() {
  local a skip="" sub="" s name rc=0
  for a in "$@"; do
    if [ -n "$skip" ]; then skip=""; continue; fi
    case "$a" in -C|-c|--git-dir|--work-tree|--namespace|--exec-path|--config-env) skip=1 ;; -*) ;; *) sub="$a"; break ;; esac
  done
  case "$sub" in
    clone) name=DEPLOYS_GIT_CLONE_SECS; s="${DEPLOYS_GIT_CLONE_SECS:-14400}"; case "$s" in ''|*[!0-9]*) s=14400 ;; esac ;;
    fetch|pull|push|ls-remote|submodule) name=DEPLOYS_GIT_NET_SECS; s="${DEPLOYS_GIT_NET_SECS:-900}"; case "$s" in ''|*[!0-9]*) s=900 ;; esac ;;
    *) git "$@"; return ;;
  esac
  with_timeout "$s" git "$@" || rc=$?
  [ "$rc" != 124 ] || echo "git $sub: no answer after ${s}s ($name)" >&2
  return "$rc"
}
if declare -F par_fn >/dev/null; then par_fn git_net; fi
