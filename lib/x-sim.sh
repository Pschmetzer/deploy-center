# shellcheck shell=bash
# lib/x-sim.sh — `deploys sim`: a fixed iPhone simulator for the iOS checks, and a watch that Xcode and the iOS runtime fit.
#
#   deploys sim status [--json]            Xcode and SDK version, the installed iOS runtimes, the fixed devices
#   deploys sim ensure [--ipad] [--yes]    create "Deploy Center iPhone" (and "Deploy Center iPad") on the newest fitting runtime;
#                                          downloading a runtime (several GB) and replacing a device on an old runtime need --yes
#   deploys sim test [--repo <dir>]        ios/test.sh, ios/build.sh and ios/smoke.sh on that device; only when `deploys perf status` is GREEN
#
# Why: a Mac with a new Xcode and an older iOS runtime has no simulator that fits, and the iOS app can then not be looked at.
# Screenshots of a test run go to the cache folder of this Mac (DEPLOYS_SIM_OUT), never into a repository. Nothing here
# starts a build, deploy or rollback of a project. Sourced by deploys; uses die, die_usage, SELF, json; xcrun/xcodebuild come
# from PATH (the tests put fakes first).
# x-command: sim | the fixed iPhone simulator: Xcode vs. iOS runtime, create the device, run the iOS checks on it | deploys sim status|ensure|test [--json] [--yes]

SIM_IPHONE="Deploy Center iPhone"
SIM_IPAD="Deploy Center iPad"

