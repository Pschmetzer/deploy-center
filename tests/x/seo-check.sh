#!/bin/bash
# deploys seo-check (lib/x-seo-check.sh): noindex and robots.txt on production sites, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
h=""; o=""; u=""
while [ "$#" -gt 0 ]; do case "$1" in -D) h="$2"; shift ;; -o) o="$2"; shift ;; -A|--max-time|-w) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
page() { [ -z "$h" ] || printf 'HTTP/2 200\r\ncontent-type: text/html\r\n%s\r\n' "$2" > "$h"; printf '%s' "$1" > "$o"; printf 200; }
robots() { printf '%s' "$1" > "$o"; printf 200; }
case "$u" in
  https://shop.example.com) page '<html><head><title>Shop</title></head></html>' '' ;;
  https://shop.example.com/robots.txt) robots $'User-agent: *\nAllow: /\nSitemap: https://shop.example.com/sitemap.xml\n' ;;
  https://docs.example.com) page '<html><head><META name="robots" content="noindex, nofollow"></head></html>' '' ;;
  https://docs.example.com/robots.txt) robots $'User-agent: *\nDisallow:\n' ;;
  https://staging-left.example.com) page '<html></html>' '' ;;
  https://staging-left.example.com/robots.txt) robots $'# staging\nUser-agent: Googlebot\nDisallow: /private\n\nUser-agent: *\nDisallow: /\n' ;;
  https://api.example.com) page '{"ok":true}' 'X-Robots-Tag: noindex' ;;
  https://api.example.com/robots.txt) printf 404 ;;
  https://blog.vercel.app) page '<html></html>' '' ;;
  https://blog.vercel.app/robots.txt) robots $'User-agent: BadBot\nDisallow: /\n' ;;
  *) printf 000; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"https://docs.example.com/\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"left\",\"domain\":\"staging-left.example.com\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"api\",\"domain\":\"api.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"blog\",\"domain\":null,\"url\":\"https://blog.vercel.app\"},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"none\",\"domain\":null,\"url\":null}]"; }
    json="$1"; shift; x_seo_check_main "$@"' _ "$@"
}
rb() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; seo_robots "$1"' _ "$1"; }
expect "robots: all disallowed" "$(rb $'User-agent: *\nDisallow: /')" '{"disallowAll":true,"sitemap":false}'
expect "robots: only one bot" "$(rb $'User-agent: BadBot\nDisallow: /\nUser-agent: *\nDisallow: /tmp')" '{"disallowAll":false,"sitemap":false}'
expect "robots: grouped agents" "$(rb $'User-agent: a\nUser-agent: *\nDisallow: / # all\nSitemap: x')" '{"disallowAll":true,"sitemap":true}'
expect "robots: empty Disallow allows" "$(rb $'User-agent: *\nDisallow:')" '{"disallowAll":false,"sitemap":false}'
expect "robots: CRLF" "$(rb $'User-agent: *\r\nDisallow: /\r\n')" '{"disallowAll":true,"sitemap":false}'
j="$(run 1)"; rc=$?
expect "hidden first" "$(jq -c '.sites | map([.name, .state, .hidden])' <<<"$j")" \
  '[["api","hidden",["noindex header"]],["docs","hidden",["noindex meta tag"]],["left","hidden",["robots.txt disallows all"]],["down","down",[]],["blog","ok",[]],["shop","ok",[]]]'
expect "the custom domain over the platform URL" "$(jq -r '.sites[] | select(.name == "shop") | .url' <<<"$j")" "https://shop.example.com"
expect "notes" "$(jq -c '[.sites[] | select(.name == "blog" or .name == "api") | .notes]' <<<"$j")" '[["no robots.txt"],["no sitemap in robots.txt"]]'
expect "hidden count" "$(jq .hidden <<<"$j")" "3"
expect "exit 1 when hidden" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "named projects only" "$(run 1 shop vercel:blog | jq -c '[.sites[].name]')" '["blog","shop"]'
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
o="$(run 0 --exit-zero)"
has "text: hidden" "$o" "render:api  https://api.example.com  HIDDEN: noindex header"
has "text: ok" "$o" "vercel:shop  https://shop.example.com  indexable"
has "text: down" "$o" "not checked (no answer)"
has "text: changes nothing" "$o" "nothing was changed here"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
