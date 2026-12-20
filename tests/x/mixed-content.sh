#!/bin/bash
# deploys mixed-content (lib/x-mixed-content.sh): http:// resources on https pages, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -A|--max-time|-w) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
body() { printf '%s' "$1" > "$o"; printf 200; }
case "$u" in
  https://shop.example.com/) body '<html><head><script src="http://cdn.example.net/old.js"></script><link rel="stylesheet" href="http://cdn.example.net/a.css"><link rel="canonical" href="http://shop.example.com/"><link rel=icon href="http://cdn.example.net/i.png"></head><body style="background:url(http://img.example.net/bg.jpg)"><img src="http://img.example.net/a.png" srcset="http://img.example.net/a2.png 2x, https://ok.example.net/b.png 3x"><img src="data:image/svg+xml;utf8,<svg xmlns=http://www.w3.org/2000/svg></svg>"><a href="http://old.example.org/">link</a><iframe src="http://video.example.net/embed"></iframe><script src="https://ok.example.net/x.js"></script></body></html>' ;;
  https://docs.example.com/) body '<html><img src="/a.png"><script src="https://cdn.example.net/x.js"></script></html>' ;;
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
    json="$1"; shift; x_mixed_content_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "blocked: scripts, styles, frames" "$(jq -c '.sites[0].blocked | map([.kind, .url])' <<<"$j")" '[["script","http://cdn.example.net/old.js"],["style","http://cdn.example.net/a.css"],["style","http://img.example.net/bg.jpg"],["frame","http://video.example.net/embed"]]'
expect "warned: images and the icon; no links, no canonical, no namespace" "$(jq -c '.sites[0].warned | map([.kind, .url])' <<<"$j")" '[["other","http://cdn.example.net/i.png"],["image","http://img.example.net/a.png"],["image","http://img.example.net/a2.png"]]'
expect "an http domain is asked over https" "$(grep -c '^https://docs.example.com/$' "$CURL_LOG")" "1"
expect "order and totals" "$(jq -c '[[.sites[].project], .blocked, .warned]' <<<"$j")" '[["vercel:shop","netlify:docs","vercel:down"],4,3]'
expect "exit 1 when blocked" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: site" "$o" "vercel:shop  4 blocked, 3 warned"
has "text: blocked" "$o" "BLOCKED  script  http://cdn.example.net/old.js"
has "text: none" "$o" "netlify:docs  none"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
expect "a page that does not answer: exit 1" "$(run 1 down >/dev/null; echo $?)" "1"
expect "and counted" "$(run 1 down --exit-zero | jq .unreached)" "1"
: > "$CURL_LOG"; run 1 docs --path /a --path /b >/dev/null
expect "--path asks those pages" "$(tr '\n' ' ' < "$CURL_LOG")" "https://docs.example.com/a https://docs.example.com/b "
expect "--path wants a path" "$(run 1 --path 'a b' >/dev/null 2>&1; echo $?)" "2"
exit "$fails"
