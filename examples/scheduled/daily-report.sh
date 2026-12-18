#!/bin/bash
# daily-report.sh — the end-of-day report: `deploys evening` (merged, live, failed, still open; it keeps its own file and
# notification) and the state of the computer, in one file reports/day-<date>.txt. OFF until you switch it on.
# It starts no build, deploy or rollback and deletes nothing.
set -u
. "$(dirname "$0")/lib.sh"
out="$REPORTS/day-$(date +%Y-%m-%d).txt"
{
  echo "Day report, $(date '+%Y-%m-%d')"
  dc evening 2>&1 || echo "(deploys evening did not answer)"
  echo
  dc sys-watch --no-folders 2>&1
} > "$out"
dc notify "Day report is ready: $out"
