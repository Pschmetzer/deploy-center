#!/bin/bash
# Smoke test on the simulator (IDEEN-12 C60): the Debug build starts in demo mode on an iPhone and an iPad, at the standard
# text size and at the largest accessibility size, and is still running after a few seconds. A screenshot of each goes to
# the folder given (default build/ios-smoke). Needs Xcode; nothing is sent anywhere and no account is used.
#   ios/smoke.sh /path/to/Debug-iphonesimulator/DeployCenter.app [project-name]
set -euo pipefail
app="${1:?usage: ios/smoke.sh <DeployCenter.app> [project-name]}"
name="${2:-}"
out="${SMOKE_OUT:-build/ios-smoke}"
mkdir -p "$out"
bundle="app.deploycenter.ios"
fail=0
# A simulator that never finishes booting used to hang the step until CI cancelled the whole job, with no hint why.
# Every simctl call now has a limit, and a step that runs over says which one and how long it waited (macOS has no
# timeout(1); this is plain bash 3.2).
within() {
  local secs="$1" pid dog rc=0; shift
  "$@" & pid=$!
  ( sleep "$secs"; kill "$pid" 2>/dev/null ) >/dev/null 2>&1 & dog=$!
  wait "$pid" || rc=$?
  kill "$dog" 2>/dev/null || true; wait "$dog" 2>/dev/null || true
  [ "$rc" = 143 ] && echo "     $(date +%T) stopped after ${secs}s: $*"
  return "$rc"
}
first_of() { xcrun simctl list devices available | { grep -E "^ +$1" || true; } | head -1 | sed -E 's/^ +(.*) \(([0-9A-F-]{36})\).*/\2/' || true; }
for kind in iPhone iPad; do
  udid="$(first_of "$kind")"
  if [ -z "$udid" ]; then echo "skip $kind: no simulator"; continue; fi
  echo "     $(date +%T) $kind: booting $udid"
  within 60 xcrun simctl boot "$udid" 2>/dev/null || true
  if ! within "${SMOKE_BOOT_SECS:-420}" xcrun simctl bootstatus "$udid" -b >/dev/null; then
    echo "FAIL $kind: the simulator did not finish booting"; fail=1
    within 60 xcrun simctl shutdown "$udid" 2>/dev/null || true
    continue
  fi
  echo "     $(date +%T) $kind: booted"
  within 180 xcrun simctl install "$udid" "$app"
  for size in large accessibility-extra-extra-extra-large; do
    within 60 xcrun simctl ui "$udid" content_size "$size"
    within 60 xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    args=(-demo)
    [ -n "$name" ] && args+=(-open "$name")
    within 120 xcrun simctl launch "$udid" "$bundle" "${args[@]}" >/dev/null
    sleep 6
    # A crashed app has no pid any more.
    if within 60 xcrun simctl spawn "$udid" launchctl list | grep -q "UIKitApplication:$bundle"; then
      echo "ok   $kind, $size: running"
    else
      echo "FAIL $kind, $size: the app is not running"; fail=1
    fi
    within 60 xcrun simctl io "$udid" screenshot "$out/$kind-$size.png" >/dev/null || echo "     no screenshot for $kind, $size"
  done
  within 60 xcrun simctl ui "$udid" content_size large || true
  within 60 xcrun simctl shutdown "$udid" 2>/dev/null || true
done
exit "$fail"
