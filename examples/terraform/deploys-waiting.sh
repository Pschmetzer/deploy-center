#!/usr/bin/env bash
# For Terraform's data "external": what waits to go live, as {"count": "<n>", "names": "a,b"}.
# Read only. A `deploys changed` that fails makes the plan fail: "unknown" is not "nothing waits".
set -euo pipefail
list="$(deploys changed --json)"
printf '%s' "$list" | jq -ce '{count: (length | tostring), names: (map(.name) | join(","))}'
