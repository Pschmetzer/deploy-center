#!/bin/bash
# deploys scan-alerts (lib/x-scan-alerts.sh): open secret- and code-scanning alerts per repo, with a stand-in gh (it
# prints what --jq would) and a stand-in project list (all_json). Never a real account; no secret value anywhere.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
# The URL is the argument that starts with repos/; with --paginate --jq '.[] | …' gh prints one item per line.
u=""; for a; do case "$a" in repos/*) u="$a" ;; esac; done
items() { jq -c '.[]'; }
case "$u" in
  repos/acme/shop/secret-scanning/*) echo '[{"number":1,"type":"Stripe API Key","created":"2026-11-20T10:00:00Z","validity":"active","url":"https://github.com/acme/shop/security/secret-scanning/1"}]' | items ;;
  repos/acme/shop/code-scanning/*) echo '[{"number":4,"rule":"Reflected XSS","severity":"high","tool":"CodeQL","path":"src/page.js","created":"2026-11-01T00:00:00Z","url":"u"},{"number":5,"rule":"Unused variable","severity":"note","tool":"CodeQL","path":"src/a.js","created":"2026-11-02T00:00:00Z","url":"u"}]' | items ;;
  repos/acme/api/secret-scanning/*) echo '[]' | items ;;
  repos/acme/api/code-scanning/*) echo '[{"number":9,"rule":"SQL injection","severity":"critical","tool":"CodeQL","path":"db.py","created":"2026-11-29T00:00:00Z","url":"u"}]' | items ;;
  repos/acme/clean/secret-scanning/*) echo '[]' | items ;;
  repos/acme/clean/code-scanning/*) echo '{"message":"no analysis found"}' >&2; exit 1 ;;
  *) echo '{"message":"Secret scanning is disabled on this repository."}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"netlify\",\"name\":\"clean\",\"repo\":\"acme/clean\"},
      {\"platform\":\"vercel\",\"name\":\"closed\",\"repo\":\"acme/closed\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_scan_alerts_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "a leaked secret first, then the worst code alert" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/shop","acme/api"]'
expect "the secret: type, validity, age" "$(jq -c '.repos[0].secrets[0] | [.type, .validity, .ageDays]' <<<"$j")" '["Stripe API Key","active",9]'
expect "code alerts worst first" "$(jq -c '[.repos[0].code[] | .severity]' <<<"$j")" '["high","note"]'
expect "totals" "$(jq -c '[.secrets, .active, .code, .high]' <<<"$j")" "[1,1,3,2]"
expect "a kind that is off" "$(jq -c '[.secretsOff, .codeOff, .noRepo]' <<<"$j")" '[["acme/closed"],["acme/clean","acme/closed"],1]'
expect "the secret is hidden at the source" "$(grep -c 'secret-scanning/alerts?state=open&hide_secret=true' "$GH_LOG")" "4"
expect "the secret field is never asked for" "$(grep 'secret-scanning' "$GH_LOG" | grep -c '\.secret[^_]')" "0"
expect "exit 1 on a leaked secret" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: heading" "$o" "Open scanning alerts: 1 leaked secret (1 still valid), 3 code alerts (2 critical or high)"
has "text: secret" "$o" "SECRET  Stripe API Key, STILL VALID, 9 days open"
has "text: code" "$o" "high  Reflected XSS  src/page.js  (CodeQL)"
has "text: off" "$o" "Code scanning off or not readable: acme/clean, acme/closed"
has "text: advice" "$o" "Revoke a leaked secret at its provider first"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
