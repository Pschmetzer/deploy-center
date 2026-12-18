#!/bin/bash
# A deploy that built but failed at start: the failure line of deploys logs gives the kind.
. "$(dirname "$0")/lib.sh"
set +e
k() { printf '%s\n' "$1" | cli error-kind --stdin --json | jq -r .kind; }
expect "exit 134 is out of memory" "$(k $'runtime failure: oom (exit 134)\nFATAL ERROR: Reached heap limit')" runtime-oom
expect "evicted is out of memory" "$(k 'runtime failure: evicted (out of memory or disk)')" runtime-oom
expect "another exit code is a crash" "$(k $'runtime failure: crash (exit 1)\nError: boom')" runtime-crash
expect "a timeout is the health check" "$(k 'runtime failure: health-check (timed out)')" health-check
expect "no open port is the health check" "$(k 'No open ports detected, continuing to scan')" health-check
expect "a build heap error stays a build memory error" "$(k 'FATAL ERROR: JavaScript heap out of memory')" memory
exit "$fails"
