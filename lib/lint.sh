# shellcheck shell=bash
# lib/lint.sh - the linters of the security check (oxlint and fallow for JavaScript and TypeScript, ruff for Python, shellcheck), sourced by
# deploys. Only rules that name a bug or dead code, no style. No config of the repo is read and none of its code runs. See docs/SCAN.md.

# Every tool of the check that is not installed here, for the app's install button.
ck_missing() { local t; for t in osv-scanner gitleaks semgrep ruff fallow shellcheck oxlint tsgolint; do ck_has "$t" || echo "$t"; done; }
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
      "typescript/no-for-in-array","typescript/no-array-delete",
      "no-constant-binary-expression","no-this-before-super","no-ex-assign","no-class-assign","no-loss-of-precision","no-unassigned-vars","no-useless-backreference",
      "oxc/const-comparisons","oxc/double-comparisons","oxc/erasing-op","oxc/bad-comparison-sequence","unicorn/no-await-in-promise-methods","unicorn/no-thenable",
      "react/rules-of-hooks","react/void-dom-elements-no-children"] | map({key:., value:"error"}) | from_entries)
    + {"typescript/no-misused-promises":["error",{checksVoidReturn:false}], "typescript/no-floating-promises":"warn", "typescript/await-thenable":"warn", "react/exhaustive-deps":"warn"})}'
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
  local out; out="$(ck_limit ruff check --isolated --no-cache --exit-zero --select E9,F401,F50,F6,F7,F811,F82,F841,B006,B012,B023,PLE,RUF006 \
    --output-format json . 2>/dev/null)" || exit 1
  jq -ec --arg pwd "$(pwd -P)/" '[.[] | (.code // "syntax") as $c | {rule:("ruff/" + $c), file:(.filename | ltrimstr($pwd)), line:(.location.row // 1),
      severity:(if $c | test("^(F50|F7|F82|PLE)") then "ERROR" else "WARNING" end), message:(.message[0:300])}]' <<<"$out" 2>/dev/null
)
# ck_fallow <dir>: code nothing uses (files, exports, types, packages) and imports that lead nowhere. At most 200:
# the list goes into the nightly state. Files, types and dev packages are shown only ("warn"): a service worker, a script run by hand or
# a config is imported nowhere and still used, and no build notices when it is gone. An empty config stands in for the repo's own, which could load others.
ck_fallow() (
  cd "$1" || exit 1
  local out rc=0
  cfg="$(mktemp "${TMPDIR:-/tmp}/fallow.XXXXXX")" || exit 1
  mv "$cfg" "$cfg.json" && cfg="$cfg.json" || exit 1
  trap 'rm -f "$cfg"' EXIT
  echo '{}' > "$cfg"
  out="$(FALLOW_TELEMETRY=off ck_limit fallow dead-code -c "$cfg" --no-cache --format json --quiet 2>/dev/null)" || rc=$?
  [ "$rc" -le 1 ] || exit 1   # 1: it found something
  jq -ec --arg skip "$CK_LINT_SKIP" 'select(.kind == "dead-code")
    | def f($rule; $sev; $msg): {rule:("fallow/" + $rule), file:.path, line:(.line // 1), severity:$sev, message:($msg | .[0:300])};
      [(.unresolved_imports[]? | f("unresolved-import"; "ERROR"; "import of \(.specifier // "a module") cannot be resolved")),
       (.unused_files[]? | f("unused-file"; "WARNING"; "nothing imports this file")),
       (.unused_exports[]? | f("unused-export"; "ERROR"; "export \(.export_name) is not used in another file")),
       (.unused_types[]? | f("unused-type"; "WARNING"; "exported type \(.export_name) is not used in another file")),
       (.unused_dependencies[]? | f("unused-dependency"; "ERROR"; "package \(.package_name) is not used")),
       (.unused_dev_dependencies[]? | f("unused-dev-dependency"; "WARNING"; "package \(.package_name) is not used"))]
      | map(select(.file and (.file | test($skip) | not))) | .[0:200]' <<<"$out" 2>/dev/null
)
# ck_shellcheck <dir>: shell scripts, only what shellcheck itself calls an error; not zsh (SC1071), which it cannot read. No .shellcheckrc of the repo is read.
ck_shellcheck() (
  cd "$1" || exit 1
  local out rc=0 f files=()
  while IFS= read -r -d '' f; do [ ! -f "$f" ] || [ -L "$f" ] || files+=("./$f"); done < <(git ls-files -z -- '*.sh' '*.bash' 2>/dev/null)
  [ "${#files[@]}" -gt 0 ] || { echo '[]'; exit 0; }
  out="$(ck_limit shellcheck --norc -e SC1071 -S error -f json1 "${files[@]}" 2>/dev/null)" || rc=$?
  [ "$rc" -le 1 ] || exit 1   # 1: it found something
  jq -ec '[.comments[] | {rule:"shellcheck/SC\(.code)", file:(.file | ltrimstr("./")), line, severity:"ERROR", message:(.message[0:300])}]' <<<"$out" 2>/dev/null
)
# ck_lint <dir>: Semgrep's result on stdin, out again with the linters' findings in its list. lint: the linters that ran.
# Semgrep's own status stays when it failed or is missing: a linter does not stand in for its rules.
ck_lint() {
  local t list
  { cat; echo
    for t in oxlint ruff shellcheck fallow; do
      ck_has "$t" || continue
      ! list="$("ck_$t" "$1")" || printf '{"tool":"%s","items":%s}\n' "$t" "$list"
    done; } | jq -sc --arg skip "$CK_LINT_SKIP" '.[0] as $s | .[1:] as $l | $s | .items = ((.items // []) + [$l[].items[] | select(.file | test($skip) | not)]) | .count = (.items | length) | .lint = [$l[].tool]
      | if .status == "clean" and .count > 0 then .status = "found" else . end'
}
