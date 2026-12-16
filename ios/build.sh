#!/bin/bash
# Builds the iOS app (ios/DeployCenter.xcodeproj). Needs Xcode.
#   ios/build.sh               build for the simulator into build/ios-dd
#   ios/build.sh --run         also install and start it in the booted simulator (boots an iPhone one if none is), in demo mode
#   ios/build.sh --archive     archive for the App Store and export an .ipa into build/ios-export (no upload);
#                              the build number is the UTC time (YYYYMMDDHHMM) unless BUILD_NUMBER is set
#   ios/build.sh --upload      upload that archive to App Store Connect, with the Apple ID signed in to Xcode
# The team id comes from the signing identity (~/.config/deploys/signing-identity or DEVELOPER_ID),
# never from the repo. Uploading is a separate, manual step: see docs/APP-STORE.md.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-build}"
DD=build/ios-dd
die() { echo "ios/build.sh: $*" >&2; exit 1; }

case "$mode" in
  build|--run)
    xcodebuild -project ios/DeployCenter.xcodeproj -scheme DeployCenter -sdk iphonesimulator \
      -configuration Debug -derivedDataPath "$DD" CODE_SIGN_IDENTITY=- build -quiet
    APP="$DD/Build/Products/Debug-iphonesimulator/DeployCenter.app"
    echo "Built: $APP"
    if [ "$mode" = --run ]; then
      # "install booted" fails with a bare "No devices are booted": boot the first available iPhone instead.
      if ! xcrun simctl list devices booted | grep -q "(Booted)"; then
        udid="$(xcrun simctl list devices available | sed -n 's/^ *iPhone[^(]*(\([0-9A-F-]\{36\}\)).*/\1/p' | head -n1)"
        [ -n "$udid" ] || die "no simulator is booted and no iPhone simulator is installed (Xcode → Settings → Components)"
        echo "Booting the simulator $udid …"
        xcrun simctl boot "$udid"
        open -a Simulator
      fi
      xcrun simctl install booted "$APP"
      xcrun simctl launch booted app.deploycenter.ios -demo
    fi ;;
  --archive|--upload)
    # The App Store Connect data saved once with `deploys apple` (apple.json): team, API key and issuer. With the key,
    # xcodebuild signs and uploads without an Apple ID in Xcode and creates a missing distribution certificate itself.
    apple="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/apple.json"
    aget() { jq -r --arg k "$1" '.[$k] // empty' "$apple" 2>/dev/null || true; }
    team="${TEAM_ID:-$(aget teamId)}"
    if [ -z "$team" ]; then
      id="${DEVELOPER_ID:-}"
      if [ -z "$id" ] && [ -s "$HOME/.config/deploys/signing-identity" ]; then id="$(head -n1 "$HOME/.config/deploys/signing-identity")"; fi
      team="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$id")"
    fi
    [ -n "$team" ] || die "no team id: deploys apple set team <TEAMID> (or DEVELOPER_ID, ~/.config/deploys/signing-identity)"
    auth=()
    kp="$(aget keyPath)"; ki="$(aget keyId)"; is="$(aget issuerId)"
    if [ -n "$kp" ] && [ -f "$kp" ] && [ -n "$ki" ] && [ -n "$is" ]; then
      auth=(-authenticationKeyPath "$kp" -authenticationKeyID "$ki" -authenticationKeyIssuerID "$is")
    else
      echo "No App Store Connect key saved (deploys apple status): signing needs an Apple ID in Xcode." >&2
    fi
    # Every upload needs a higher build number: the UTC time grows on every branch and never repeats a minute.
    build_number="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
    [[ "$build_number" =~ ^[0-9]+$ ]] || die "build number is not a number: $build_number"
    mkdir -p build
    cat > build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$([ "$mode" = --upload ] && echo upload || echo export)</string>
  <key>teamID</key><string>${team}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
    if [ "$mode" = --upload ]; then
      [ -d build/DeployCenter-iOS.xcarchive ] || die "no archive: run ios/build.sh --archive first"
      xcodebuild -exportArchive -archivePath build/DeployCenter-iOS.xcarchive \
        -exportOptionsPlist build/ExportOptions.plist -exportPath build/ios-upload -allowProvisioningUpdates ${auth[@]+"${auth[@]}"}
      echo "Uploaded. The build shows in App Store Connect → TestFlight after processing."
      exit 0
    fi
    xcodebuild -project ios/DeployCenter.xcodeproj -scheme DeployCenter -configuration Release \
      -destination 'generic/platform=iOS' -archivePath build/DeployCenter-iOS.xcarchive \
      DEVELOPMENT_TEAM="$team" CURRENT_PROJECT_VERSION="$build_number" CODE_SIGNING_ALLOWED=NO archive
    echo "Build number: $build_number"
    # The archive is unsigned: automatic signing would first need a development profile, and that
    # needs a registered device. An ad hoc signature carries the entitlements (the App Group) to the
    # export, which re-signs with App Store profiles; those need no device.
    built="build/DeployCenter-iOS.xcarchive/Products/Applications/DeployCenter.app"
    codesign --force -s - --entitlements ios/Config/DeployCenterWidgets.entitlements "$built/PlugIns/DeployCenterWidgets.appex"
    # The keychain group of the Mac link is "$(AppIdentifierPrefix)…": Xcode fills it in, codesign does not.
    sed "s/\$(AppIdentifierPrefix)/$team./" ios/Config/DeployCenter.entitlements > build/DeployCenter-ios.entitlements
    codesign --force -s - --entitlements build/DeployCenter-ios.entitlements "$built"
    xcodebuild -exportArchive -archivePath build/DeployCenter-iOS.xcarchive \
      -exportOptionsPlist build/ExportOptions.plist -exportPath build/ios-export -allowProvisioningUpdates ${auth[@]+"${auth[@]}"}
    echo "Exported: build/ios-export (upload it with Transporter or xcrun altool, see docs/APP-STORE.md)" ;;
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown argument: $mode" ;;
esac
