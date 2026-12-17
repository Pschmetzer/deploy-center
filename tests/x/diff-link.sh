#!/bin/bash
# deploys diff ends with the GitHub compare link (stand-in provider and gh).
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst" "$tmp/bin"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '%s\n' '[{"name":"shop","id":"s1","auto":false,"repo":"acme/shop","ref":"main","lastSha":"aaaaaaa1111","headSha":"bbbbbbb2222"}]'; }
fake_has() { case "$1" in shop) echo s1;; *) return 1;; esac; }
P
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  *compare*) echo '{"commits":[],"files":[],"ahead_by":0}' ;;
  *check-runs*) echo '{"total_count":0,"check_runs":[]}' ;;
  *pulls*) echo '[]' ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
out="$(bash "$inst/deploys" diff shop 2>/dev/null)"
has "the link to the comparison" "$out" "In the browser: https://github.com/acme/shop/compare/aaaaaaa1111...main"
exit "$fails"
