#!/bin/bash
# bump-vercel-cli.sh [<version>|latest] [--check] — the pinned version of the Vercel CLI, moved in one go: the Action's
# default (the source), its README, the Dockerfile and the CI examples. Without a version: the newest one npm names.
# --check changes nothing and exits 1 when a newer one is out. A test in integrations/tests/run.sh holds them together.
set -euo pipefail
cd "${DEPLOYS_REPO_ROOT:-$(dirname "$0")/..}"
want="" check=0
for a in "$@"; do case "$a" in --check) check=1 ;; -*) echo "Usage: scripts/bump-vercel-cli.sh [<version>|latest] [--check]" >&2; exit 2 ;; *) want="$a" ;; esac; done
old="$(sed -n '/^  vercel-cli-version:/,/default:/s/^ *default: "\([0-9.]*\)"/\1/p' integrations/action/action.yml)"
plain='^[0-9]+\.[0-9]+\.[0-9]+$'
[[ "$old" =~ $plain ]] || { echo "No pinned version found in integrations/action/action.yml" >&2; exit 1; }
if [ -z "$want" ] || [ "$want" = latest ]; then want="$(npm view vercel version)" || { echo "npm did not name the newest version" >&2; exit 1; }; fi
[[ "$want" =~ $plain ]] || { echo "Not a version: $want" >&2; exit 2; }
if [ "$want" = "$old" ]; then echo "The Vercel CLI is pinned to $old already."; exit 0; fi
if [ "$check" = 1 ]; then echo "The Vercel CLI is pinned to $old; $want is out (scripts/bump-vercel-cli.sh $want)."; exit 1; fi
# action.yml, which says what is pinned, goes last: a run that broke off is simply repeated.
src=integrations/action/action.yml
files="$(grep -rlF --exclude-dir=node_modules -- "$old" integrations/action integrations/docker integrations/tests/run.sh examples | { grep -vxF "$src" || true; })"
files="${files:+$files$'\n'}$src"
n=0
while IFS= read -r f; do
  # Only the version itself: 65.12.1 is not part of 165.12.10.
  sed -i.bak -E "s/(^|[^0-9.])${old//./\\.}([^0-9.]|\$)/\1$want\2/g" "$f"
  rm -f "$f.bak"
  echo "  $f"; n=$((n + 1))
done <<<"$files"
echo "Vercel CLI $old -> $want in $n files. Next: integrations/tests/run.sh"
