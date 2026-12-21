#!/bin/bash
# deploys sim (lib/x-sim.sh): a fake xcrun and xcodebuild read made-up JSON (tests/fixtures/sim); nothing touches a real simulator.
. "$(dirname "$0")/lib.sh"
fx="$PWD/tests/fixtures/sim"; bin="$tmp/bin"; log="$tmp/calls.log"; : > "$log"; mkdir -p "$bin"
cat > "$bin/xcrun" <<'FAKE'
#!/bin/bash
echo "xcrun $*" >> "$FAKE_LOG"
case "$*" in
  "simctl list runtimes --json") cat "$FAKE_RT" ;;
  "simctl list devices --json") cat "$FAKE_DV" ;;
  "--sdk iphonesimulator --show-sdk-version") echo "27.3" ;;
  "simctl create "*) echo "NEW-UDID"; cp "$FAKE_DEVICES_AFTER" "$FAKE_DV" ;;
  *) : ;;
esac
FAKE
cat > "$bin/xcodebuild" <<'FAKE'
#!/bin/bash
echo "xcodebuild $*" >> "$FAKE_LOG"
case "$1" in
  -version) printf 'Xcode 27.3\nBuild version 99Z\n' ;;
  -downloadPlatform) cp "$FAKE_RT_AFTER" "$FAKE_RT" ;;
esac
FAKE
chmod +x "$bin/xcrun" "$bin/xcodebuild"
export PATH="$bin:$PATH" FAKE_LOG="$log" FAKE_RT="$tmp/rt.json" FAKE_DV="$tmp/dv.json" FAKE_RT_AFTER="$fx/runtimes-new.json" FAKE_DEVICES_AFTER="$fx/devices-ok.json"
setup() { cp "$fx/$1" "$FAKE_RT"; cp "$fx/$2" "$FAKE_DV"; : > "$log"; }

setup runtimes-old.json devices-none.json
expect "status: only a runtime without iPhone types is no runtime" "$(cli sim status --json | jq -r '[.problem, .ok, (.runtimes | length)] | @tsv')" "no-runtime	false	0"
has "status text: says how to fix it" "$(cli sim status)" "deploys sim ensure --yes"
setup runtimes-new.json devices-none.json
expect "status: a fitting runtime, no device" "$(cli sim status --json | jq -r '[.problem, .newestRuntime, .xcode, .sdk] | @tsv')" "device-missing	27.3	27.3	27.3"
setup runtimes-new.json devices-ok.json
expect "status: all fits" "$(cli sim status --json | jq -r '[.problem, .ok, .iphone.udid] | @tsv')" "none	true	AAAAAAAA-0000-0000-0000-000000000001"
setup runtimes-new.json devices-onold.json
expect "status: a device on an older runtime" "$(cli sim status --json | jq -r .problem)" "device-old"

setup runtimes-new.json devices-none.json
out="$(cli sim ensure --ipad)"
has "ensure: creates the iPhone" "$out" "Created Deploy Center iPhone."
has "ensure: on the newest runtime and a plain iPhone type" "$(cat "$log")" "simctl create Deploy Center iPhone com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-3"
has "ensure: the iPad too, with --ipad" "$(cat "$log")" "simctl create Deploy Center iPad com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11"

setup runtimes-old.json devices-none.json
o="$(cli sim ensure 2>&1)"; rc=$?
expect "ensure: no download without --yes" "$rc" "1"
has "ensure: says why" "$o" "--yes"
expect "ensure: nothing was downloaded" "$(grep -c downloadPlatform "$log")" "0"
cli sim ensure --yes >/dev/null 2>&1
has "ensure --yes: downloads the platform" "$(cat "$log")" "xcodebuild -downloadPlatform iOS"
has "ensure --yes: then creates the device" "$(cat "$log")" "simctl create Deploy Center iPhone"

setup runtimes-new.json devices-onold.json
cp "$fx/devices-none.json" "$tmp/after.json"; export FAKE_DEVICES_AFTER="$fx/devices-ok.json"
o="$(cli sim ensure 2>&1)"; rc=$?
expect "ensure: an old device is not replaced without --yes" "$rc" "1"
cli sim ensure --yes >/dev/null 2>&1
has "ensure --yes: deletes the old device" "$(cat "$log")" "simctl delete AAAAAAAA-0000-0000-0000-000000000002"

setup runtimes-new.json devices-ok.json
o="$(cli sim ensure 2>&1)"; has "ensure: nothing to do when it fits" "$o" "The simulator fits Xcode."
expect "ensure: and nothing was created" "$(grep -c "simctl create" "$log")" "0"

o="$(cli sim bogus 2>&1)"; rc=$?; expect "an unknown subcommand is a usage error" "$rc" "2"
o="$(cli sim test --repo "$tmp/nowhere" 2>&1)"; rc=$?; expect "test: needs the iOS repository" "$rc" "1"
has "test: says so" "$o" "ios/test.sh"
mkdir -p "$tmp/iosrepo/ios"; : > "$tmp/iosrepo/ios/test.sh"; chmod +x "$tmp/iosrepo/ios/test.sh"
o="$(cli sim test --repo "$tmp/iosrepo" 2>&1)"; rc=$?; expect "test: no build without --yes" "$rc" "1"
has "test: asks for --yes" "$o" "--yes"
[ "$fails" = 0 ]