# sim_state <runtimes-json> <devices-json> <xcode-version> <sdk-version>: one JSON object that says what fits.
# A runtime fits when it is available and has an iPhone among its device types (a runtime without one cannot make a device).
sim_state() {
  jq -n -c --argjson rt "$1" --argjson dv "$2" --arg xc "$3" --arg sdk "$4" --arg ip "$SIM_IPHONE" --arg ipad "$SIM_IPAD" '
    def vnum: ((. // "0") | split(".") | map(tonumber? // 0));
    def fits: select(.isAvailable == true and ((.identifier // "") | test("\\.iOS-"))
                     and ([(.supportedDeviceTypes // [])[] | select(.productFamily == "iPhone")] | length > 0));
    def dev($name): [ ($dv.devices // {}) | to_entries[] | .key as $r | .value[]
                      | select(.name == $name and .isAvailable == true) | {udid, state, runtime: $r} ] | .[0];
    ([ ($rt.runtimes // [])[] | fits ] | sort_by(.version | vnum)) as $r
    | ($r | last) as $new
    | (dev($ip)) as $phone | (dev($ipad)) as $pad
    | (if ($r | length) == 0 then "no-runtime"
       elif ($sdk != "" and (($new.version | vnum) < ($sdk | vnum))) then "runtime-old"
       elif $phone == null then "device-missing"
       elif $phone.runtime != $new.identifier then "device-old"
       else "none" end) as $problem
    | {xcode: $xc, sdk: $sdk,
       runtimes: [$r[] | {version, identifier}],
       newestRuntime: ($new.version // null),
       iphone: ($phone // null), ipad: ($pad // null),
       problem: $problem, ok: ($problem == "none")}'
}

sim_read() {   # prints the state of this Mac as JSON
  local rt dv xc sdk
  rt="$(xcrun simctl list runtimes --json 2>/dev/null)" || rt='{}'
  dv="$(xcrun simctl list devices --json 2>/dev/null)" || dv='{}'
  printf '%s' "$rt" | jq -e . >/dev/null 2>&1 || rt='{}'
  printf '%s' "$dv" | jq -e . >/dev/null 2>&1 || dv='{}'
  xc="$(xcodebuild -version 2>/dev/null | sed -n '1s/^Xcode //p')"
  sdk="$(xcrun --sdk iphonesimulator --show-sdk-version 2>/dev/null)" || sdk=""
  sim_state "$rt" "$dv" "$xc" "$sdk"
}

sim_print() {   # the state JSON on stdin, as text
  local s; s="$(cat)"
  jq -r '
    "Xcode:      " + (if .xcode == "" then "not found" else .xcode end) + (if .sdk != "" then " (iOS SDK " + .sdk + ")" else "" end),
    "Runtimes:   " + (if (.runtimes | length) == 0 then "none that fits" else ([.runtimes[].version] | join(", ")) end),
    "iPhone:     " + (if .iphone == null then "missing" else .iphone.udid + " (" + .iphone.state + ")" end),
    "iPad:       " + (if .ipad == null then "not created (deploys sim ensure --ipad)" else .ipad.udid + " (" + .ipad.state + ")" end),
    "",
    (if .problem == "none" then "The simulator fits Xcode."
     elif .problem == "no-runtime" then "No iOS runtime fits this Xcode. Fix: deploys sim ensure --yes (downloads several GB)."
     elif .problem == "runtime-old" then "The newest iOS runtime (" + .newestRuntime + ") is older than the SDK of this Xcode. Fix: deploys sim ensure --yes."
     elif .problem == "device-old" then "The fixed iPhone sits on an older runtime. Fix: deploys sim ensure --yes (replaces that device)."
     else "The fixed iPhone does not exist yet. Fix: deploys sim ensure." end)' <<<"$s"
}

# sim_pick_type <runtime-identifier> <family> <runtimes-json>: the device type of the newest-looking iPhone or the iPad Pro.
sim_pick_type() {
  jq -r --arg id "$1" --arg fam "$2" '
    [ (.runtimes // [])[] | select(.identifier == $id) | (.supportedDeviceTypes // [])[] | select(.productFamily == $fam) ] as $t
    | (if $fam == "iPhone"
       then ([$t[] | select(.name | test("^iPhone [0-9]+$"))] | sort_by(.name | ltrimstr("iPhone ") | tonumber) | last)
       else ([$t[] | select(.name | test("^iPad Pro .*11"))] | last) end) // ($t | last) | .identifier // empty' <<<"$3"
}

sim_ensure() {
  local yes="$1" ipad="$2" st rt problem runtime type
  st="$(sim_read)"; problem="$(jq -r .problem <<<"$st")"
  case "$problem" in
    no-runtime|runtime-old)
      [ "$yes" = 1 ] || die "No fitting iOS runtime. deploys sim ensure --yes downloads one (xcodebuild -downloadPlatform iOS, several GB)."
      echo "Downloading the iOS runtime for this Xcode (several GB) …"
      xcodebuild -downloadPlatform iOS || die "The runtime download failed. Run: xcodebuild -downloadPlatform iOS"
      st="$(sim_read)"; problem="$(jq -r .problem <<<"$st")"
      case "$problem" in no-runtime|runtime-old) die "The runtime is still missing or old after the download (deploys sim status)." ;; esac ;;
  esac
  rt="$(xcrun simctl list runtimes --json)" || die "xcrun simctl list runtimes failed"
  runtime="$(jq -r '.runtimes | last | .identifier // empty' <<<"$st")"
  [ -n "$runtime" ] || die "No iOS runtime to use"
  if [ "$problem" = device-old ]; then
    [ "$yes" = 1 ] || die "The fixed iPhone sits on an older runtime. deploys sim ensure --yes replaces it."
    xcrun simctl delete "$(jq -r .iphone.udid <<<"$st")" || die "Could not delete the old simulator"
    echo "Replaced the iPhone on the older runtime."
    st="$(sim_read)"
  fi
  if [ "$(jq -r '.iphone == null' <<<"$st")" = true ]; then
    type="$(sim_pick_type "$runtime" iPhone "$rt")"; [ -n "$type" ] || die "No iPhone device type on that runtime"
    xcrun simctl create "$SIM_IPHONE" "$type" "$runtime" >/dev/null || die "Could not create the simulator"
    echo "Created $SIM_IPHONE."
  fi
  if [ "$ipad" = 1 ] && [ "$(jq -r '.ipad == null' <<<"$st")" = true ]; then
    type="$(sim_pick_type "$runtime" iPad "$rt")"
    if [ -n "$type" ]; then xcrun simctl create "$SIM_IPAD" "$type" "$runtime" >/dev/null && echo "Created $SIM_IPAD."
    else echo "No iPad device type on that runtime; no iPad created."; fi
  fi
  sim_read | sim_print
}

sim_test() {
  local repo="$1" yes="${2:-0}" st udid out app rc=0
  [ -n "$repo" ] || repo="$(git rev-parse --show-toplevel 2>/dev/null)" || repo=""
  [ -n "$repo" ] && [ -x "$repo/ios/test.sh" ] || die "Not in the repository of the iOS app (ios/test.sh): run it there, or pass --repo <dir>."
  [ "$yes" = 1 ] || die "deploys sim test builds the iOS app and runs it in the simulator: add --yes to confirm."
  "$SELF" perf status 2>/dev/null | head -n 1 | grep -q "GREEN" || die "The Mac is not green (deploys perf status): no iOS test run now."
  st="$(sim_read)"
  [ "$(jq -r .problem <<<"$st")" = none ] || die "$(sim_print <<<"$st" | tail -n 1)"
  udid="$(jq -r .iphone.udid <<<"$st")"
  out="${DEPLOYS_SIM_OUT:-${XDG_CACHE_HOME:-$HOME/Library/Caches}/deploys/sim-smoke}"
  mkdir -p "$out" || die "Could not make $out"
  xcrun simctl boot "$udid" 2>/dev/null || true
  ( cd "$repo" || exit 1
    echo "== ios/test.sh"; bash ios/test.sh || exit 1
    echo "== ios/build.sh"; ios/build.sh || exit 1
    app="build/ios-dd/Build/Products/Debug-iphonesimulator/DeployCenter.app"
    echo "== ios/smoke.sh (screenshots in $out)"
    SMOKE_OUT="$out" SMOKE_DEVICES="${SMOKE_DEVICES:-iPhone}" ios/smoke.sh "$app" ) || rc=$?
  if [ "$rc" = 0 ]; then echo "iOS checks passed on $SIM_IPHONE."; else echo "iOS checks failed (exit $rc)." >&2; fi
  return "$rc"
}

x_sim_main() {
  local sub="${1:-}" yes=0 ipad=0 repo=""
  [ "$#" -gt 0 ] && shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --yes) yes=1 ;;
      --ipad) ipad=1 ;;
      --repo) [ -n "${2:-}" ] || die_usage "--repo takes a folder"; repo="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys sim status|ensure|test [--json] [--yes] [--ipad] [--repo <dir>]" ;;
    esac
    shift
  done
  case "$sub" in status|ensure|test) ;; *) die_usage "Usage: deploys sim status|ensure|test [--json] [--yes] [--ipad] [--repo <dir>]" ;; esac
  command -v xcrun >/dev/null 2>&1 || die "xcrun not found: this needs Xcode on a Mac."
  case "$sub" in
    status) if [ "${json:-0}" = 1 ]; then sim_read | jq .; else sim_read | sim_print; fi ;;
    ensure) sim_ensure "$yes" "$ipad" ;;
    test) sim_test "$repo" "$yes" ;;
    *) die_usage "Usage: deploys sim status|ensure|test [--json] [--yes] [--ipad] [--repo <dir>]" ;;
  esac
}
