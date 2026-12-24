# shellcheck shell=bash
# lib/lint.sh - the linters of the security check (oxlint for JavaScript and TypeScript, ruff for Python), sourced by
# deploys. Only rules that name a bug, no style. No config of the repo is read and none of its code runs. See docs/SCAN.md.

# Every tool of the check that is not installed here, for the app's install button.
ck_missing() { local t; for t in osv-scanner gitleaks semgrep ruff oxlint tsgolint; do ck_has "$t" || echo "$t"; done; }
# Tests, build output and vendored files: findings there are not bugs of the app.
CK_LINT_SKIP='(^|/)(tests?|__tests__|e2e|vendor|dist|build|node_modules)/|[.](test|spec|min)[.]|(^|/)test_[^/]*[.]py$|_test[.]py$'
# "error" is what the nightly check may hand to Claude; "warn" is shown only.
ck_oxlint_rules() {
  jq -nc '{plugins:["typescript","react","nextjs","unicorn","oxc"], categories:{correctness:"off"}, rules:(
    (["no-dupe-keys","no-dupe-else-if","no-dupe-class-members","no-duplicate-case","no-const-assign","no-import-assign","no-func-assign","no-obj-calls",
      "no-self-assign","no-setter-return","getter-return","no-unsafe-finally","no-unsafe-negation","no-unsafe-optional-chaining","no-compare-neg-zero",
      "no-invalid-regexp","no-async-promise-executor","use-isnan","valid-typeof","for-direction",
      "react/jsx-key","react/no-direct-mutation-state","nextjs/no-async-client-component","unicorn/no-invalid-fetch-options","unicorn/no-invalid-remove-event-listener",
      "oxc/bad-array-method-on-arguments","oxc/bad-char-at-comparison","oxc/bad-min-max-func","oxc/bad-object-literal-comparison","oxc/bad-replace-all-arg",
      "oxc/missing-throw","oxc/number-arg-out-of-range","oxc/uninvoked-array-callback",
      "typescript/no-for-in-array","typescript/no-array-delete"] | map({key:., value:"error"}) | from_entries)
    + {"typescript/no-misused-promises":["error",{checksVoidReturn:false}], "typescript/no-floating-promises":"warn"})}'
}
# ck_oxlint <dir>: the findings as a JSON list; fails when oxlint did not run. The folder is a throwaway checkout: its
# tsconfig files lose what only an install could resolve ("types", a package in "extends"), or no missing await is found.
ck_oxlint() (
  cd "$1" || exit 1
  local out t
  # Not local: the trap runs after the function's variables are gone (this is a subshell anyway).
  rules="$(mktemp "${TMPDIR:-/tmp}/oxlint.XXXXXX")" || exit 1
  trap 'rm -f "$rules"' EXIT
  ck_oxlint_rules > "$rules"
  find . -name node_modules -prune -o -name 'tsconfig*.json' -type f -print0 \
    | xargs -0 perl -0pi -e 's/"types"\s*:\s*\[[^\]]*\]/"types": []/g; s/"extends"\s*:\s*"[^."][^"]*"\s*,?//g' 2>/dev/null
  # Without oxlint-tsgolint next to it, --type-aware fails: then the rules that need no types.
  for t in --type-aware ""; do
    out="$(ck_limit oxlint -c "$rules" --disable-nested-config ${t:+"$t"} -f json . 2>/dev/null)" || true
    ! jq -ec 'select(.diagnostics | type == "array") | [.diagnostics[] | (.code // "syntax") as $c | select($c | test("tsconfig|^TS\\(") | not)
        | {rule:("oxlint/" + ($c | sub("^[^(]*\\("; "") | rtrimstr(")"))), file:.filename, line:(.labels[0].span.line // 1),
           severity:(if .severity == "error" and .code != null then "ERROR" else "WARNING" end), message:(.message[0:300])}]' <<<"$out" 2>/dev/null || exit 0
  done
  exit 1
)
# ck_ruff <dir>: the same for Python.
ck_ruff() (
  cd "$1" || exit 1
  local out; out="$(ck_limit ruff check --isolated --no-cache --exit-zero --select E9,F50,F6,F7,F811,F82,B006,B012,B023,PLE \
    --output-format json . 2>/dev/null)" || exit 1
  jq -ec --arg pwd "$(pwd -P)/" '[.[] | (.code // "syntax") as $c | {rule:("ruff/" + $c), file:(.filename | ltrimstr($pwd)), line:(.location.row // 1),
      severity:(if $c | test("^(F50|F7|F82|PLE)") then "ERROR" else "WARNING" end), message:(.message[0:300])}]' <<<"$out" 2>/dev/null
)
# ck_lint <dir>: Semgrep's result on stdin, out again with the linters' findings in its list. lint: the linters that ran.
# Semgrep's own status stays when it failed or is missing: a linter does not stand in for its rules.
ck_lint() {
  local t list
  { cat; echo
    for t in oxlint ruff; do
      ck_has "$t" || continue
      ! list="$("ck_$t" "$1")" || printf '{"tool":"%s","items":%s}\n' "$t" "$list"
    done; } | jq -sc --arg skip "$CK_LINT_SKIP" '.[0] as $s | .[1:] as $l | $s | .items = ((.items // []) + [$l[].items[] | select(.file | test($skip) | not)]) | .count = (.items | length) | .lint = [$l[].tool]
      | if .status == "clean" and .count > 0 then .status = "found" else . end'
}
