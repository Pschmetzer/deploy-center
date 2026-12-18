#!/bin/bash
# cleanup-proposal.sh — once a week: what could be cleaned up, as a text file and one notice. OFF until you switch it on.
# It only proposes: reports/cleanup-<date>.txt holds the suggestions of `deploys sys-watch` (the biggest node_modules and
# build caches with the command to remove each, for you to run). It deletes nothing itself.
set -u
. "$(dirname "$0")/lib.sh"
out="$REPORTS/cleanup-$(date +%Y-%m-%d).txt"
n="$(dc sys-watch --json --top 15 2>/dev/null | jq -r '(.suggestions // []) | length' 2>/dev/null)"
case "$n" in
  ''|0) ;;   # nothing to propose: no file, no notice
  *) dc sys-watch --top 15 > "$out" 2>&1 || true
     dc notify "Cleanup proposal: $n suggestion(s) in $out (nothing was deleted)." ;;
esac
