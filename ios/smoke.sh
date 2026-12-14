#!/bin/bash
# Smoke test on the simulator (IDEEN-12 C60): the Debug build starts in demo mode on an iPhone, the smallest iPhone, an iPad
# and the largest iPad, at the standard and the largest accessibility text size and in dark mode with more contrast, and
# is still running after a few seconds and after each of its links (deploycenter://…). Landscape needs the Simulator
# app's menu (simctl cannot rotate) and is left to the hand check. A screenshot of each goes to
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
first_of() { xcrun simctl list devices available | { grep -E "^ +($1)" || true; } | head -1 | sed -E 's/^ +(.*) \(([0-9A-F-]{36})\).*/\2/' || true; }
# launch_check <label> [extra launch args]: start the demo afresh, see it still runs after a few seconds, keep a screenshot.
launch_check() {
  local label="$1"; shift
  within 60 xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  local args=(-demo)
  [ -n "$name" ] && args+=(-open "$name")
  within 120 xcrun simctl launch "$udid" "$bundle" "${args[@]}" "$@" >/dev/null
  sleep 6
  alive "$label"
  within 60 xcrun simctl io "$udid" screenshot "$out/$kind-$label.png" >/dev/null || echo "     no screenshot for $kind, $label"
}
# A crashed app has no pid any more.
alive() {
  if within 60 xcrun simctl spawn "$udid" launchctl list | grep -q "UIKitApplication:$bundle"; then
    echo "ok   $kind, $1: running"
  else
    echo "FAIL $kind, $1: the app is not running"; fail=1
  fi
}
# The usual iPhone, the smallest one (320 points wide, where rows wrap first) and the largest iPad. SMOKE_DEVICES
# narrows it, e.g. SMOKE_DEVICES=iPhone for a quick run. A kind without a simulator is skipped.
for kind in ${SMOKE_DEVICES:-iPhone iPhone-small iPad iPad-large}; do
  case "$kind" in
    iPhone-small) pattern='iPhone (SE|16e)' ;;
    iPad-large) pattern='iPad Pro .*13' ;;
    *) pattern="$kind" ;;
  esac
  udid="$(first_of "$pattern")"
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
    launch_check "$size"
  done
  within 60 xcrun simctl ui "$udid" content_size large || true
  # Dark mode with more contrast: the warning text, the toast material and the cover change colour here. Older
  # Xcode versions know no increase_contrast; the run goes on without it.
  within 60 xcrun simctl ui "$udid" appearance dark || true
  within 60 xcrun simctl ui "$udid" increase_contrast enabled 2>/dev/null || echo "     $kind: no increase_contrast in this Xcode"
  launch_check dark-contrast
  within 60 xcrun simctl ui "$udid" increase_contrast disabled 2>/dev/null || true
  within 60 xcrun simctl ui "$udid" appearance light || true
  # The app's links (Views.swift): each only shows or reads something. deploy?key= opens the question and stops
  # there: a tap and Face ID would still be needed, and the demo has no account.
  for link in "deploycenter://select?project=${name:-demo}&platform=Vercel" deploycenter://settings deploycenter://reload "deploycenter://deploy?key=${name:-demo}"; do
    within 60 xcrun simctl openurl "$udid" "$link" || echo "     $kind: could not open $link"
    sleep 3
    alive "${link%%\?*}"
  done
  within 60 xcrun simctl io "$udid" screenshot "$out/$kind-links.png" >/dev/null || true
  within 60 xcrun simctl shutdown "$udid" 2>/dev/null || true
done
exit "$fail"
