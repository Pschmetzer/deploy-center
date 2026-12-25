#!/bin/bash
# Finds flaky tests: runs the suites twice (or --runs N times) and reports every test line that came out differently.
#   scripts/flaky-check.sh [--runs N] [--only <name>] [--quick] [--history <file>] [--weeks N]
# --history appends this run (date, flaky lines, lines compared, the flaky tests) to <file>, keeps the last 52 runs
# and prints the last --weeks runs (8 by default) as a Markdown table: CI keeps the file in its cache between runs.
# A test line is a line of a suite starting with `ok` or `FAIL`, compared with its suite (timing in the text is not compared: digits are
# masked). Exit 0 when all runs agree, 1 when a line differs or a suite failed in one run only, 2 for a wrong call
# or when no run had a single test line.
# Runs tests/all.sh (FLAKY_ALL_SH=<script> instead, for tests), so no network and no real projects; nothing is changed in the repo.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
runs=2 args=() history="" weeks=8
while [ $# -gt 0 ]; do
  case "$1" in
    --runs) [ $# -ge 2 ] && [ "$2" -ge 2 ] 2>/dev/null || { echo "flaky-check: --runs needs a number >= 2" >&2; exit 2; }; runs="$2"; shift ;;
    --only) [ $# -ge 2 ] || { echo "flaky-check: --only needs a name" >&2; exit 2; }; args+=(--only "$2"); shift ;;
    --quick) args+=(--quick) ;;
    --history) [ $# -ge 2 ] && [ -n "$2" ] || { echo "flaky-check: --history needs a file" >&2; exit 2; }; history="$2"; shift ;;
    --weeks) [ $# -ge 2 ] && [ "$2" -ge 1 ] 2>/dev/null || { echo "flaky-check: --weeks needs a number >= 1" >&2; exit 2; }; weeks="$2"; shift ;;
    -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "flaky-check: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
i=1
while [ "$i" -le "$runs" ]; do
  # Each test line carries its suite ("[tests/a.sh] ok   x"): sorted alone, the same test name in two suites
  # could be blamed on the wrong one.
  bash "${FLAKY_ALL_SH:-tests/all.sh}" ${args[@]+"${args[@]}"} 2>&1 | grep -E '^(ok|FAIL|=== )' \
    | awk '/^=== /{ s = substr($0, 5); print; next } { print "[" s "] " $0 }' | sed -E 's/[0-9]+/N/g' | sort > "$tmp/run$i"
  i=$((i + 1))
done
# Nothing ran (a mistyped --only, a crash before the first test): that is no "no flaky tests". "=== <suite>" is no test line.
if ! cat "$tmp"/run* | grep -qv '^=== '; then
  echo "flaky-check: no test line at all, nothing was compared (a mistyped --only? run tests/all.sh by itself to see why)" >&2
  exit 2
fi
rc=0 i=2
while [ "$i" -le "$runs" ]; do
  if ! diff "$tmp/run1" "$tmp/run$i" > "$tmp/diff$i"; then
    [ "$rc" = 0 ] && echo "Flaky: these lines differ between run 1 and a later run:"
    grep -E '^[<>]' "$tmp/diff$i" | sed "s/^/  (run $i) /"
    rc=1
  fi
  i=$((i + 1))
done
total="$(wc -l < "$tmp/run1" | tr -d ' ')"
[ "$rc" = 0 ] && echo "No flaky tests in $runs runs ($total test lines compared)."
if [ -n "$history" ]; then
  # the names of the flaky tests: the differing lines without their ok/FAIL, each once
  cat "$tmp"/diff* 2>/dev/null | sed -n 's/^[<>] //p' | grep -v '^=== ' | sed -E 's/^(\[[^]]*\] )?ok +/\1/; s/^(\[[^]]*\] )?FAIL +([^:]*):.*/\1\2/; s/^(\[[^]]*\] )?FAIL +/\1/' | sort -u > "$tmp/names" || true
  n="$(wc -l < "$tmp/names" | tr -d ' ')"
  names="$(head -5 "$tmp/names" | tr '\t|' '  ' | paste -sd ';' - | sed 's/;/ · /g')"
  [ "$n" -gt 5 ] && names="$names (+$((n - 5)))"
  touch "$history" 2>/dev/null || { echo "flaky-check: cannot write $history" >&2; exit 2; }
  printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%d)" "$n" "$total" "${names:--}" >> "$history"
  tail -52 "$history" > "$tmp/hist" && cat "$tmp/hist" > "$history"
  echo
  echo "### Flaky tests, the last $weeks runs"
  echo
  echo "| Date | Flaky | Compared | Tests |"
  echo "| --- | ---: | ---: | --- |"
  tail -n "$weeks" "$history" | awk -F '\t' '{ printf "| %s | %s | %s | %s |\n", $1, $2, $3, $4 }'
fi
exit "$rc"
