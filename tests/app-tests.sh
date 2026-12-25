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
# The compiled tests are kept for the same sources and the same compiler (a hash of both, like the intents in build.sh): a run
# after a change in the tests' notes only, or a second run to look at a failure, does not compile 250 files again.
# DC_TEST_NO_CACHE=1 compiles anyway; the cache is in DC_TEST_CACHE (default ~/Library/Caches/deploy-center-build/app-tests).
cache_dir="${DC_TEST_CACHE:-${DEPLOYS_TEST_REAL_HOME:-$HOME}/Library/Caches/deploy-center-build/app-tests}"
key="$( { swiftc -version 2>&1; for f in "${srcs[@]}" tests/app/*.swift; do echo "$f"; cat "$f"; done; } | shasum -a 256 | cut -d' ' -f1)"
if [ -z "${DC_TEST_NO_CACHE:-}" ] && [ -x "$cache_dir/tests-$key" ]; then
  cp "$cache_dir/tests-$key" "$out/tests"; echo "--- test binary from the cache (same sources, same compiler)"
else
  # As one module (-wmo): without it swiftc works through 640 files one by one and reads all the others each time.
  swiftc -swift-version 5 -wmo -num-threads 4 -o "$out/tests" "${srcs[@]}" tests/app/*.swift
  if [ -z "${DC_TEST_NO_CACHE:-}" ] && mkdir -p "$cache_dir" 2>/dev/null; then
    rm -f "$cache_dir"/tests-* 2>/dev/null; cp "$out/tests" "$cache_dir/tests-$key" 2>/dev/null || true
  fi
fi
# The app's sources in Swift 5 mode with Swift 6's concurrency checks: data races show up as
# warnings (counted here, listed with DC_CONCURRENCY=1), nothing fails on them. Not the test file:
# its top-level code would need main-actor annotations only for this check.
swiftc -swift-version 5 -wmo -strict-concurrency=complete -typecheck "${srcs[@]}" 2> "$out/warnings" || { cat "$out/warnings" >&2; exit 1; }
warn_count="$(grep -c ': warning:' "$out/warnings" || true)"
echo "--- concurrency warnings in the app: $warn_count"
# The road to Swift 6: the count may fall, never rise. tests/concurrency-baseline.txt holds the number to hold (a first line
# of digits; DC_CONCURRENCY_UPDATE=1 writes the current one). Without the file the count is only said.
if [ -n "${DC_CONCURRENCY_UPDATE:-}" ]; then echo "$warn_count" > tests/concurrency-baseline.txt; echo "--- tests/concurrency-baseline.txt: $warn_count"
elif [ -f tests/concurrency-baseline.txt ]; then
  base_count="$(head -n 1 tests/concurrency-baseline.txt | tr -dc '0-9')"
  if [ -n "$base_count" ] && [ "$warn_count" -gt "$base_count" ]; then
    echo "FAIL concurrency warnings rose from $base_count to $warn_count (DC_CONCURRENCY=1 lists them)" >&2
    grep ': warning:' "$out/warnings" | sort -u | head -n 20 >&2
    exit 1
  fi
  [ -z "$base_count" ] || [ "$warn_count" -ge "$base_count" ] || echo "--- fewer than the $base_count of the baseline: DC_CONCURRENCY_UPDATE=1 bash tests/app-tests.sh keeps the gain"
else
  echo "--- no tests/concurrency-baseline.txt: DC_CONCURRENCY_UPDATE=1 bash tests/app-tests.sh writes it"
fi
[ -z "${DC_CONCURRENCY:-}" ] || grep ': warning:' "$out/warnings" | sort -u
# What deploys really answers, for the contract tests (decoded with the app's models).
bash tests/contract-json.sh "$out/contract"
export DC_CONTRACT="$out/contract"
# English and German at the same time (each into its own log, shown in order).
langs="en de"
pids=() n=0
for lang in $langs; do
  # A name of its own for each run: UserDefaults go by the program's name, so the two would share the demo mode.
  cp "$out/tests" "$out/tests-$lang"
  # German also gets the German region (decimal comma), so a text that depends on it is caught on any Mac.
  locale=en_US; [ "$lang" != de ] || locale=de_DE
  "$out/tests-$lang" -AppleLanguages "($lang)" -AppleLocale "$locale" > "$out/run-$lang.log" 2>&1 & pids+=("$!")
done
rc=0
for lang in $langs; do
  wait "${pids[$n]}" || rc=1; n=$((n + 1))
  echo "--- app tests ($lang)"; cat "$out/run-$lang.log"
done
exit "$rc"
