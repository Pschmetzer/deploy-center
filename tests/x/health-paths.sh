#!/bin/bash
# deploys health-paths (lib/x-health-paths.sh): the health endpoints and the sample of the sitemap, with a stand-in curl
# and a stand-in project list (all_json). Made-up site, no network.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
# The stand-in: -o <file>, -w <format> and the address (the last argument) are read.
out=/dev/null; fmt=""
while [ "$#" -gt 1 ]; do case "$1" in -o) out="$2"; shift ;; -w) fmt="$2"; shift ;; esac; shift; done
u="$1"; echo "$u" >> "$CURL_LOG"
code=404; ct="text/html"; body="not found"
case "$u" in
  https://shop.example/health) code=200; ct="application/json"; body='{"ok":true}' ;;
  https://shop.example/sitemap.xml) code=200; ct="application/xml"
    body='<?xml version="1.0"?><urlset><url><loc>https://shop.example/</loc></url><url><loc>https://evil.example/x</loc></url><url><loc>https://shop.example/a</loc></url><url><loc>https://shop.example/b</loc></url><url><loc>https://shop.example/c</loc></url></urlset>' ;;
  https://shop.example/|https://shop.example/a) code=200 ;;
  https://shop.example/b) code=301 ;;
esac
printf '%s' "$body" > "$out"
case "$fmt" in *content_type*) printf '%s\037%s\037%s' "$code" "$ct" "${#body}" ;; *) printf '%s' "$code" ;; esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example\",\"url\":\"https://shop.vercel.app\"}]"; }
    json="$1"; shift; x_health_paths_main "$@"' _ "$@"
}
j="$(run 1)"
expect "the health path found" "$(jq -c '.sites[0].found | map(.path)' <<<"$j")" '["/health"]'
expect "suggested" "$(jq -r '.sites[0].suggest' <<<"$j")" "https://shop.example/health"
expect "the sample: three addresses of the site, in order, none of another host" "$(jq -c '.sites[0].pages | map([.path, .status, .ok])' <<<"$j")" '[["/",200,true],["/a",200,true],["/b",301,true]]'
expect "pages are not health endpoints" "$(jq -c '.sites[0].tried | map(.path) | index("/a")' <<<"$j")" "null"
expect "the foreign address is not asked" "$(grep -c evil.example "$CURL_LOG")" "0"
expect "only three pages asked" "$(grep -c 'shop.example/c$' "$CURL_LOG")" "0"
o="$(run 0)"
has "text: health" "$o" "health: /health (JSON)"
has "text: the sample" "$o" "sitemap sample: / 200, /a 200, /b 301"
# --pages: the known pages that answer 200, then the sitemap's; kept only with --save, and only paths that answer 200
j="$(run 1 --pages)"
expect "pages: what answers 200 is suggested, without the home page" "$(jq -c '.sites[0].suggestPages' <<<"$j")" '["/a"]'
expect "pages: nothing written without --save" "$([ -e "$DEPLOYS_CONFIG/health-pages.json" ] && echo yes || echo no)" no
expect "pages: the sign-in page is asked even without a sitemap entry" "$(grep -c 'shop.example/login$' "$CURL_LOG")" 1
run 0 --pages --save >/dev/null 2>&1
expect "pages: kept per project" "$(jq -c . "$DEPLOYS_CONFIG/health-pages.json")" '{"vercel:shop":["/a"]}'
expect "without --pages the report is as before" "$(run 1 | jq -c '.sites[0] | has("suggestPages")')" false
expect "pages: ranked, sign-in and money first" "$(printf 'https://x/about\nhttps://x/blog/a\nhttps://x/shop\n' | DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; hp_rank' | tr '\n' ' ')" "/login /signin /cart /checkout /shop /about /blog/a "
exit "$fails"
