#!/bin/bash
# The network and privacy rules of the iPhone app on their own (ios/App/NetGuard.swift, NetLog.swift, Retention.swift,
# Pseudonym.swift, DataInventory.swift, PrivacyMode.swift, ChangeRecord.swift): compiles them with
# ios/Tests/privacy-net-tests.swift and a small entry point and runs them. Needs only Foundation, so it runs on Linux as
# well (ios/test.sh runs the same checks on a Mac together with the rest). Without swiftc it says so and passes.
#   ios/Tests/privacy-rules.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v swiftc >/dev/null 2>&1 || { echo "ok   privacy rules skipped (no swiftc)"; exit 0; }
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
cat > "$out/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func L(_ en: String, _ de: String) -> String { en }
let appLocale = Locale(identifier: "en_US_POSIX")
runPrivacyNetTests()
print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
SWIFT
swiftc -swift-version 5 -o "$out/privacy-tests" ios/App/NetGuard.swift ios/App/NetLog.swift ios/App/Retention.swift ios/App/Pseudonym.swift \
  ios/App/DataInventory.swift ios/App/PrivacyMode.swift ios/App/ChangeRecord.swift ios/App/Diagnostics.swift ios/App/LogMask.swift \
  ios/App/SHA256.swift ios/App/AuditLog.swift ios/App/ChangeClass.swift ios/App/CrashLog.swift \
  ios/Tests/privacy-net-tests.swift "$out/main.swift"
"$out/privacy-tests"
