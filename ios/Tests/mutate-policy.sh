#!/bin/bash
# Mutation test of the policy decision (IDEEN-74 1217): each mutant of ios/App/Policy.swift (one comparison or condition
# turned around, in a temporary copy) must make ios/Tests/policy-tests.swift or fuzz-tests.swift fail. A mutant that
# passes means a test is missing. No third-party tool; needs swiftc (Linux or a Mac). About 40 s a mutant.
#   ios/Tests/mutate-policy.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v swiftc >/dev/null 2>&1 || { echo "skip the policy mutants: no swiftc here"; exit 0; }
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
cat > "$out/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) { if !ok { failures += 1; if ProcessInfo.processInfo.environment["MUTATE_SHOW"] != nil { print("FAIL \(what)") } } }
func L(_ en: String, _ de: String) -> String { en }
runPolicyTests(fixtures: CommandLine.arguments[1])
runFuzzTests()
exit(failures == 0 ? 0 : 1)
SWIFT
# The pure files of the Linux run (ios/Tests/team-rules.sh), with Policy.swift swapped for the mutant.
line="$(grep -m1 '^swiftc -swift-version 5 -o' ios/Tests/team-rules.sh)"
list="${line#*team-tests\" }"; list="${list% \\}"
read -r -a files <<< "$list"
[ "${#files[@]}" -gt 5 ] || { echo "FAIL the file list in ios/Tests/team-rules.sh was not found"; exit 1; }
build() {
  local src=() f
  for f in "${files[@]}"; do if [ "$f" = ios/App/Policy.swift ]; then src+=("$1"); else src+=("$f"); fi; done
  swiftc -swift-version 5 -o "$out/policy" "${src[@]}" ios/Tests/policy-tests.swift ios/Tests/fuzz-tests.swift "$out/main.swift" 2>"$out/build.log"
}
build ios/App/Policy.swift || { cat "$out/build.log"; exit 1; }
MUTATE_SHOW=1 "$out/policy" ios/Tests/fixtures || { echo "FAIL the unchanged policy does not pass its own checks"; exit 1; }

survived=0
# mutant <text in Policy.swift> <replacement> : literal text, first occurrence.
mutant() {
  FROM="$1" TO="$2" perl -0pe 's/\Q$ENV{FROM}\E/$ENV{TO}/' ios/App/Policy.swift > "$out/Policy.swift"
  if cmp -s ios/App/Policy.swift "$out/Policy.swift"; then echo "FAIL not found in Policy.swift: $1"; survived=$((survived + 1)); return; fi
  build "$out/Policy.swift" || { echo "FAIL mutant does not compile: $2"; survived=$((survived + 1)); return; }
  if "$out/policy" ios/Tests/fixtures >/dev/null; then echo "FAIL survived: $1 -> $2"; survived=$((survived + 1)); else echo "ok   killed: $1 -> $2"; fi
}
mutant 'if f.failed.contains(stage) { add("check.failed"); continue }' 'if f.failed.contains(stage) { continue }'
mutant 'if f.passcode == false { add("device.passcode") }' 'if f.passcode == true { add("device.passcode") }'
mutant 'if f.auditUnwritable, changes { add("device.audit") }' 'if f.auditUnwritable, k == .deploy { add("device.audit") }'
mutant 'if k == .bulk, let m = f.mdmBulkMax, f.count > m' 'if k == .bulk, let m = f.mdmBulkMax, f.count >= m'
mutant 'if f.observer { add("role.observer") }' 'if f.observer, ships { add("role.observer") }'
mutant 'if ships, f.freeze { add("freeze.active") }' 'if k == .deploy, f.freeze { add("freeze.active") }'
mutant '!f.windowOpen, !f.excepted.contains("window")' '!f.windowOpen, !f.excepted.contains("hours")'
mutant 'case .bulk: need = max(f.need, f.bulkNeed, f.groupsNeed)' 'case .bulk: need = max(f.need, f.groupsNeed)'
mutant 'else if f.have < need { add("approval.missing") }' 'else if f.have + 1 < need { add("approval.missing") }'
mutant 'if ships, f.ticketRequired, !f.ticketPresent' 'if k == .deploy, f.ticketRequired, !f.ticketPresent'
if [ "$survived" -gt 0 ]; then echo "$survived mutant(s) survived or did not apply."; exit 1; fi
echo "All mutants killed."
