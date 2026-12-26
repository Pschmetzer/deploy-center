#!/bin/bash
# build-watch.sh — Claude Code monitor (plugin deploy-center, monitors/monitors.json). It starts the first time the
# skill deploys-ship runs, and prints one line when a build starts, goes live or fails; Claude gets each line as a
# notification, so nobody has to ask "is it live yet?".
#
# Read-only: it calls `deploys status --json --no-github` and nothing else. It never deploys and never retries.
# It ends by itself: 20 minutes after the last build it saw, or after 2 hours. Silent when nothing changes, when
# `deploys` or `jq` is missing, and with DEPLOYS_BUILD_WATCH=off (monitors do not get the plugin's options).
#
# Env: DEPLOYS_BUILD_WATCH_EVERY  seconds between two looks (default 30)
#      DEPLOYS_BUILD_WATCH_IDLE   seconds without a build after which it ends (default 1200)

case "${DEPLOYS_BUILD_WATCH:-}" in off|false|0|no) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0
cli="$(dirname "$0")/../bin/deploys"
[ -x "$cli" ] || cli="$(command -v deploys)" || exit 0
num() { case "$1" in ''|*[!0-9]*|0*) echo "$2" ;; *) echo "$1" ;; esac; }
every="$(num "${DEPLOYS_BUILD_WATCH_EVERY:-}" 30)"; idle="$(num "${DEPLOYS_BUILD_WATCH_IDLE:-}" 1200)"

# One line per project: its state (building, failed, other), then platform:name. Names come from the hosts: only plain ones.
look() {
  "$cli" status --json --no-github 2>/dev/null </dev/null | jq -r 'if type != "array" then error("no list") else .[]
    | select((.platform | type) == "string" and (.name | type) == "string")
    | "\(.platform):\(.name)" as $ref | select($ref | test("\\A[A-Za-z0-9._:/-]{1,120}\\z"))
    | "\(if .building == true then "building" elif .failed == true then "failed" else "other" end) \($ref)" end' 2>/dev/null
}
before="" last=$SECONDS
while [ "$SECONDS" -lt 7200 ] && [ $((SECONDS - last)) -lt "$idle" ]; do
  now="$(look)"
  # A look that failed says nothing: the state before it stays.
  if [ -n "$now" ]; then
    case "$now" in *"building "*) last=$SECONDS ;; esac
    while read -r state ref; do
      old="$(printf '%s\n' "$before" | awk -v r="$ref" '$2 == r { print $1; exit }')"
      case "$old>$state" in
        building\>building) ;;
        *\>building) echo "Deploy Center: $ref is building" ;;
        # other>failed: a build that started and failed between two looks. Not on the first look (no old state).
        building\>failed|other\>failed) echo "Deploy Center: the build of $ref failed. Read-only analysis: /deploy-center:deploys-diagnose $ref" ;;
        building\>other) echo "Deploy Center: $ref finished building (deploys status shows whether it is live)" ;;
      esac
    done <<<"$now"
    before="$now"
  fi
  sleep "$every"
done
exit 0
