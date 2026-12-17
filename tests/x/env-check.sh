#!/bin/bash
# deploys env-check (lib/x-env-check.sh): names read by added lines against the production names of a stand-in provider.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst" "$tmp/bin"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '%s\n' '[{"name":"shop","id":"s1","auto":false,"repo":"acme/shop","ref":"main","lastSha":"aaaaaaa1111","headSha":"bbbbbbb2222"}]'; }
fake_has() { case "$1" in shop) echo s1;; *) return 1;; esac; }
fake_env_names() { printf '%s\n' '[{"key":"HAVE","targets":["production"]},{"key":"PREVIEW_ONLY","targets":["preview"]}]'; }
P
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in *compare*) cat "$COMPARE" ;; *) exit 1 ;; esac
G
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" COMPARE="$tmp/compare.json"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>&1; }
jq -n '{files:[
  {filename:"src/a.ts", additions:4, patch:"@@ -1 +1,4 @@\n+const a = process.env.HAVE, b = process.env[\"PREVIEW_ONLY\"];\n+const { FROM_BRACES, OTHER: x } = process.env;\n+if (process.env.NODE_ENV) sk(\"VALUE-NOT-SHOWN\", import.meta.env.VITE_URL);\n-process.env.REMOVED_LINE"},
  {filename:"app.py", additions:1, patch:"+k = os.environ.get(\u0027PY_KEY\u0027)"},
  {filename:"tests/a.test.ts", additions:1, patch:"+process.env.ONLY_IN_TESTS"},
  {filename:"big.js", additions:9000}]}' > "$COMPARE"
out="$(c env-check shop --json)"; rc=$?
expect "a missing name: exit 1" "$rc" "1"
expect "missing names" "$(jq -c '[.missing[].name]' <<<"$out")" '["FROM_BRACES","OTHER","PREVIEW_ONLY","PY_KEY","VITE_URL"]'
expect "a file without diff text is counted" "$(jq .unread <<<"$out")" "1"
txt="$(c env-check shop)"
has "text: name and file" "$txt" "PY_KEY  (app.py)"
expect "no code is printed" "$(grep -c 'VALUE-NOT-SHOWN' <<<"$txt$out")" "0"
jq -n '{files:[{filename:"src/a.ts", additions:1, patch:"+process.env.HAVE"}]}' > "$COMPARE"
out="$(c env-check shop)"; expect "all set: exit 0" "$?" "0"
has "all set: says so" "$out" "1 checked"
c env-check >/dev/null; expect "no project: exit 2" "$?" "2"
exit "$fails"
