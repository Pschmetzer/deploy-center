#!/bin/bash
# The gate before a merge, on your own Mac: CI does not run for every pull request. One command for precheck,
# the suites of what changed, the website checks and the commits of this branch. Takes a few minutes.
#   scripts/ci-local.sh            against origin/main
#   scripts/ci-local.sh <ref>      against another base
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
base="${1:-origin/main}"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "ci-local.sh: no such ref: $base" >&2; exit 2; }
bad=""; times=""
step() {  # step <what> <command>...
  local what="$1"; shift
  local t0 rc=0; t0="$(date +%s)"
  echo "== $what"
  "$@" || rc=$?
  [ "$rc" = 0 ] || bad="$bad
  $what"
  times="$times
  $(( $(date +%s) - t0 )) s  $what$([ "$rc" = 0 ] || echo "  (failed)")"
}
step "precheck" scripts/precheck.sh
step "suites of what changed" env CHANGED_BASE="$base" bash tests/all.sh --changed
# build-docs.py also rewrites tracked pages, so the website is built and checked in a throwaway checkout of HEAD:
# a check must not leave changes behind.
tmp="$(mktemp -d)"
trap 'git worktree remove --force "$tmp/site-check" >/dev/null 2>&1; rmdir "$tmp" 2>/dev/null' EXIT
site_checks() {
  git worktree add --quiet --detach "$tmp/site-check" HEAD || return 1
  ( cd "$tmp/site-check" || exit 1
    python3 -I scripts/build-docs.py && python3 -I scripts/check-site.py && python3 -I scripts/check-links.py \
      && python3 -I scripts/check-a11y.py )
}
# The website is checked as committed (a worktree of HEAD): say so when site/ or docs/ has changes that are not.
dirty="$(git status --porcelain -- site docs 2>/dev/null | wc -l | tr -d ' ')"
[ "${dirty:-0}" = 0 ] || echo "ci-local: $dirty file(s) in site/ or docs/ are not committed; the website check below does not see them (commit them first)" >&2
step "website: build, pages, links, accessibility (the committed state)" site_checks
step "commits of this branch" scripts/check-public.sh --commits "$base..HEAD"
echo "ci-local: time per step:$times"
# The commit it passed for, in .git/ci-local-ok: release.sh --publish says when HEAD is another one.
stamp="$(git rev-parse --git-dir)/ci-local-ok"
if [ -n "$bad" ]; then rm -f "$stamp"; echo "ci-local: failed:$bad"; exit 1; fi
if [ -z "$(git status --porcelain)" ]; then git rev-parse HEAD > "$stamp"; else rm -f "$stamp"; echo "ci-local: the tree has uncommitted changes, so no stamp for release.sh was written" >&2; fi
echo "ci-local: ok"
