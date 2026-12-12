#!/bin/bash
# The CLI must run on the bash that macOS ships (3.2). What 3.2 does not know is listed in one place,
# scripts/check-bash32.py (opt-out per line: # bash32-ok); this adds, on a Mac, a parse of the same files with
# /bin/bash -n, the real 3.2 (CI: the test job on macos).
#   scripts/check-bash32.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
bad=0
python3 -I scripts/check-bash32.py || bad=1
if [ "$(uname -s)" = Darwin ] && [ -x /bin/bash ]; then
  while IFS= read -r f; do
    /bin/bash -n "$f" || { echo "check-bash32: /bin/bash -n $f failed" >&2; bad=1; }
  done < <(python3 -I scripts/check-bash32.py --list)
fi
[ "$bad" = 0 ] && echo "check-bash32: ok"
exit "$bad"
