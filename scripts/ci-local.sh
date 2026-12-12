#!/bin/bash
# The gate before a merge, on your own Mac: CI does not run for every pull request. One command for precheck,
# the suites of what changed, the website checks and the commits of this branch. Takes a few minutes.
#   scripts/ci-local.sh            against origin/main
#   scripts/ci-local.sh <ref>      against another base
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
base="${1:-origin/main}"
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "ci-local.sh: no such ref: $base" >&2; exit 2; }
bad=""
step() {  # step <what> <command>...
  local what="$1"; shift
  echo "== $what"
  "$@" || bad="$bad
  $what"
}
step "precheck" scripts/precheck.sh
step "suites of what changed" env CHANGED_BASE="$base" bash tests/all.sh --changed
step "build the docs" python3 -I scripts/build-docs.py
step "site" python3 -I scripts/check-site.py
step "links" python3 -I scripts/check-links.py
step "accessibility" python3 -I scripts/check-a11y.py
step "commits of this branch" scripts/check-public.sh --commits "$base..HEAD"
if [ -n "$bad" ]; then echo "ci-local: failed:$bad"; exit 1; fi
echo "ci-local: ok"
