#!/bin/bash
# deploys dns-watch: a fake dig; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 SITE="$tmp/site"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$SITE" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
cat > "$tmp/bin/dig" <<'EOS'
#!/bin/bash
t="${@: -2:1}"; [ ! -f "$SITE/fail" ] || exit 9
cat "$SITE/$t" 2>/dev/null || true
EOS
chmod +x "$tmp/bin/dig"
echo 192.0.2.1 > "$SITE/A"; echo '10 mail.shop.example.' > "$SITE/MX"
r="$(lib x_dns_watch_main shop.example --json)"; expect "first sight is saved" "$(jq -c '[.checked, .changes]' <<<"$r") $?" '[1,[]] 0'
echo 192.0.2.9 > "$SITE/A"
rc=0; r="$(lib x_dns_watch_main shop.example --json)" || rc=$?
expect "before and after" "$(jq -c '.changes[0] | [.removed, .added]' <<<"$r") $rc" '[["A 192.0.2.1"],["A 192.0.2.9"]] 1'
rc=0; lib x_dns_watch_main shop.example >/dev/null || rc=$?; expect "reported until accepted" "$rc" 1
lib x_dns_watch_main shop.example --save >/dev/null; r="$(lib x_dns_watch_main shop.example --json)"; expect "accepted" "$(jq -c .changes <<<"$r") $?" '[] 0'
# a CNAME: dig +short A follows it, and a CDN answers with other addresses each time
rm -f "$SITE/MX"; echo cdn.example.net. > "$SITE/CNAME"
printf 'cdn.example.net.\n192.0.2.20\n' > "$SITE/A"; lib x_dns_watch_main www.shop.example >/dev/null
printf 'cdn.example.net.\n192.0.2.99\n' > "$SITE/A"
r="$(lib x_dns_watch_main www.shop.example --json)"; expect "other CDN addresses are no change" "$(jq -c .changes <<<"$r") $?" '[] 0'
jq '."www.shop.example" = ["A 192.0.2.20", "A cdn.example.net.", "CNAME cdn.example.net."]' "$DEPLOYS_CONFIG/dns-watch.json" > "$tmp/c" && mv "$tmp/c" "$DEPLOYS_CONFIG/dns-watch.json"
r="$(lib x_dns_watch_main www.shop.example --json)"; expect "a copy saved with addresses: no change either" "$(jq -c .changes <<<"$r") $?" '[] 0'
rm -f "$SITE/CNAME"
touch "$SITE/fail"; rc=0; r="$(lib x_dns_watch_main shop.example --json)" || rc=$?
expect "a failed lookup is not a change" "$(jq -c '[.changes, .failed]' <<<"$r") $rc" '[[],["shop.example"]] 1'
exit "$fails"
