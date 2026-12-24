#!/bin/bash
# The linters of the security check (lib/lint.sh): oxlint and ruff next to Semgrep, and their first night (lib/nightly.sh).
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_LIB=1
# shellcheck source=/dev/null
. ./deploys
set +e
mkdir -p "$tmp/bin" "$tmp/w/src"; W="$tmp/w"
printf '{ "extends": "expo/tsconfig.base", "compilerOptions": { "types": ["node"], "strict": true } }' > "$W/tsconfig.json"
cat > "$tmp/bin/oxlint" <<'SH'
#!/bin/bash
echo "$*" >> "$OX_ARGS"
case " $* " in *" --type-aware "*) [ -z "${OX_NO_TYPES:-}" ] || { echo "Failed to find tsgolint executable"; exit 1; } ;; esac
[ -z "${OX_BROKEN:-}" ] || { echo oops; exit 1; }
cat <<'J'
{"diagnostics":[
 {"code":"eslint(no-dupe-keys)","severity":"error","message":"Duplicate key","filename":"src/a.ts","labels":[{"span":{"line":3}}]},
 {"code":"typescript(no-floating-promises)","severity":"warning","message":"Promises must be awaited","filename":"src/b.ts","labels":[{"span":{"line":7}}]},
 {"code":"eslint(no-dupe-keys)","severity":"error","message":"Duplicate key","filename":"src/a.test.ts","labels":[]},
 {"code":"typescript(tsconfig-error)","severity":"error","message":"Invalid tsconfig","filename":"tsconfig.json","labels":[]},
 {"severity":"error","message":"Unexpected token","filename":"src/c.ts","labels":[]}]}
J
exit 1
SH
cat > "$tmp/bin/ruff" <<'SH'
#!/bin/bash
echo '[{"code":"F821","filename":"'"$(pwd -P)"'/app/x.py","location":{"row":4},"message":"Undefined name"},{"code":"F811","filename":"'"$(pwd -P)"'/app/tests/x.py","location":{"row":1},"message":"Redefinition"}]'
SH
cat > "$tmp/bin/fallow" <<'SH'
#!/bin/bash
[ -z "${FW_BROKEN:-}" ] || { echo '{"error":"x"}'; exit 2; }
[ -z "${FW_FOUND:-}" ] || { cat <<'J'
{"kind":"dead-code","unused_files":[{"path":"public/sw.js"}],"unused_exports":[{"path":"src/a.ts","export_name":"old","line":5},{"path":"src/a.test.ts","export_name":"t","line":1}],
 "unused_dependencies":[{"path":"package.json","package_name":"left-pad","line":9}],"unused_dev_dependencies":[{"path":"package.json","package_name":"eslint-config-next","line":20}]}
J
exit 1; }
echo '{"kind":"dead-code"}'
SH
chmod +x "$tmp/bin/"*; export PATH="$tmp/bin:$PATH" OX_ARGS="$tmp/ox-args"
clean='{"status":"clean","count":0,"items":[],"secrets":[]}'
o="$(ck_lint "$W" <<<"$clean")"
expect "both linters: findings without tests and tsconfig noise" "$(jq -c '[.status, .count, .lint]' <<<"$o")" '["found",4,["oxlint","ruff","shellcheck","fallow"]]'
expect "rule, place and severity" "$(jq -c '[.items[] | "\(.severity) \(.rule) \(.file):\(.line)"]' <<<"$o")" \
  '["ERROR oxlint/no-dupe-keys src/a.ts:3","WARNING oxlint/no-floating-promises src/b.ts:7","WARNING oxlint/syntax src/c.ts:1","ERROR ruff/F821 app/x.py:4"]'
has "no config of the repo is read" "$(cat "$OX_ARGS")" "--disable-nested-config"
expect "tsconfig: nothing only an install could resolve" "$(jq -c . "$W/tsconfig.json")" '{"compilerOptions":{"types":[],"strict":true}}'
expect "without tsgolint: the rules that need no types" "$(OX_NO_TYPES=1 ck_lint "$W" <<<"$clean" | jq -c .lint)" '["oxlint","ruff","shellcheck","fallow"]'
expect "a linter that fails is not listed" "$(OX_BROKEN=1 ck_lint "$W" <<<"$clean" | jq -c '[.count, .lint]')" '[1,["ruff","shellcheck","fallow"]]'
G="$tmp/g"; mkdir -p "$G"; git -C "$G" init -q; echo 'disable=all' > "$G/.shellcheckrc"; printf '#!/bin/bash\nif [ 1 = 1 ]; then\n  echo hi\n' > "$G/a b.sh"; git -C "$G" add .
! command -v shellcheck >/dev/null || expect "shellcheck: a script that cannot run is an error" "$(ck_shellcheck "$G" | jq -c '[.[] | "\(.severity) \(.file)"] | unique')" '["ERROR a b.sh"]'
expect "fallow: dead code Claude may remove is an error, a file or dev package is only shown" \
  "$(FW_FOUND=1 ck_fallow "$W" | jq -c '[.[] | "\(.severity) \(.rule) \(.file):\(.line)"]')" \
  '["WARNING fallow/unused-file public/sw.js:1","ERROR fallow/unused-export src/a.ts:5","ERROR fallow/unused-dependency package.json:9","WARNING fallow/unused-dev-dependency package.json:20"]'
