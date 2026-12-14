#!/bin/bash
# The checks of CI that need no Mac, no network and no test suite, in about two minutes: run it before opening a
# pull request. Pull requests here are often merged before their CI has run, so a slip these catch (a command
# missing from the help, a setting in no docs page, the man page out of date, one shellcheck disable too many)
# otherwise lands on main and turns every later run red.
#   scripts/precheck.sh
# Then the tests of what you changed: bash tests/all.sh --only <suite> (bash tests/all.sh --list names them).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
bad=0
step() {  # step <what> <command>...
  local what="$1" out; shift
  if out="$("$@" 2>&1)"; then echo "ok    $what"
  else echo "FAIL  $what"; printf '%s\n' "$out" | tail -n 20 | sed 's/^/      /'; bad=1; fi
}
step "lint (shellcheck, actionlint, personal data, sizes, bash 3.2, disables)" bash scripts/lint.sh
step "docs/CLI.md and deploys help agree, every setting documented" python3 -I scripts/check-cli-docs.py
step "docs and man page up to date" python3 -I scripts/check-docs.py
step "English and German texts" python3 -I scripts/check-strings.py
step "VERSION, website and appcast agree" python3 -I scripts/check-release.py
step "workflows pinned, scripts set -e or -u" bash -c 'python3 -I scripts/check-workflows.py && python3 -I scripts/check-script-flags.py'
step "App Store texts fit, What's New matches the iPhone version" python3 -I scripts/check-appstore.py
step "Package.swift and build.sh agree" python3 -I scripts/check-build.py
step "no visible text without an L() pair" python3 -I scripts/export-strings.py --check --strict
if [ "$bad" = 0 ]; then echo "precheck: ok"; else echo "precheck: failed (see above; man page: python3 scripts/build-man.py)"; fi
exit "$bad"
