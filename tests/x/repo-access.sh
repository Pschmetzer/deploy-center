#!/bin/bash
# deploys repo-access (lib/x-repo-access.sh): deploy keys, webhook hosts and GitHub Apps from a fake gh, hosts not on
# allowedWebhookHosts, what an admin-only list hides is not known (not zero), and no key title, path or secret in the
# answer. Made-up names, no network.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  "api repos/acme/shop/keys?per_page=100") echo '[{"title":"old-build-box","created_at":"2020-01-01T00:00:00Z","read_only":true},{"title":"ci","created_at":"2026-12-01T00:00:00Z","read_only":false}]' ;;
  "api repos/acme/shop/hooks?per_page=100") echo '[{"config":{"url":"https://hooks.example.com/in?secret=s3cr3t"}},{"config":{"url":"https://collector.example.net/x"}}]' ;;
  "api repos/acme/docs/keys?per_page=100") echo '[]' ;;
  "api repos/acme/docs/hooks?per_page=100") echo "gh: Must have admin rights to Repository. (HTTP 404)" >&2; exit 1 ;;
  "api orgs/acme/installations?per_page=100") echo '{"total_count":2,"installations":[{"repository_selection":"all"},{"repository_selection":"selected"}]}' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
echo '{"allowedWebhookHosts":["example.com"]}' > "$tmp/deploy-center.json"
j="$(cli repo-access --repo acme/shop --repo acme/docs --file "$tmp/deploy-center.json" --json)"; rc=$?
expect "exit 1: a host not on the list, a key that writes" "$rc" "1"
expect "keys counted" "$(jq -c '.repos[0] | [.deployKeys, .oldKeys, .writeKeys]' <<<"$j")" '[2,1,1]'
expect "hosts, and the one not allowed" "$(jq -c '.repos[0] | [.webhookHosts, .foreignHosts]' <<<"$j")" '[["collector.example.net","hooks.example.com"],["collector.example.net"]]'
expect "admin only: not known, not zero" "$(jq -c '.repos[1] | [.deployKeys, .webhookHosts]' <<<"$j")" '[0,null]'
expect "apps" "$(jq -c '.apps' <<<"$j")" '[{"org":"acme","apps":2,"everyRepo":1}]'
expect "no title, path or secret" "$(grep -c 'old-build-box\|s3cr3t\|/in' <<<"$j")" "0"
t="$(cli repo-access --repo acme/shop --file "$tmp/deploy-center.json" --exit-zero)"; rc=$?
expect "--exit-zero" "$rc" "0"
has "text" "$t" "acme/shop: 2 deploy key(s) (1 older than a year, 1 can write); webhooks to collector.example.net, hooks.example.com  NOT ALLOWED: collector.example.net"
cli repo-access --repo "bad name" >/dev/null 2>&1; expect "a bad repo: exit 2" "$?" "2"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh.fail"; chmod +x "$tmp/bin/gh.fail"; cp "$tmp/bin/gh" "$tmp/bin/gh.ok"; cp "$tmp/bin/gh.fail" "$tmp/bin/gh"
cli repo-access --repo acme/shop >/dev/null 2>&1; expect "nothing readable: exit 1" "$?" "1"
cp "$tmp/bin/gh.ok" "$tmp/bin/gh"
has "listed in more" "$(cli more)" "repo-access"
exit "$fails"
