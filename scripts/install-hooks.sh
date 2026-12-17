#!/bin/bash
# Turns on the hooks in .githooks/ for this clone and its worktrees (git config core.hooksPath).
#   scripts/install-hooks.sh               on
#   scripts/install-hooks.sh --uninstall   off
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "install-hooks.sh: $*" >&2; exit 1; }
cur="$(git config --get core.hooksPath || true)"
case "${1:-}" in
  --uninstall)
    [ "$cur" = .githooks ] || { echo "The hooks of this repository are not on."; exit 0; }
    git config --unset core.hooksPath; echo "Hooks off."; exit 0 ;;
  "") ;;
  *) echo "Usage: scripts/install-hooks.sh [--uninstall]" >&2; exit 2 ;;
esac
[ -z "$cur" ] || [ "$cur" = .githooks ] || die "core.hooksPath is already \"$cur\"; not replaced"
# core.hooksPath makes git ignore .git/hooks: say so instead of switching off hooks of your own.
if [ -z "$cur" ]; then
  for f in "$(git rev-parse --git-common-dir)"/hooks/*; do
    case "$f" in *.sample) continue ;; esac
    [ ! -x "$f" ] || die "you have a hook of your own, $f, which would no longer run; move it first"
  done
fi
git config core.hooksPath .githooks
echo "Hooks on: git push now runs .githooks/pre-push (private words: ~/.config/deploys/private-words)."
