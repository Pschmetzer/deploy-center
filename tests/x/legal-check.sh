#!/bin/bash
# deploys legal-check (lib/x-legal-check.sh): imprint, privacy page and trackers, with a stand-in curl and a stand-in
# project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
# With -w: the status (the home page's text into -o). Without: the text, or exit 22 as curl -f does.
o=""; u=""; w=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w) w=1; shift ;; -A|--max-time|--max-filesize|--proto) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
c=200; b=""
case "$u" in
  https://shop.example.com/) b='<script src="https://www.googletagmanager.com/gtm.js"></script><script src="https://connect.facebook.net/x.js"></script>' ;;
  https://shop.example.com/impressum) b=imprint ;;
  https://shop.example.com/privacy) b=privacy ;;
  https://docs.example.com/) b='<p>hello</p>' ;;
  https://docs.example.com/imprint) b=imprint ;;
  # A single-page app: every address is the same shell.
  https://spa.example.com/*) b='<div id="app"></div>' ;;
  # Its own "not found" page with status 200, and a privacy page only the home page links.
  # The reCAPTCHA notice comes first: Google's policy is not this site's page.
  https://soft.example.com/) b='<a href="https://policies.google.com/privacy">g</a> <a href="/info/privacy">p</a>' ;;
  https://policies.google.com/privacy) b=google ;;
  https://soft.example.com/info/privacy) b=privacy ;;
  https://soft.example.com/*) b='not found' ;;
  https://docs.example.com/*|https://shop.example.com/*) c=404 ;;
  *) [ -z "$w" ] || printf 000; exit 6 ;;
esac
if [ -n "$w" ]; then [ -z "$o" ] || printf '%s' "$b" > "$o"; printf '%s' "$c"; else [ "$c" = 200 ] || exit 22; printf '%s' "$b"; fi
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"http://docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_legal_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "pages found" "$(jq -c '[.sites[] | [.project, .imprint, .privacy]]' <<<"$j")" '[["netlify:docs","/imprint",""],["vercel:down","",""],["vercel:shop","/impressum","/privacy"]]'
expect "trackers" "$(jq -c '.sites[] | select(.project == "vercel:shop") | .trackers' <<<"$j")" '["Google Tag Manager","Meta Pixel"]'
expect "a missing privacy page" "$(jq -c '.sites[0].problems' <<<"$j")" '["no privacy page found (tried /datenschutz, /privacy, /privacy-policy, /datenschutzerklaerung)"]'
expect "a site that does not answer has no problems" "$(jq -c '.sites[1].problems' <<<"$j")" '[]'
expect "the total" "$(jq .missing <<<"$j")" "1"
expect "exit 1 when a page is missing" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "the tracker is a note" "$(jq -c '.sites[] | select(.project == "vercel:shop") | .notes' <<<"$j")" '["loads Google Tag Manager, Meta Pixel: check that it waits for consent"]'
o="$(run 0 --exit-zero)"
has "text: shop" "$o" "vercel:shop  imprint /impressum, privacy /privacy"
has "text: problem" "$o" "PROBLEM  no privacy page found"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
j="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"spa\",\"domain\":\"spa.example.com\"},{\"platform\":\"vercel\",\"name\":\"soft\",\"domain\":\"soft.example.com\"}]"; }
  json=1; x_legal_check_main --exit-zero')"
expect "the home page or a not-found page is no legal page; a linked one is" "$(jq -c '[.sites[] | [.project, .imprint, .privacy]] | sort' <<<"$j")" '[["vercel:soft","","/info/privacy"],["vercel:spa","",""]]'
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
