#!/bin/bash
# deploys notfound-check (lib/x-notfound-check.sh): what a made-up path answers, with a stand-in curl and a stand-in
# project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w|-A|--max-time|--max-redirs) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
host="${u#https://}"; host="${host%%/*}"
case "$host" in
  shop.example.com) printf '<html><h1>Not found</h1><a href="/">Home</a></html>' > "$o"; printf '404 0 %s' "$u" ;;
  app.example.com) printf '<html><div id="root"></div></html>' > "$o"; printf '200 0 %s' "$u" ;;
  docs.example.com) printf '<html><a href="/x">x</a></html>' > "$o"; printf '200 1 https://docs.example.com/' ;;
  api.example.com) printf 'Not Found' > "$o"; printf '404 0 %s' "$u" ;;
  broken.example.com) printf '502 0 %s' "$u" ;;
  *) printf '000 0 %s' "$u"; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"app\",\"domain\":\"http://app.example.com\",\"url\":null},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"api\",\"domain\":null,\"url\":\"https://api.example.com/\"},
      {\"platform\":\"render\",\"name\":\"broken\",\"domain\":\"broken.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_notfound_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
st() { jq -c --arg p "$1" '.sites[] | select(.project == $p) | [.state, .status, .problems, .notes]' <<<"$j"; }
expect "a real 404 with a link back" "$(st vercel:shop)" '["ok",404,[],[]]'
expect "a soft 404" "$(st netlify:app)" '["soft",200,["a missing page answers 200: a soft 404"],[]]'
expect "a redirect to the home page" "$(st netlify:docs)" '["soft",200,["a missing page is redirected to https://docs.example.com and answers 200: a soft 404"],[]]'
expect "a bare 404 page" "$(st render:api)" '["ok",404,[],["the 404 page has no link back to the site"]]'
expect "a server error" "$(st render:broken)" '["error",502,["a missing page answers 502, a server error"],[]]'
expect "unreached" "$(st vercel:down)" '["unreached",0,[],[]]'
expect "one made-up path for all, over https" "$(sed 's#^https://[^/]*##' "$CURL_LOG" | sort -u | wc -l | tr -d ' ') $(grep -c '^https://app.example.com/deploys-notfound-check-' "$CURL_LOG")" "1 1"
expect "no double slash" "$(grep -c 'example.com//' "$CURL_LOG")" "0"
expect "order and total" "$(jq -c '[[.sites[] | .project], .problems]' <<<"$j")" '[["netlify:app","netlify:docs","render:broken","render:api","vercel:shop","vercel:down"],3]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "a named project, no problem: exit 0" "$(run 1 shop >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: ok" "$o" "vercel:shop  /deploys-notfound-check-"
has "text: soft" "$o" "200 SOFT 404"
has "text: problem" "$o" "PROBLEM  a missing page answers 502, a server error"
has "text: down" "$o" "vercel:down  https://down.example.com  no answer"
has "text: advice" "$o" "Answer unknown paths with status 404"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
