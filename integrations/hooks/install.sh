#!/bin/bash
# install.sh — puts the Deploy Center pre-push hook into a repository without losing the one it may have.
#
#   integrations/hooks/install.sh [REPO]               install (or update) into REPO (default: the current repo)
#   integrations/hooks/install.sh [REPO] --uninstall   take it out again, and put the old hook back
#
# A pre-push hook that is already there (not this one) is kept as pre-push.local and runs first, with the same
# arguments and refs: when it says no, the push stops as before. With core.hooksPath (husky, lefthook, a shared
# folder) nothing is changed: the script says which line to add to that tool instead.
# The hook only warns about builds a push would start; it deploys nothing (README.md next to this file).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
src="$here/pre-push"
marker='pre-push — before a push, say how many builds'
repo="." mode=install
for a in "$@"; do
  case "$a" in
    --uninstall) mode=uninstall ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown option $a (--uninstall)" >&2; exit 1 ;;
    *) repo="$a" ;;
  esac
done
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { echo "$repo is not a git repository." >&2; exit 1; }
if hp="$(git -C "$repo" config --get core.hooksPath 2>/dev/null)" && [ -n "$hp" ]; then
  echo "This repository runs its hooks from core.hooksPath ($hp), managed by another tool: nothing changed." >&2
  echo "Add this line to its pre-push hook instead (it passes the refs and the arguments on):" >&2
  echo "  \"$src\" \"\$@\"" >&2
  exit 1
fi
hooks="$(git -C "$repo" rev-parse --git-path hooks)"
case "$hooks" in /*) ;; *) hooks="$(cd "$repo" && pwd -P)/$hooks" ;; esac
mkdir -p "$hooks"
dst="$hooks/pre-push" keep="$hooks/pre-push.local"
ours() { [ -f "$1" ] && grep -qF "$marker" "$1"; }

if [ "$mode" = uninstall ]; then
  ours "$dst" || { echo "The pre-push hook in $hooks is not Deploy Center's: nothing changed."; exit 0; }
  rm -f "$dst"
  if [ -e "$keep" ]; then mv "$keep" "$dst"; echo "Removed; your earlier pre-push hook is back."; else echo "Removed."; fi
  exit 0
fi

if [ -e "$dst" ] && ! ours "$dst"; then
  [ ! -e "$keep" ] || { echo "$keep exists already: move it away first, then run this again." >&2; exit 1; }
  mv "$dst" "$keep"
  echo "Your pre-push hook is kept as pre-push.local and runs first."
fi
# Through a temp file in the same folder and one mv: a push at this moment sees the old hook or the new one.
cp "$src" "$dst.tmp.$$" && chmod 755 "$dst.tmp.$$" && mv -f "$dst.tmp.$$" "$dst"
echo "Installed: $dst (warns before a push that would start builds; git config deploys.prepush.block true to stop it)."
