#!/bin/bash
# deploys image-check (lib/x-image-check.sh): the <img> tags of the home pages and what each image weighs, with a
# stand-in curl and a stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w|-A|--max-time) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
page='<html><body>
<img src="/logo.svg" alt="Shop" width="120" height="40">
<img src="hero.jpg" alt="" width="1200" height="600">
<IMG SRC="https://cdn.example.net/big.png" class="x">
<img alt src="/deco.webp">
<img src="/gone.png" alt="Gone" width="1" height="1">
<img src="data:image/gif;base64,R0lGOD" alt="dot">
<img data-src="/lazy.jpg" alt="lazy">
<img src="/logo.svg" alt="Shop again" width="120" height="40">
</body></html>'
case "$u" in
  https://shop.example.com/) printf '%s' "$page" > "$o"; printf '200' ;;
  https://shop.example.com/logo.svg) printf '200 3000 image/svg+xml' ;;
  https://shop.example.com/hero.jpg) printf '200 300000 image/jpeg' ;;
  https://cdn.example.net/big.png) printf '200 900000 image/png' ;;
  https://shop.example.com/deco.webp) printf '200 20000 image/webp' ;;
  https://shop.example.com/gone.png) printf '404 0 text/html' ;;
  https://docs.example.com/) printf '<html><img src="/a.png" alt="A" width="2" height="2"></html>' > "$o"; printf '200' ;;
  https://docs.example.com/a.png) printf '200 500 image/png' ;;
  *) printf '000 0 '; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":null},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_image_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
im() { jq -c --arg s "$1" '[.sites[] | select(.project == "vercel:shop") | .images[] | select(.src == $s)][0] | [.alt, .sized, .status, .problems, .notes]' <<<"$j"; }
expect "the tags with a src, data: kept, data-src skipped" "$(jq -c '[.sites[] | select(.project == "vercel:shop") | .images[].src | .[0:12]]' <<<"$j")" '["/logo.svg","hero.jpg","https://cdn.","/deco.webp","/gone.png","data:image/g","/logo.svg"]'
expect "a good image" "$(im /logo.svg)" '["text",true,200,[],[]]'
expect "a relative big JPEG, decorative" "$(im hero.jpg)" '["empty",true,200,[],["292 KB jpeg; WebP or AVIF is usually far smaller"]]'
expect "no alt, too big, no size" "$(im https://cdn.example.net/big.png)" '["missing",false,200,["no alt attribute","878 KB"],["no width and height"]]'
expect "a bare alt counts as empty" "$(im /deco.webp | jq -c '.[0]')" '"empty"'
expect "a broken image" "$(im /gone.png | jq -c '.[3]')" '["does not load (404)"]'
expect "data: is not fetched" "$(grep -c '^data:' "$CURL_LOG")" "0"
expect "each image fetched once" "$(grep -c '^https://shop.example.com/logo.svg$' "$CURL_LOG")" "1"
expect "order and totals" "$(jq -c '[[.sites[] | [.project, .problems]], .problems, .images]' <<<"$j")" '[[["vercel:shop",3],["netlify:docs",0],["vercel:down",0]],3,8]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "a clean site: exit 0" "$(run 1 docs >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: site" "$o" "vercel:shop  7 images, 3 problems, 4 notes"
has "text: image" "$o" "    https://cdn.example.net/big.png"
has "text: problem" "$o" "PROBLEM  no alt attribute"
has "text: one image" "$o" "netlify:docs  1 image
"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
has "text: advice" "$o" "Give each <img> an alt text"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
