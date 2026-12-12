#!/bin/bash
# Compiles the app's sources without App.swift (it holds @main) and SoftwareUpdate.swift (it needs
# Sparkle.framework) together with the tests, and runs them twice: in English and in German, the
# two languages the app shows (L(en, de) follows AppleLanguages, not the Mac it runs on).
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
srcs=()
for f in app/*.swift shared/*.swift; do
  case "$f" in app/App.swift|app/SoftwareUpdate.swift) ;; *) srcs+=("$f") ;; esac
done
# Two files whose names differ only in case (app/Relief.swift, tests/app/relief.swift) compile to the
# same object file on a case-insensitive disk: one overwrites the other and the link fails.
same="$(for f in "${srcs[@]}" tests/app/*.swift; do basename "$f"; done | tr '[:upper:]' '[:lower:]' | sort | uniq -d)"
[ -z "$same" ] || { echo "file names that clash on a case-insensitive disk: $same" >&2; exit 1; }
swiftc -swift-version 5 -o "$out/tests" "${srcs[@]}" tests/app/*.swift
# The app's sources in Swift 5 mode with Swift 6's concurrency checks: data races show up as
# warnings (counted here, listed with DC_CONCURRENCY=1), nothing fails on them. Not the test file:
# its top-level code would need main-actor annotations only for this check.
swiftc -swift-version 5 -strict-concurrency=complete -typecheck "${srcs[@]}" 2> "$out/warnings" || { cat "$out/warnings" >&2; exit 1; }
echo "--- concurrency warnings in the app: $(grep -c ': warning:' "$out/warnings" || true)"
[ -z "${DC_CONCURRENCY:-}" ] || grep ': warning:' "$out/warnings" | sort -u
# What deploys really answers, for the contract tests (decoded with the app's models).
bash tests/contract-json.sh "$out/contract"
export DC_CONTRACT="$out/contract"
for lang in en de; do
  echo "--- app tests ($lang)"
  "$out/tests" -AppleLanguages "($lang)"
done
