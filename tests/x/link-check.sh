#!/bin/bash
# deploys link-check (lib/x-link-check.sh): broken links of the home page and the sitemap, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""; head=0; w=0
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -I) head=1 ;; -w) w=1; shift ;; -A|--max-time|--max-redirs) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
printf() { if [ "$#" = 1 ] && [ "$w" = 0 ]; then :; else builtin printf "$@"; fi; }
echo "$head $u" >> "$CURL_LOG"
body() { printf '%s' "$1" > "$o"; printf 200; }
case "$u" in
  https://shop.example.com/) body '<html><a href="/about">About</a> <a href="/gone#top">Old</a> <a href="pricing">P</a> <a href="https://shop.example.com/about">Again</a> <a href="mailto:hi@example.com">Mail</a> <a href="#x">Anchor</a> <a href="https://elsewhere.example.org/dead">Ext</a> <a href="/admin">Admin</a> <a href="/api?x=1&amp;y=2">API</a></html>' ;;
  https://shop.example.com/sitemap.xml) builtin printf '<?xml version="1.0"?><urlset><url><loc>https://shop.example.com/</loc></url><url><loc> https://shop.example.com/blog/old-post </loc></url><url><loc>https://other.example.org/x</loc></url></urlset>' > "$o"; printf 200 ;;
  https://shop.example.com/about|https://shop.example.com/pricing) printf 200 ;;
  https://shop.example.com/gone) printf 404 ;;
  https://shop.example.com/admin) printf 401 ;;
  https://shop.example.com/api?x=1\&y=2) [ "$head" = 1 ] && printf 405 || printf 200 ;;
  https://shop.example.com) printf 200 ;;
  https://shop.example.com/blog/old-post) printf 500 ;;
  https://elsewhere.example.org/dead) printf 000; exit 6 ;;
  https://docs.example.com/) body '<html><a href="/a">a</a></html>' ;;
  https://docs.example.com/sitemap.xml) printf 404 ;;
  https://docs.example.com/a) printf 200 ;;
  *) printf 000; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_link_check_main "$@"' _ "$@"
}
links() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; lc_links "$1" "$2" "$3"' _ "$1" "$2" "$3"; }
expect "links: same site, absolute, no fragments" "$(links '<a href="/x#y">x</a><a class=a href=z>z</a><a href="//e.com/q">q</a><a href="https://f.org/">f</a>' 'https://e.com/' 0 | tr '\n' '|')" "https://e.com/x|https://e.com/z|https://e.com/q|"
expect "links: --external" "$(links '<a href="https://f.org/">f</a>' 'https://e.com/' 1)" "https://f.org/"
j="$(run 1)"; rc=$?
expect "most broken first" "$(jq -c '[.sites[] | [.project, .checked, (.broken | length), .reached]]' <<<"$j")" '[["vercel:shop",7,2,true],["netlify:docs",1,0,true],["vercel:down",0,0,false]]'
expect "the broken links and where they were found" "$(jq -c '.sites[0].broken | map([.url, .status, .from])' <<<"$j")" '[["https://shop.example.com/gone","404","home page"],["https://shop.example.com/blog/old-post","500","sitemap"]]'
expect "a login wall is not broken" "$(jq -c '.sites[0].skipped | map(.url)' <<<"$j")" '["https://shop.example.com/admin"]'
expect "HEAD refused: GET" "$(grep -c '^0 https://shop.example.com/api' "$CURL_LOG")" "1"
expect "other sites are left out without --external" "$(grep -c 'elsewhere.example.org\|other.example.org' "$CURL_LOG")" "0"
expect "total broken" "$(jq .broken <<<"$j")" "2"
expect "exit 1 when broken" "$rc" "1"
expect "--external adds the other site" "$(run 1 shop --external --exit-zero | jq -c '[.sites[0].broken[].url]')" '["https://shop.example.com/gone","https://elsewhere.example.org/dead","https://shop.example.com/blog/old-post"]'
expect "--max 2" "$(run 1 shop --max 2 --exit-zero | jq -c '.sites[0] | [.checked, .found]')" '[2,7]'
o="$(run 0 --exit-zero)"
has "text: site" "$o" "vercel:shop  7 of 7 links checked, 2 broken, 1 behind a login or a limit"
has "text: broken" "$o" "404  https://shop.example.com/gone  (home page)"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
has "markdown" "$(run 0 --markdown --exit-zero)" "| vercel:shop | https://shop.example.com/blog/old-post | 500 | sitemap |"
run 1 --max 0 >/dev/null 2>&1; expect "--max 0" "$?" "2"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
exit "$fails"
