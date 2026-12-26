#!/bin/bash
# The mutation tests of the iPhone's deploy rule and policy (ios/Tests/mutate.sh, mutate-policy.sh): they show that the
# tests of those rules can fail. Slow, so only in the full run.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
cd "$(dirname "$0")/.." || exit 1
command -v swiftc >/dev/null 2>&1 || { echo "ok   iPhone mutants skipped (no swiftc)"; exit 0; }
rc=0
bash ios/Tests/mutate.sh || rc=1
bash ios/Tests/mutate-policy.sh || rc=1
exit $rc
