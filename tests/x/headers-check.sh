#!/bin/bash
# deploys headers-check (lib/x-headers-check.sh): security headers of production sites, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
u=""; head=0
for a; do case "$a" in -sSIL) head=1 ;; https://*) u="$a" ;; esac; done
echo "$head $u" >> "$CURL_LOG"
case "$u" in
  https://shop.example.com) printf 'HTTP/2 200\r\nstrict-transport-security: max-age=63072000; includeSubDomains; preload\r\ncontent-security-policy: default-src '"'"'self'"'"'; frame-ancestors '"'"'none'"'"'\r\nx-content-type-options: nosniff\r\nreferrer-policy: strict-origin-when-cross-origin\r\npermissions-policy: camera=()\r\n\r\n' ;;
  https://docs.example.com) printf 'HTTP/2 301\r\nlocation: https://docs.example.com/\r\nx-frame-options: DENY\r\n\r\nHTTP/2 200\r\nStrict-Transport-Security: max-age=86400\r\nServer: nginx/1.25.3\r\nX-Powered-By: Express\r\n\r\n' ;;
  https://api.example.com) if [ "$head" = 1 ]; then printf 'HTTP/1.1 405 Method Not Allowed\r\n\r\n'; else printf 'HTTP/1.1 200 OK\r\nX-Frame-Options: SAMEORIGIN\r\nX-Content-Type-Options: nosniff\r\nStrict-Transport-Security: max-age=31536000\r\n\r\n'; fi ;;
  *) exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"api\",\"domain\":\"api.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_headers_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "worst first; only the last response counts" "$(jq -c '.sites | map([.name, .grade, .state])' <<<"$j")" '[["docs","F","weak"],["api","D","ok"],["shop","A","ok"],["down",null,"down"]]'
expect "a short HSTS does not count" "$(jq -c '.sites[0] | [.hstsMaxAge, (.missing | index("hsts") != null)]' <<<"$j")" '[86400,true]'
expect "a Server header with a version" "$(jq -c '.sites[0].leaks' <<<"$j")" '["nginx/1.25.3"]'
expect "frame-ancestors counts as frame protection" "$(jq -c '.sites[2].missing' <<<"$j")" '[]'
expect "HEAD refused: GET" "$(grep -c '^0 https://api.example.com' "$CURL_LOG")" "1"
expect "weak" "$(jq .weak <<<"$j")" "1"
expect "exit 1 when weak" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "named projects" "$(run 1 shop --exit-zero | jq -c '[.sites[].name]')" '["shop"]'
o="$(run 0 --exit-zero)"
has "text: weak" "$o" "F  netlify:docs  https://docs.example.com  missing: HSTS, Content-Security-Policy, nosniff, frame protection, Referrer-Policy, Permissions-Policy  (names a version: nginx/1.25.3)"
has "text: all" "$o" "A  vercel:shop  https://shop.example.com  all six headers"
has "text: down" "$o" "(no answer)"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
