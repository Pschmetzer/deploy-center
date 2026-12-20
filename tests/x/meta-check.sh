#!/bin/bash
# deploys meta-check (lib/x-meta-check.sh): title, viewport, canonical and link-preview tags, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -A|--max-time|-w|-r) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
b() { printf '%s' "$1" > "$o"; printf 200; }
case "$u" in
  https://shop.example.com/) b '<!doctype html><HTML lang="de"><head><title> Shop – Example </title><meta name="viewport" content="width=device-width"><meta property="og:image" content="/og.png"><meta property="og:title" content="Shop"><link rel="canonical" href="https://shop.vercel.app/"><meta name=description content=hi></head></html>' ;;
  https://shop.example.com/og.png) printf 404 ;;
  https://docs.example.com/) b '<html><head><meta name="description" content="Docs"><link rel="canonical" href="https://www.docs.example.com/"><meta property="og:image" content="https://img.example.net/docs.png"></head></html>' ;;
  https://img.example.net/docs.png) printf 206 ;;
  https://blog.example.com/) b '<html lang="en"><head><title>Blog</title><meta name="viewport" content="width=device-width"><meta name="description" content="x"><meta property="og:title" content="Blog"><meta property="og:image" content="https://blog.example.com/og.png"></head></html>' ;;
  https://blog.example.com/og.png) printf 200 ;;
  https://apex.example.com/) printf '<html><head><title>A</title><meta property="og:image" content="/o.png"></head></html>' > "$o"; printf '200 https://www.apex.example.com/' ;;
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
    json="$1"; shift; x_meta_check_main "$@"' _ "$@"
}
site() { jq -c --arg p "$1" ".sites[] | select(.project == \$p) | $2" <<<"$j"; }
j="$(run 1)"; rc=$?
expect "the tags read" "$(site vercel:shop '.meta | [.title, .lang, .description, .viewport, .ogTitle]')" '["Shop – Example","de","hi","width=device-width","Shop"]'
expect "shop: canonical elsewhere, og:image broken" "$(site vercel:shop .problems)" '["canonical link to another host: https://shop.vercel.app/","og:image does not load (404): /og.png"]'
expect "a relative og:image is asked on the site" "$(grep -c '^https://shop.example.com/og.png$' "$CURL_LOG")" "1"
expect "docs: no title, no viewport; www twin is the same host" "$(site netlify:docs .problems)" '["no <title>","no viewport meta tag: phones show the desktop layout"]'
expect "docs: notes" "$(site netlify:docs .notes)" '["no lang on <html>","no og:title"]'
expect "a partial answer loads" "$(site netlify:docs .imageStatus)" '"206"'
expect "blog: all fine" "$(site render:blog '[.problems, .notes]')" '[[],[]]'
expect "order and totals" "$(jq -c '[[.sites[].project], .problems]' <<<"$j")" '[["netlify:docs","vercel:shop","render:blog","vercel:down"],4]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: title" "$o" "vercel:shop  Shop – Example"
has "text: no title" "$o" "netlify:docs  (no title)"
has "text: problem" "$o" "PROBLEM  canonical link to another host: https://shop.vercel.app/"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"apex\",\"domain\":\"apex.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_meta_check_main "$@"' _ "$@"
}
run2 1 --exit-zero >/dev/null
expect "og:image against the origin after the redirect" "$(grep -c '^https://www.apex.example.com/o.png$' "$CURL_LOG")" "1"
expect "a page that does not answer: exit 1" "$(run 1 down >/dev/null; echo $?)" "1"
exit "$fails"
