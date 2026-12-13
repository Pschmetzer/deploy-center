#!/bin/bash
# deploys compress-check (lib/x-compress-check.sh): Content-Encoding of the home page and its assets, with a stand-in
# curl and a stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
d=/dev/null; o=/dev/null; u=""; w=""; dec=""
while [ "$#" -gt 0 ]; do case "$1" in -D) d="$2"; shift ;; -o) o="$2"; shift ;; -w) w="$2"; shift ;; -A|--max-time|-H) shift ;; --compressed) dec=1 ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u${dec:+ (decoded)}" >> "$CURL_LOG"
# r <encoding> <bytes> [<body>]: headers to -D, the body to -o, the -w fields.
r() { printf 'HTTP/2 200\r\n%s\r\n\r\n' "${1:+content-encoding: $1}" > "$d"; printf '%s' "${3:-}" > "$o"
      case "$w" in *http_code*) printf '200 %s' "$2" ;; *size_download*) printf '%s' "$2" ;; esac; }
page='<html><link rel="stylesheet" href="/a.css"><script src="/app.js"></script><script src="/tiny.js"></script><script src="https://cdn.example.net/x.js"></script></html>'
case "$u" in
  https://shop.example.com/) r br 5000 "$page" ;;
  https://shop.example.com/a.css) r gzip 9000 ;;
  https://shop.example.com/app.js) r "" 48000 ;;
  https://shop.example.com/tiny.js) r "" 300 ;;
  https://docs.example.com/) r "" 20000 '<html></html>' ;;
  *) printf '000 0'; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_compress_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "the page and its same-site assets" "$(jq -c '[(.sites[] | select(.project == "vercel:shop") | .files)[] | [(.url | sub("https://shop.example.com"; "")), .encoding, .bytes]]' <<<"$j")" '[["/","br",5000],["/a.css","gzip",9000],["/app.js","",48000],["/tiny.js","",300]]'
expect "uncompressed and big is a problem, small is fine" "$(jq -c '[(.sites[] | select(.project == "vercel:shop") | .files)[].problems | length]' <<<"$j")" '[0,0,1,0]'
expect "gzip is a note" "$(jq -c '(.sites[] | select(.project == "vercel:shop") | .files)[1].notes' <<<"$j")" '["gzip; brotli is usually 15-20% smaller"]'
expect "the assets come from the decoded page" "$(grep -c '^https://shop.example.com/ (decoded)$' "$CURL_LOG")" "1"
expect "other sites are not asked" "$(grep -c 'cdn.example.net' "$CURL_LOG")" "0"
expect "an uncompressed page" "$(jq -c '.sites[] | select(.project == "netlify:docs") | .files[0].problems' <<<"$j")" '["20000 bytes sent uncompressed"]'
expect "order and total" "$(jq -c '[[.sites[] | [.project, .problems]], .problems]' <<<"$j")" '[[["netlify:docs",1],["vercel:shop",1],["vercel:down",0]],2]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: encodings" "$o" "vercel:shop  1 br, 1 gzip, 2 none"
has "text: problem" "$o" "PROBLEM  48000 bytes sent uncompressed"
has "text: the page" "$o" "/ (the page)  uncompressed"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
