#!/bin/bash
# The checks of CI that need no Mac, no network and no test suite, in a minute or two (the steps run side by side): run it before opening a
# pull request. Pull requests here are often merged before their CI has run, so a slip these catch (a command
# missing from the help, a setting in no docs page, the man page out of date, one shellcheck disable too many)
# otherwise lands on main and turns every later run red.
#   scripts/precheck.sh
# Then the tests of what you changed: bash tests/all.sh --only <suite> (bash tests/all.sh --list names them).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
bad=0
# The steps are independent: they run side by side, each into its own file, and are reported in this order.
# PRECHECK_JOBS=1 runs them one after the other (a slow machine, a readable live log).
out_dir="$(mktemp -d)"; trap 'rm -rf "$out_dir"' EXIT
names=() pids=() failed=() n=0
step() {  # step <what> <command>...
  local what="$1"; shift
  n=$((n + 1)); names+=("$what")
  if [ "${PRECHECK_JOBS:-}" = 1 ]; then
    "$@" > "$out_dir/$n.out" 2>&1; echo $? > "$out_dir/$n.rc"; pids+=("")
  else
    ( "$@" > "$out_dir/$n.out" 2>&1; echo $? > "$out_dir/$n.rc" ) &
    pids+=("$!")
  fi
}
report() {
  local i=0 what rc
  for what in "${names[@]}"; do
    i=$((i + 1))
    [ -z "${pids[$((i - 1))]}" ] || wait "${pids[$((i - 1))]}" 2>/dev/null || true
    rc="$(cat "$out_dir/$i.rc" 2>/dev/null || echo 1)"
    if [ "$rc" = 0 ]; then echo "ok    $what"
    else echo "FAIL  $what"; tail -n 20 "$out_dir/$i.out" | sed 's/^/      /'; bad=1; failed+=("$what"); fi
  done
}
step "lint (shellcheck, actionlint, personal data, sizes, bash 3.2, disables)" bash scripts/lint.sh
step "docs/CLI.md and deploys help agree, every setting documented" python3 -I scripts/check-cli-docs.py
step "docs and man page up to date" python3 -I scripts/check-docs.py
step "example outputs in the docs are what the CLI prints" python3 -I scripts/build-examples.py --check
step "English and German texts" python3 -I scripts/check-strings.py
step "iPhone defaults in the docs" python3 -I scripts/check-defaults.py
step "the phone feed's Swift model reads only fields the CLI sends" python3 -I scripts/check-phone-feed.py
step "the iPhone report has the sections of deploys report" python3 -I scripts/check-report-sections.py
step "VERSION, website and appcast agree" python3 -I scripts/check-release.py
step "changelog fragments in changes/ start with \"- \"" python3 -I scripts/changelog.py --check
step "workflows pinned, scripts set -e or -u" bash -c 'python3 -I scripts/check-workflows.py && python3 -I scripts/check-script-flags.py'
step "App Store texts fit, What's New matches the iPhone version" python3 -I scripts/check-appstore.py
step "token permissions in docs/KEYS.md and the iPhone app agree" python3 -I scripts/check-token-scopes.py
step "the role matrix in docs/TEAM.md and the iPhone app agree" python3 -I scripts/check-roles.py
step "audit events in the iPhone app, docs/AUDIT.md and deploys audit agree" python3 -I scripts/check-audit-events.py
step "approval texts of the CLI and the iPhone app agree" python3 -I scripts/check-approval-texts.py
step "Package.swift and build.sh agree" python3 -I scripts/check-build.py
step "no visible text without an L() pair" python3 -I scripts/export-strings.py --check --strict
step "policy codes, team schema, fixtures used and tests offline" bash -c 'python3 -I scripts/check-policy-codes.py && python3 -I scripts/check-team-schema.py && python3 -I scripts/check-tests.py'
step "iPhone data flow and device data documented, no third-party code" bash -c 'python3 -I ios/Tests/check-gates.py && python3 -I ios/Tests/check-deps.py && python3 -I scripts/check-device-data.py --warn'
report
if [ "$bad" = 0 ]; then echo "precheck: ok"; else
  hint=""
  # The man page hint only when that step failed: it used to be printed for every failure and sent people to the wrong place.
  case " ${failed[*]} " in *"docs and man page"*) hint="; man page: python3 scripts/build-man.py" ;; esac
  echo "precheck: failed (see above$hint)"
fi
exit "$bad"
