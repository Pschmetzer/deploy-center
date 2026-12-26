#!/bin/bash
# A `# shellcheck disable=` silences a warning for good. Each one needs a reason, and there is a ceiling so they do not
# pile up unnoticed: raise it on purpose (in the same PR, with the reason) or fix the code instead.
#   scripts/check-disables.sh
set -euo pipefail
cd "$(dirname "$0")/.."
max=150   # 150: warnings that had piled up on main, each looked at for release 0.19.0; 103: the answers of lib/verify-page.sh, read by lib/verify.sh; 102: two more with a reason, merged while CI was off; 100: two more with a reason, merged while CI was off; 98: TEAM_POLICY_WHY in lib/teampolicy.sh (read by lib/team.sh); 97: the CODEOWNERS glob in lib/x-policy.sh (merged while the ceiling was 96); 96: one more with a reason, merged while CI was off; 82 at round 12 part B; 91: the glob column of tests/suites-map.txt; 95: disables with a reason in newer lib/ and test code (merged before this ceiling was checked)
# Tracked files only: node_modules after `npm ci` (and other untracked files) would count on one Mac and not on another.
n="$(git grep -hE '#[[:space:]]*shellcheck[[:space:]]+disable=' -- deploys lib providers scripts release.sh build.sh tests integrations 2>/dev/null | grep -v 'check-disables' | wc -l | tr -d ' ')"
# The reason: on the same line after the codes, or a comment on the line above.
bare="$(git grep -nE '#[[:space:]]*shellcheck[[:space:]]+disable=[A-Z0-9,]+[[:space:]]*$' -- deploys lib providers scripts release.sh build.sh tests integrations 2>/dev/null | grep -v 'check-disables' \
  | while IFS=: read -r f l _; do sed -n "$((l - 1))p" "$f" | grep -qE '^[[:space:]]*#' || echo "  $f:$l"; done)" || true
if [ -n "$bare" ]; then printf 'check-disables: a shellcheck disable without a reason (write it behind the codes):\n%s\n' "$bare" >&2; exit 1; fi
if [ "$n" -gt "$max" ]; then echo "check-disables: $n 'shellcheck disable' lines (limit $max)" >&2; exit 1; fi
echo "check-disables: ok ($n of $max, each with a reason)"
