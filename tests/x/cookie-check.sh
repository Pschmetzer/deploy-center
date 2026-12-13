#!/bin/bash
# deploys cookie-check (lib/x-cookie-check.sh): the flags of Set-Cookie headers, with a stand-in curl and a stand-in
# project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
d=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -D) d="$2"; shift ;; -o|-A|--max-time|-w) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
case "$u" in
  https://shop.example.com/) printf 'HTTP/2 301\r\nlocation: https://www.shop.example.com/\r\nset-cookie: region=eu; Path=/\r\n\r\nHTTP/2 200\r\nSet-Cookie: session_id=SECRETVALUE123; Path=/; Secure; SameSite=Lax\r\nset-cookie: consent=yes; Secure; SameSite=Lax\r\nSet-Cookie: auth_token=abc; Secure; HttpOnly; SameSite=Strict\r\nset-cookie: track=1; SameSite=None\r\nset-cookie: region=us; Path=/; Secure; HttpOnly\r\n\r\n' > "$d"; printf 200 ;;
  https://docs.example.com/) printf 'HTTP/2 200\r\ncontent-type: text/html\r\n\r\n' > "$d"; printf 200 ;;
  *) printf 000; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_cookie_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "the cookies, weak first" "$(jq -c '[.sites[0].cookies[] | [.name, .state]]' <<<"$j")" '[["session_id","weak"],["track","weak"],["auth_token","ok"],["consent","ok"],["region","ok"]]'
expect "a session cookie without HttpOnly" "$(jq -c '.sites[0].cookies[0].problems' <<<"$j")" '["session cookie readable by scripts (no HttpOnly)"]'
expect "SameSite=None without Secure" "$(jq -c '.sites[0].cookies[1].problems' <<<"$j")" '["not Secure","SameSite=None without Secure is refused by browsers"]'
expect "notes only for a consent cookie" "$(jq -c '.sites[0].cookies[3] | [.problems, .notes]' <<<"$j")" '[[],["readable by scripts"]]'
expect "the last header of a name wins" "$(jq -c '.sites[0].cookies[4] | [.secure, .httpOnly, .sameSite, .notes]' <<<"$j")" '[true,true,"",["no SameSite (browsers use Lax)"]]'
expect "no value is kept" "$(grep -c SECRETVALUE <<<"$j")" "0"
expect "an http domain is asked over https" "$(grep -c '^https://docs.example.com/$' "$CURL_LOG")" "1"
expect "order and totals" "$(jq -c '[[.sites[].project], .cookies, .weak]' <<<"$j")" '[["vercel:shop","netlify:docs","vercel:down"],5,2]'
expect "exit 1 when weak" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: site" "$o" "vercel:shop  5 cookies, 2 weak"
has "text: weak" "$o" "WEAK  session_id  Secure SameSite=lax  (session cookie readable by scripts (no HttpOnly))"
has "text: none" "$o" "netlify:docs  sets no cookie on the home page"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
expect "text: no value" "$(grep -c SECRETVALUE <<<"$o")" "0"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
