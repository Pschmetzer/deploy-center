#!/bin/bash
# Smoke test on the simulator (IDEEN-12 C60): the Debug build starts in demo mode on an iPhone, the smallest iPhone, an iPad
# and the largest iPad, at the standard and the largest accessibility text size and in dark mode with more contrast, and
# is still running after a few seconds and after each of its links (deploycenter://…). Landscape needs the Simulator
# app's menu (simctl cannot rotate) and is left to the hand check. A screenshot of each goes to
# the folder given (default build/ios-smoke). Needs Xcode; nothing is sent anywhere and no account is used.
# Screenshots can be compared with references of your own (never committed; SMOKE_REF, default build/ios-smoke-ref):
#   SMOKE_RECORD=1   keep this run's screenshots as the references
#   SMOKE_COMPARE=1  fail when a screenshot differs in more than SMOKE_MAX_DIFF percent of its pixels (default 0.5);
#                    the differing pixels are red in <name>.diff.png. A screenshot without a reference is only named.
#   ios/smoke.sh /path/to/Debug-iphonesimulator/DeployCenter.app [project-name]
set -euo pipefail
app="${1:?usage: ios/smoke.sh <DeployCenter.app> [project-name]}"
name="${2:-}"
out="${SMOKE_OUT:-build/ios-smoke}"
mkdir -p "$out"
bundle="app.deploycenter.ios"
fail=0
ref="${SMOKE_REF:-build/ios-smoke-ref}"
record="${SMOKE_RECORD:-}"
compare="${SMOKE_COMPARE:-}"
[ -n "$record" ] && mkdir -p "$ref"
[ -n "$compare" ] && xcrun swiftc -O -o "$out/compare-shots" "$(dirname "$0")/compare-shots.swift"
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
# shot <label>: keep a screenshot; record it as the reference or compare it with one, when asked for.
shot() {
  local file="$kind-$1.png"
  rm -f "$out/$file" "$out/${file%.png}.diff.png"
  if ! within 60 xcrun simctl io "$udid" screenshot "$out/$file" >/dev/null; then
    echo "     no screenshot for $kind, $1"
    if [ -n "$compare" ]; then fail=1; fi
    return 0
  fi
  if [ -n "$record" ]; then cp "$out/$file" "$ref/$file"; return 0; fi
  [ -n "$compare" ] || return 0
  if [ ! -f "$ref/$file" ]; then echo "     no reference for $file"; return 0; fi
  if ! "$out/compare-shots" "$ref/$file" "$out/$file" "$out/${file%.png}.diff.png" "${SMOKE_MAX_DIFF:-0.5}"; then
    echo "FAIL $kind, $1: the screenshot differs from the reference"; fail=1
  fi
}
# launch_check <label> [extra launch args]: start the demo afresh, see it still runs after a few seconds, keep a screenshot.
launch_check() {
  local label="$1"; shift
  within 60 xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  local args=(-demo)
  [ -n "$name" ] && args+=(-open "$name")
  within 120 xcrun simctl launch "$udid" "$bundle" "${args[@]}" "$@" >/dev/null
  sleep 6
  alive "$label"
  shot "$label"
}
# A crashed app has no pid any more.
alive() {
  # Read the list first: grep -q closes the pipe at the first hit, and with pipefail that SIGPIPE looked like "not running".
  local procs; procs="$(within 60 xcrun simctl spawn "$udid" launchctl list || true)"
  if grep -q "UIKitApplication:$bundle" <<<"$procs"; then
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
  # The fixed device of `deploys sim ensure` first (a Mac with several runtimes may have an iPhone that does not fit).
  fixed=""; case "$kind" in iPhone) fixed="Deploy Center iPhone" ;; iPad) fixed="Deploy Center iPad" ;; esac
  udid=""
  if [ -n "$fixed" ]; then udid="$(first_of "$fixed")"; fi
  [ -n "$udid" ] || udid="$(first_of "$pattern")"
  if [ -z "$udid" ]; then echo "skip $kind: no simulator"; continue; fi
  echo "     $(date +%T) $kind: booting $udid"
  within 60 xcrun simctl boot "$udid" 2>/dev/null || true
  if ! within "${SMOKE_BOOT_SECS:-420}" xcrun simctl bootstatus "$udid" -b >/dev/null; then
    echo "FAIL $kind: the simulator did not finish booting"; fail=1
    within 60 xcrun simctl shutdown "$udid" 2>/dev/null || true
    continue
  fi
  echo "     $(date +%T) $kind: booted"
  # The clock and the battery would differ in every run.
  if [ -n "$record$compare" ]; then
    within 60 xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 || echo "     $kind: could not fix the status bar"
  fi
  # Compared runs start from a fresh app: what an earlier run left behind would show as a difference.
  if [ -n "$record$compare" ]; then within 60 xcrun simctl uninstall "$udid" "$bundle" 2>/dev/null || true; fi
  within 180 xcrun simctl install "$udid" "$app"
  for size in large accessibility-extra-extra-extra-large; do
    within 60 xcrun simctl ui "$udid" content_size "$size"
    launch_check "$size"
  done
  within 60 xcrun simctl ui "$udid" content_size large || true
  # 200 made-up projects: the list still comes up.
  launch_check many -demoProjects 200
  # Dark mode with more contrast: the warning text, the toast material and the cover change colour here. Older
  # Xcode versions know no increase_contrast; the run goes on without it.
  within 60 xcrun simctl ui "$udid" appearance dark || true
  within 60 xcrun simctl ui "$udid" increase_contrast enabled 2>/dev/null || echo "     $kind: no increase_contrast in this Xcode"
  launch_check dark-contrast
  within 60 xcrun simctl ui "$udid" increase_contrast disabled 2>/dev/null || true
  within 60 xcrun simctl ui "$udid" appearance light || true
  # The app's links (Views.swift): each only shows or reads something. deploy?key= opens the question and stops
  # there: a tap and Face ID would still be needed, and the demo has no account.
  # The pages themselves: the system asks "Open in Deploy Center?" for every link, so they start with their own argument.
  for page in settings insights history; do launch_check "page-$page" "-$page"; done
  for link in "deploycenter://select?project=${name:-demo}&platform=Vercel" deploycenter://settings deploycenter://insights deploycenter://history deploycenter://reload "deploycenter://deploy?key=${name:-demo}"; do
    within 60 xcrun simctl openurl "$udid" "$link" || echo "     $kind: could not open $link"
    sleep 3
    alive "${link%%\?*}"
  done
  shot links
  if [ -n "$record$compare" ]; then within 60 xcrun simctl status_bar "$udid" clear 2>/dev/null || true; fi
  within 60 xcrun simctl shutdown "$udid" 2>/dev/null || true
done
exit "$fail"
