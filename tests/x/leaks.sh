#!/bin/bash
# deploys leaks (lib/x-leaks.sh) with a fake gitleaks: hashes instead of values, still-there, examples, verdicts.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin" "$tmp/work" "$DEPLOYS_CONFIG/scan/checks"; export DEPLOYS_SCAN_DIR="$DEPLOYS_CONFIG/scan"
cat > "$tmp/bin/gitleaks" <<'G'
#!/bin/bash
v=made-up-value; [[ "$*" != *--redact* ]] || v=REDACTED
a='{"RuleID":"generic","File":"src/a.js","StartLine":3,"Commit":"0123456789","Secret":"'$v'"}'
[ "$1" != dir ] || { echo "[$a]"; exit 2; }
echo "[$a,{\"RuleID\":\"generic\",\"File\":\"tests/fixtures/b.js\",\"StartLine\":1,\"Commit\":\"0123456789\",\"Secret\":\"$v\"}]"; exit 2
G
chmod +x "$tmp/bin/gitleaks"; export PATH="$tmp/bin:$PATH"
r() { ( DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e; ck_gitleaks "$tmp/work" ); }
o="$(r)"
expect "two hits: one still there, one looks like an example" "$(jq -c '[.count, .items[0].inHead, .items[1].inHead, .items[1].example]' <<<"$o")" '[2,true,false,true]'
expect "the same key has the same hash" "$(jq -c '(.items[0].key | length) == 16 and .items[0].key == .items[1].key' <<<"$o")" "true"
case "$o" in *made-up-value*) fail "no value in the result" "it is there" ;; *) ok "no value in the result" ;; esac
expect "the hash key is private" "$(perl -e 'printf "%o", (stat shift)[2] & 0777' "$DEPLOYS_CONFIG/leaks-hash.key")" "600"
for n in web api; do jq -n --arg r "acme/$n" --argjson g "$o" '{repo:$r, gitleaks:$g, semgrep:{secrets:[]}}' > "$DEPLOYS_SCAN_DIR/checks/c-$n.json"; done
echo '{"checks":[{"id":"c-web","repo":"acme/web","at":1,"status":"done"},{"id":"c-api","repo":"acme/api","at":1,"status":"done"}]}' > "$DEPLOYS_CONFIG/scan.json"
expect "one key in two repos" "$(cli leaks acme/web --json | jq -c '[length, .[0].alsoIn]')" '[2,["acme/api"]]'
cli leaks mark acme/web generic src/a.js replaced >/dev/null; expect "replaced: gone from the list, kept with --all" "$(cli leaks acme/web --json | jq length)$(cli leaks acme/web --all --json | jq length)" "12"
cli leaks mark acme/web generic nowhere.js replaced >/dev/null 2>&1; expect "a hit that is not there: an error" "$?" "1"
exit "$fails"
