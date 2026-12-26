#!/bin/bash
# deploys actions-secrets (lib/x-actions-secrets.sh): old GitHub Actions secrets, names and dates only, with a stand-in
# gh and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop/actions/secrets*) echo '{"total_count":3,"secrets":[{"name":"VERCEL_TOKEN","created_at":"2023-01-01T00:00:00Z","updated_at":"2024-06-01T00:00:00Z"},{"name":"NPM_TOKEN","created_at":"2025-01-01T00:00:00Z","updated_at":"2025-11-01T00:00:00Z"},{"name":"SENTRY_DSN","created_at":"2026-10-01T00:00:00Z","updated_at":"2026-10-01T00:00:00Z"}]}' ;;
  repos/acme/api/actions/secrets*) echo '{"total_count":1,"secrets":[{"name":"DEPLOY_KEY","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}]}' ;;
  *) echo '{"message":"Resource not accessible by integration"}'; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-preview\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"theirs\",\"repo\":\"other/theirs\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_actions_secrets_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "only the old ones, oldest first" "$(jq -c '.repos | map([.repo, .total, .old, (.secrets | map([.name, .days]))])' <<<"$j")" '[["acme/shop",3,2,[["VERCEL_TOKEN",912],["NPM_TOKEN",394]]]]'
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["other/theirs"]'
expect "each repo once" "$(grep -c 'acme/shop' "$GH_LOG")" "1"
expect "--json: exit 1 while one is old, as the text" "$rc" "1"
run 1 --exit-zero >/dev/null; expect "--json --exit-zero: 0" "$?" "0"
run 1 --days 5000 >/dev/null; expect "--json, none old: 0" "$?" "0"
expect "--all lists every secret" "$(run 1 --all | jq -c '[.repos[] | [.repo, (.secrets | length)]]')" '[["acme/shop",3],["acme/api",1]]'
expect "--days 300: the api key too" "$(run 1 --days 300 | jq -c '[.repos[].repo]')" '["acme/shop","acme/api"]'
expect "--repo" "$(run 1 --repo acme/api --days 1 | jq -c '[.repos[].repo]')" '["acme/api"]'
o="$(run 0)"
has "text: a secret" "$o" "VERCEL_TOKEN  912 days (2024-06-01)"
has "text: the settings page" "$o" "https://github.com/acme/shop/settings/secrets/actions"
has "text: names only" "$o" "Names and dates only"
has "text: unreadable" "$o" "Not readable: other/theirs"
has "none old" "$(run 0 --days 5000)" "No Actions secret unchanged for 5000 days or more."
run 1 --days 0 >/dev/null 2>&1; expect "--days 0" "$?" "2"
run 1 --repo bad >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
exit "$fails"
