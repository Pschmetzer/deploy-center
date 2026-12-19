#!/bin/bash
# The team rules and the managed configuration of the iPhone app (ios/App/TeamRules.swift, ManagedConfig.swift) on their
# own: compiles them with ios/Tests/team-tests.swift, managed-tests.swift and a small entry point, and runs them against ios/Tests/fixtures. Needs only Foundation, so it runs on Linux as well
# (ios/test.sh runs the same checks on a Mac together with the rest). Without swiftc it says so and passes.
#   ios/Tests/team-rules.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v swiftc >/dev/null 2>&1 || { echo "skip team rules: no swiftc here"; echo "ok   team rules skipped (no swiftc)"; exit 0; }
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
cat > "$out/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func L(_ en: String, _ de: String) -> String { en }
runTeamRuleTests(fixtures: CommandLine.arguments[1])
runManagedConfigTests()
print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
SWIFT
swiftc -swift-version 5 -o "$out/team-tests" ios/App/TeamRules.swift ios/App/ManagedConfig.swift ios/Tests/team-tests.swift ios/Tests/managed-tests.swift "$out/main.swift"
"$out/team-tests" ios/Tests/fixtures
