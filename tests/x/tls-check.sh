#!/bin/bash
# deploys tls-check (lib/x-tls-check.sh): HTTP version, Alt-Svc, TLS 1.3 and old TLS, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
d=/dev/null; u=""; w=""; mode=browser
while [ "$#" -gt 0 ]; do case "$1" in -D) d="$2"; shift ;; -w) w="$2"; shift ;; -o|-A|--max-time|--tls-max) shift ;; --tlsv1.3) mode=tls13 ;; --tlsv1.0) mode=old ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$mode $u" >> "$CURL_LOG"
host="${u#https://}"; host="${host%%/*}"
fail() { printf '000'; [ "$mode" = browser ] && printf ' 0'; exit 35; }
case "$host:$mode" in
  shop.example.com:browser) printf 'HTTP/2 200\r\nalt-svc: h3=":443"; ma=86400\r\n\r\n' > "$d"; printf '200 2' ;;
  shop.example.com:tls13) printf '200' ;;
  shop.example.com:old) fail ;;
  docs.example.com:browser) printf 'HTTP/1.1 301\r\nlocation: /x\r\n\r\n' > "$d"; printf '301 1.1' ;;
  docs.example.com:tls13) fail ;;
  docs.example.com:old) printf '301' ;;
  *) fail ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_tls_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "a modern site" "$(jq -c '.sites[] | select(.project == "vercel:shop") | [.reached, .http, .h3, .tls13, .oldTls, .problems, .notes]' <<<"$j")" '[true,"2",true,true,false,[],[]]'
expect "an old site" "$(jq -c '.sites[] | select(.project == "netlify:docs") | [.http, .h3, .tls13, .oldTls]' <<<"$j")" '["1.1",false,false,true]'
expect "old TLS is a problem" "$(jq -c '.sites[] | select(.project == "netlify:docs") | .problems' <<<"$j")" '["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"]'
expect "no TLS 1.3 and HTTP/1.1 are notes" "$(jq -c '.sites[] | select(.project == "netlify:docs") | .notes | length' <<<"$j")" "2"
expect "no answer over 1.2: asked once more, for TLS 1.0/1.1 only" "$(grep -c 'down.example.com' "$CURL_LOG")" "2"
expect "http:// is asked over https" "$(grep -c '^browser https://docs.example.com/$' "$CURL_LOG")" "1"
expect "order and total" "$(jq -c '[[.sites[] | [.project, (.problems | length)]], .problems]' <<<"$j")" '[[["netlify:docs",1],["vercel:shop",0],["vercel:down",0]],1]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "a named project" "$(run 1 shop | jq -c '[.sites[].project, .problems]')" '["vercel:shop",0]'
expect "no problem: exit 0" "$(run 1 shop >/dev/null; echo $?)" "0"
expect "alt-svc without h3" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; tls_alt_h3 "$(printf "HTTP/2 200\r\nalt-svc: clear\r\n")"')" "false"
o="$(run 0 --exit-zero)"
has "text: modern" "$o" "vercel:shop  HTTP/2 (HTTP/3 offered), TLS 1.3 yes, TLS 1.0/1.1 refused"
has "text: old" "$o" "netlify:docs  HTTP/1.1, TLS 1.3 no, TLS 1.0/1.1 ACCEPTED"
has "text: problem" "$o" "PROBLEM  accepts TLS 1.0 or 1.1"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer over TLS 1.2 or newer"
has "text: advice" "$o" "Set the lowest TLS version to 1.2"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
