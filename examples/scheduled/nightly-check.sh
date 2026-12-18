#!/bin/bash
# nightly-check.sh — a nightly look at this computer and your Claude sessions. OFF until you switch it on (README.md).
#   deploys sys-watch --json     disk, memory, battery, containers, big caches (reads only)
#   deploys stuck-checks --json  test and type-check runs of your Claude sessions that run too long (lists only, no --yes)
#   deploys notify check         a notice about a red build, a signed-out Claude account or a waiting session, once each
# It writes reports/nightly-<date>.txt in your config folder and sends one notice when the computer is not "ok" or a run
# is stuck. It deletes nothing, ends nothing, starts no build, deploy or rollback.
set -u
. "$(dirname "$0")/lib.sh"
out="$REPORTS/nightly-$(date +%Y-%m-%d).txt"
sw="$(dc sys-watch --json 2>/dev/null)" || sw='{}'
sc="$(dc stuck-checks --json 2>/dev/null)" || sc='{}'
{
  echo "Nightly check, $(date '+%Y-%m-%d %H:%M')"
  dc sys-watch 2>&1
  echo
  dc stuck-checks 2>&1
} > "$out"
status="$(printf '%s' "$sw" | jq -r '.status // "unknown"')"
stuck="$(printf '%s' "$sc" | jq -r '(.stuck // []) | length')"
if [ "$status" != ok ] && [ "$status" != unknown ] || [ "${stuck:-0}" != 0 ]; then
  dc notify "Nightly check: computer $status, ${stuck:-0} stuck run(s). Report: $out"
fi
dc notify check >/dev/null 2>&1 || true
