#!/bin/bash
# Which lines of deploys, lib/ and providers/ the tests run: the suites run with a bash xtrace into files, and
# scripts/coverage.py counts the lines and lists the functions no test reaches. Needs bash 4.1 or newer
# (BASH_XTRACEFD; on a Mac: brew install bash); CI runs it on Linux. No network, no real accounts: the same suites.
#   scripts/coverage.sh                   the quick suites (tests/all.sh --quick), then the table
#   scripts/coverage.sh --only perf       only some suites (any tests/all.sh option)
#   COVERAGE_FUNCTIONS=1 scripts/coverage.sh   also the functions never run, file by file
# The trace stays out of the terminal (its own file descriptor) and goes to a temp folder that is removed afterwards;
# the suites use made-up tokens only, so nothing secret ends up in it.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
if [ "${BASH_VERSINFO[0]}" -lt 4 ] || { [ "${BASH_VERSINFO[0]}" = 4 ] && [ "${BASH_VERSINFO[1]}" -lt 1 ]; }; then
  echo "coverage: needs bash 4.1 or newer for BASH_XTRACEFD (this is $BASH_VERSION)" >&2
  exit 2
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/dc-cov.XXXXXX")" || exit 1
trap 'rm -rf "$work"' EXIT
mkdir "$work/t"
# Read by every non-interactive bash the suites start (BASH_ENV): each traces into a file of its own.
cat > "$work/env.sh" <<'EOF'
# Only a bash with BASH_XTRACEFD (4.1+): on the Mac's /bin/bash 3.2 the trace would go into the stderr the tests read.
if [ -n "${DC_COV_DIR:-}" ] && [ -d "$DC_COV_DIR" ] && { [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" = 4 ] && [ "${BASH_VERSINFO[1]}" -ge 1 ]; }; }; then
  exec 19>>"$DC_COV_DIR/t.$$"
  BASH_XTRACEFD=19
  PS4='+${BASH_SOURCE:-}:${LINENO:-} '
  set -x
fi
EOF
[ $# -gt 0 ] || set -- --quick
DC_COV_DIR="$work/t" BASH_ENV="$work/env.sh" bash tests/all.sh "$@"
rc=$?
args=()
[ -n "${COVERAGE_FUNCTIONS:-}" ] && args+=(--functions)
echo
python3 -I scripts/coverage.py "$work/t" ${args[@]+"${args[@]}"}
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then python3 -I scripts/coverage.py "$work/t" --markdown >> "$GITHUB_STEP_SUMMARY"; fi
exit "$rc"
