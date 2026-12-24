#!/bin/bash
# deploys page-weight (lib/x-page-weight.sh): bytes a home page ships and its history, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -A|--max-time|-w) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
body() { printf '%s' "$1" > "$o"; printf '%s 200 %s' "${#1}" "$u"; }
size() { [ "$o" = /dev/null ] || head -c "$1" /dev/zero > "$o"; printf '%s 200 %s' "$1" "$u"; }
case "$u" in
  https://shop.example.com/) body '<html><head><link rel="stylesheet" href="/app.css"><link rel=preload href="/font.woff2"><script src="/_next/a.js"></script><script defer src="https://shop.example.com/b.js"></script><script src="https://cdn.other.com/x.js"></script><script src="//shop.example.com/a.js"></script><SCRIPT SRC="rel.js"></SCRIPT></head></html>' ;;
  https://shop.example.com/app.css) size 2048 ;;
  https://shop.example.com/_next/a.js) size "${SHOP_JS:-100000}" ;;
  https://shop.example.com/b.js) size 50000 ;;
  https://shop.example.com/a.js) size 1000 ;;
  https://shop.example.com/rel.js) size 24 ;;
  https://docs.example.com/) body '<html>tiny</html>' ;;
  *) printf 0; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
printf '%s\n' '{"at":"2026-11-29T10:00:00Z","platform":"Vercel","name":"shop","result":"live","commit":"abc123def4567890"}' > "$DEPLOYS_JOURNAL"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_page_weight_main "$@"' _ "$@"
}
assets() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; pw_assets "$1" "$2"' _ "$1" "$2"; }
expect "assets: same site only, no preload, no duplicates" "$(assets '<link rel="stylesheet" href="/a.css"><link rel=preload href="/f.woff2"><script src="/x.js"></script><script src="https://cdn.other.com/y.js"></script><script src="/x.js"></script>' 'https://e.com/' | tr '\t\n' ' |')" "css https://e.com/a.css|js https://e.com/x.js|"
j="$(run 1)"
expect "biggest first" "$(jq -c '[.sites[] | [.project, .total]]' <<<"$j")" "$(printf '[["vercel:shop",%s],["netlify:docs",17],["vercel:down",0]]' "$((323 + 2048 + 100000 + 50000 + 1000 + 24))")"
expect "per kind and files" "$(jq -c '.sites[0] | [.html, .js, .css, .files]' <<<"$j")" '[323,151024,2048,{"js":4,"css":1}]'
expect "the live commit from the journal" "$(jq -r '.sites[0].commit' <<<"$j")" "abc123def456"
expect "the first run has nothing to compare" "$(jq -c '.sites[0] | [.sincePrevious, .sinceFirst]' <<<"$j")" '[null,null]'
expect "the history is kept, not for a site that did not answer" "$(jq -c 'keys' "$DEPLOYS_CONFIG/page-weight.json")" '["netlify:docs","vercel:shop"]'
j="$(SHOP_JS=160000 run 1)"
expect "the next run says how much it grew" "$(jq -c '.sites[0] | [.sincePrevious, .sinceFirst, .previous.total]' <<<"$j")" '[60000,60000,153395]'
o="$(SHOP_JS=160000 run 0 --no-save)"
has "text: a site" "$o" "vercel:shop  208.4 KB  (HTML 0.3 KB, JS 206.1 KB in 4 files, CSS 2 KB in 1 file)  unchanged since the last run, +58.6 KB since the first"
has "text: no answer" "$o" "vercel:down  no answer"
expect "--no-save left two runs" "$(jq '."vercel:shop" | length' "$DEPLOYS_CONFIG/page-weight.json")" "2"
expect "named projects" "$(run 1 docs --no-save | jq -c '[.sites[].project]')" '["netlify:docs"]'
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