expect "fallow: a failed run is not clean" "$(FW_BROKEN=1 ck_lint "$W" <<<"$clean" | jq -c .lint)" '["oxlint","ruff","shellcheck"]'
expect "Semgrep's error stays an error" "$(ck_lint "$W" <<<'{"status":"error","count":0,"items":[],"error":"semgrep exited 142"}' | jq -c '[.status, .count]')" '["error",4]'
expect "no linter: Semgrep's result as it was" "$( (ck_has() { return 1; }; ck_lint "$W" <<<"$clean") | jq -c '[.status, .count, .lint]')" '["clean",0,[]]'

expect "ck_missing: what is not installed" "$( (ck_has() { case "$1" in (ruff|tsgolint) return 1 ;; esac; }; ck_missing) | xargs)" "ruff tsgolint"
# The first night with a linter: what it finds was there before. From the next night on it counts.
ng_projects() { echo '[{"name":"docs","platform":"vercel","repo":"acme/docs","ref":"main"}]'; }
ck_has() { return 0; }; af_notify() { :; }
found() { jq -nc --argjson l "$1" --argjson r "$2" '{osv:{items:[]}, gitleaks:{items:[]}, semgrep:{lint:$l, secrets:[], items:($r | map({rule:., file:"a.ts", line:1, severity:"ERROR", message:"m"}))}}'; }
check_run() { mkdir -p "$SCAN_DIR/checks"; echo "$F" > "$SCAN_DIR/checks/$1.json"; sc_edit '.checks = ((.checks // []) | map(if .id == $i then . + {status:"done"} else . end))' --arg i "$1"; }
news() { nightly_run 2>&1 | sed -n 's/^Nightly check: \([0-9]*\) new finding.*/\1/p'; }
F="$(found '[]' '["js.eval"]')"; nightly_run >/dev/null 2>&1
F="$(found '["oxlint"]' '["js.eval","js.new","oxlint/no-dupe-keys"]')"; expect "first night of a linter: only Semgrep's new finding is news" "$(news)" "1"
F="$(found '["oxlint"]' '["js.eval","js.new","oxlint/no-dupe-keys","oxlint/use-isnan"]')"; expect "the night after: a new linter finding is news" "$(news)" "1"

# Semgrep: the first time it gets through a repo is its baseline too; after that new findings count.
sgf() { found "$1" "$2" | jq -c --arg s "$3" '.semgrep.status = $s'; }
ng_projects() { echo '[{"name":"big","platform":"vercel","repo":"acme/big","ref":"main"}]'; }
F="$(sgf '["oxlint"]' '[]' error)"; nightly_run >/dev/null 2>&1
F="$(sgf '["oxlint"]' '["js.a"]' error)"; expect "Semgrep still incomplete: what it finds is no news" "$(news)" "0"
F="$(sgf '["oxlint"]' '["js.a","js.b","oxlint/use-isnan"]' found)"; expect "Semgrep through for the first time: only the linter's finding is news" "$(news)" "1"
F="$(sgf '["oxlint"]' '["js.a","js.b","js.c","oxlint/use-isnan"]' found)"; expect "the night after: Semgrep's new finding is news" "$(news)" "1"

# A large repo goes through Semgrep in parts; one that fails costs only its own findings.
R="$tmp/big"; mkdir -p "$R/tests"; git init -q "$R"; touch "$R/a.ts" "$R/b.ts" "$R/c d.ts" "$R/e.ts" "$R/tests/t.ts"; git -C "$R" add -A
cat > "$tmp/bin/semgrep" <<'SH'
#!/bin/bash
echo "$*" | sed 's/.*--quiet //' >> "$SG_ARGS"
case " $* " in *" ${SG_BAD:-none} "*) exit 124 ;; esac
echo '{"results":[{"check_id":"js.x","path":"./a.ts","start":{"line":1},"extra":{"severity":"ERROR","message":"m"}}]}'
SH
chmod +x "$tmp/bin/semgrep"; export SG_ARGS="$tmp/sg-args"; CHECK_SEMGREP_PART=2; CK_RULES=()
expect "parts: findings of all, paths as in one run" "$(ck_semgrep "$R" | jq -c '[.status, .count, .items[0].file, .error]')" '["found",2,"a.ts",null]'
expect "parts: every file once, no tests" "$(cat "$SG_ARGS")" "./a.ts ./b.ts
./c d.ts ./e.ts"
expect "a part out of time: the others' findings stay, and it says so" "$(SG_BAD=./e.ts ck_semgrep "$R" | jq -c '[.status, .count, .error]')" '["error",1,"semgrep: 1 of 2 parts not checked (exit 124)"]'
CHECK_SEMGREP_PART=9; : > "$SG_ARGS"; ck_semgrep "$R" >/dev/null; expect "a small repo in one run" "$(cat "$SG_ARGS")" "."
exit "$fails"
