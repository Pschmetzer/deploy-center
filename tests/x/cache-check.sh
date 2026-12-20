#!/bin/bash
# deploys cache-check (lib/x-cache-check.sh): Cache-Control of the home page and its assets, with a stand-in curl and
# a stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
d=/dev/null; o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -D) d="$2"; shift ;; -o) o="$2"; shift ;; -A|--max-time|-w) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
h() { printf 'HTTP/2 200\r\n%s\r\n\r\n' "$1" > "$d"; printf '%s' "$2" > "$o"; printf 200; }
case "$u" in
  https://shop.example.com/) printf 'HTTP/2 301\r\ncache-control: max-age=31536000\r\n\r\n' > "$d"
     printf 'HTTP/2 200\r\nCache-Control: public, max-age=3600\r\n\r\n' >> "$d"
     printf '%s' '<html><link rel="stylesheet" href="/assets/app.css"><script src="/_next/static/chunks/main-3f9a2b1c4d.js"></script><script src="https://cdn.example.net/x.js"></script><script src="https://shop.example.com/js/site.js"></script><script src="//cdn.example.net/y.js"></script></html>' > "$o"; printf 200 ;;
  https://shop.example.com/assets/app.css) h 'cache-control: public, max-age=31536000, immutable' ;;
  https://shop.example.com/_next/static/chunks/main-3f9a2b1c4d.js) h 'cache-control: max-age=600' ;;
  https://shop.example.com/js/site.js) h 'cache-control: max-age=86400, must-revalidate' ;;
  https://docs.example.com/) h 'cache-control: public, max-age=0, must-revalidate' '<html><script src="/app.4c1e9a7b.js"></script></html>' ;;
  https://docs.example.com/app.4c1e9a7b.js) h 'cache-control: public, max-age=31536000, immutable' ;;
  https://blog.example.com/) h 'content-type: text/html' '<html></html>' ;;
  https://apex.example.com/) printf 'HTTP/2 200\r\n\r\n' > "$d"; printf '%s' '<html><script src="https://www.apex.example.com/a.9f8e7d6c.js"></script><script src="/gone.js"></script></html>' > "$o"; printf '200 https://www.apex.example.com/' ;;
  https://www.apex.example.com/a.9f8e7d6c.js) h 'cache-control: public, max-age=31536000, immutable' ;;
  https://www.apex.example.com/gone.js) printf 'HTTP/2 404\r\ncache-control: max-age=31536000\r\n\r\n' > "$d"; printf 404 ;;
  https://err.example.com/) printf 503 ;;
  *) printf 000; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"blog\",\"domain\":\"blog.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_cache_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "the HTML of the last response" "$(jq -c '.sites[0].html | [.cacheControl, .maxAge]' <<<"$j")" '["public, max-age=3600",3600]'
expect "HTML kept an hour is a problem" "$(jq -c '.sites[0].html.problems' <<<"$j")" '["HTML kept 3600s: visitors see the old version after a deploy"]'
expect "same-site assets only" "$(jq -c '[.sites[0].assets[].url]' <<<"$j")" '["https://shop.example.com/assets/app.css","https://shop.example.com/_next/static/chunks/main-3f9a2b1c4d.js","https://shop.example.com/js/site.js"]'
expect "unhashed and kept a year" "$(jq -c '.sites[0].assets[0] | [.hashed, .problems]' <<<"$j")" '[false,["no hash in the name but kept 31536000s: a deploy may not reach browsers"]]'
expect "hashed but short" "$(jq -c '.sites[0].assets[1] | [.hashed, .problems, .notes]' <<<"$j")" '[true,[],["hashed but kept only 600s (could be immutable, a year)"]]'
expect "must-revalidate is fine" "$(jq -c '.sites[0].assets[2].problems' <<<"$j")" '[]'
expect "docs: all fine" "$(jq -c '.sites[] | select(.project == "netlify:docs") | [.problems, .html.problems, .assets[0].hashed, .assets[0].notes]' <<<"$j")" '[0,[],true,[]]'
expect "no Cache-Control is a note" "$(jq -c '.sites[] | select(.project == "render:blog") | .html | [.maxAge, .notes]' <<<"$j")" '[null,["no Cache-Control on the HTML (the CDN and browsers guess)"]]'
expect "an http domain is asked over https" "$(grep -c '^https://docs.example.com/$' "$CURL_LOG")" "1"
expect "other sites are not asked" "$(grep -c 'cdn.example.net' "$CURL_LOG")" "0"
expect "order and total" "$(jq -c '[[.sites[].project], .problems]' <<<"$j")" '[["vercel:shop","netlify:docs","render:blog","vercel:down"],2]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: html" "$o" "vercel:shop  HTML: public, max-age=3600"
has "text: asset" "$o" "/assets/app.css  public, max-age=31536000, immutable"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
# after a redirect the assets of the new origin; a 404 asset is not judged by its headers; an error page names its code
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"apex\",\"domain\":\"apex.example.com\",\"url\":null},{\"platform\":\"vercel\",\"name\":\"err\",\"domain\":\"err.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_cache_check_main "$@"' _ "$@"
}
j="$(run2 1)"
expect "origin after the redirect" "$(jq -c '[.sites[0].assets[].url]' <<<"$j")" '["https://www.apex.example.com/a.9f8e7d6c.js","https://www.apex.example.com/gone.js"]'
expect "a 404 asset" "$(jq -c '.sites[0].assets[1] | [.problems, .notes]' <<<"$j")" '[[],["answers 404: its cache headers were not read"]]'
has "text: status code" "$(run2 0 --exit-zero)" "https://err.example.com  answers 503"
exit "$fails"
