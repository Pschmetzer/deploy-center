#!/bin/bash
# Mutation test of the deploy rule: each mutant of shared/DeployRule.swift (one comparison or condition turned
# around, in a temporary copy) must make ios/Tests/rule-tests.swift fail. A mutant that passes means a test is
# missing. No third-party tool; needs swiftc.
#   ios/Tests/mutate.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
cp ios/Tests/rule-tests.swift "$out/main.swift"
build() { swiftc -swift-version 5 -o "$out/rule" "$1" "$out/main.swift" 2>"$out/build.log"; }

build shared/DeployRule.swift || { cat "$out/build.log"; exit 1; }
"$out/rule" || { echo "FAIL the unchanged rule does not pass its own checks"; exit 1; }

survived=0
# mutant <text in the rule> <replacement> : literal text, first occurrence.
mutant() {
  FROM="$1" TO="$2" perl -0pe 's/\Q$ENV{FROM}\E/$ENV{TO}/' shared/DeployRule.swift > "$out/DeployRule.swift"
  if cmp -s shared/DeployRule.swift "$out/DeployRule.swift"; then echo "FAIL not found in the rule: $1"; survived=$((survived + 1)); return; fi
  build "$out/DeployRule.swift" || { echo "FAIL mutant does not compile: $2"; survived=$((survived + 1)); return; }
  if "$out/rule" >/dev/null; then echo "FAIL survived: $1 -> $2"; survived=$((survived + 1)); else echo "ok   killed: $1 -> $2"; fi
}
mutant 'return l != h' 'return l == h'
mutant 'return h > l' 'return h >= l'
mutant 'compareStatus != "behind"' 'compareStatus != "ahead"'
mutant '!building, !readError' '!building'
mutant 'guard deployable, !paused,' 'guard deployable,'
mutant '&& s != "canceled"' ''
mutant 'guard !building, let s' 'guard let s'
mutant '&& liveState == nil' ''
[ "$survived" = 0 ] && echo "all mutants killed"
exit "$((survived > 0))"
