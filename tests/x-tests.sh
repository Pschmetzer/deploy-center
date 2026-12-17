#!/bin/bash
# Runs every tests/x/*.sh: one file per extra command (lib/x-<name>.sh). A new extra command adds its test file
# there and changes neither ci.yml nor tests/suites.txt. Run: tests/x-tests.sh [name]
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0; n=0; failed=()
for f in tests/x/*${1:-}*.sh; do
  [ -f "$f" ] && [ "$(basename "$f")" != lib.sh ] || continue
  n=$((n+1))
  echo "== $f"
  bash "$f" || { fails=$((fails+1)); failed+=("$f"); }
done
[ "$n" -gt 0 ] || { echo "FAIL: no tests found"; exit 1; }
echo "x-tests: $n files, $fails failed"
# The files by name: in a long run their own FAIL lines are hundreds of lines up.
[ "${#failed[@]}" = 0 ] || printf '  failed: %s\n' "${failed[@]}"
[ "$fails" = 0 ]
