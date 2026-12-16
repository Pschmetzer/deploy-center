#!/bin/bash
# Checks the iOS app's code without UIKit (the rule, the API clients, the snapshot) on this Mac:
# compiles ios/App/Project.swift, Clients.swift, LogMask.swift, Spoken.swift, HistoryCache.swift, FollowedRuns.swift, FailureHint.swift, NotePlan.swift, NoteRules.swift, DeployTimeline.swift, AdaptiveLayout.swift and shared/ with ios/Tests/main.swift for macOS
# and runs it. Answers come from made-up JSON (ios/Tests), never the network. Needs swiftc.
set -euo pipefail
cd "$(dirname "$0")/.."
# The iPhone app's error topics are the Mac app's (app/ErrorHelp.swift): same phrases, same anchors, same order.
topics() { grep -E '^ +\("[^"]+", "[^"]+"\),?$' "$1" | tr -d ' ,'; }
if ! diff <(topics app/ErrorHelp.swift) <(topics ios/App/FailureHint.swift) >/dev/null; then
  echo "FAIL ios/App/FailureHint.swift topics differ from app/ErrorHelp.swift"; exit 1
fi
echo "ok   FailureHint topics are ErrorHelp's"
# Apple's required-reason APIs are all in the privacy manifest.
python3 -I ios/Tests/check-privacy.py
# Keys go to the three API hosts only, and no other host slips in.
python3 -I ios/Tests/check-hosts.py
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -o "$out/ios-tests" \
  ios/App/Project.swift ios/App/Clients.swift ios/App/LogMask.swift ios/App/Spoken.swift ios/App/HistoryCache.swift ios/App/FollowedRuns.swift ios/App/FailureHint.swift ios/App/NotePlan.swift ios/App/NoteRules.swift ios/App/DeployTimeline.swift ios/App/AdaptiveLayout.swift ios/App/LockGrace.swift ios/App/Keychain.swift ios/App/PhoneHealth.swift ios/App/Contrast.swift ios/App/ListTools.swift ios/App/DemoExtras.swift ios/App/SetupPlan.swift shared/*.swift ios/App/Demo.swift ios/Tests/main.swift
"$out/ios-tests"
