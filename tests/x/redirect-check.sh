#!/bin/bash
# deploys redirect-check (lib/x-redirect-check.sh): http→https and the www/apex twin, with a stand-in curl and a
# stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
u=""; for a; do case "$a" in http://*|https://*) u="$a" ;; esac; done
echo "$u" >> "$CURL_LOG"
case "$u" in
  https://example.com|http://example.com|https://www.example.com|http://www.example.com) printf '200 https://www.example.com/' ;;
  https://split.example.org) printf '200 https://split.example.org/' ;;
  http://split.example.org) printf '200 https://split.example.org/' ;;
  https://www.split.example.org|http://www.split.example.org) printf '200 https://www.split.example.org/' ;;
  https://plain.example.net) printf '200 https://plain.example.net/' ;;
  http://plain.example.net) printf '200 http://plain.example.net/' ;;
  https://www.example.dev|http://www.example.dev) printf '200 https://www.example.dev/' ;;
  *) printf '000'; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"split.example.org\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"api\",\"domain\":\"plain.example.net\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"www\",\"domain\":\"WWW.example.dev\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"plain\",\"domain\":null,\"url\":\"https://plain.vercel.app\"}]"; }
    json="$1"; shift; x_redirect_check_main "$@"' _ "$@"
}
tw() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; rdc_twin "$1"' _ "$1"; }
expect "twin of an apex" "$(tw example.com)" "www.example.com"
expect "twin of www" "$(tw www.example.com)" "example.com"
j="$(run 1)"; rc=$?
expect "problems first" "$(jq -c '.domains | map([.host, .state])' <<<"$j")" '[["plain.example.net","problem"],["split.example.org","problem"],["down.example.com","down"],["example.com","ok"],["www.example.dev","ok"]]'
expect "no https redirect" "$(jq -c '.domains[0].problems' <<<"$j")" '["no https redirect"]'
expect "split" "$(jq -c '.domains[1].problems' <<<"$j")" '["split: https://split.example.org and https://www.split.example.org"]'
expect "one canonical, the twin too" "$(jq -c '.domains[3] | [.canonical, .twinAnswers]' <<<"$j")" '["https://www.example.com",true]'
expect "a twin that does not answer is fine" "$(jq -c '.domains[4] | [.twinAnswers, .problems]' <<<"$j")" '[false,[]]'
expect "problems" "$(jq .problems <<<"$j")" "2"
expect "exit 1 with a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "four addresses per domain" "$(grep -c 'example.com' "$CURL_LOG" | tr -d ' ')" "16"
expect "named projects" "$(run 1 shop --exit-zero | jq -c '[.domains[].host]')" '["example.com"]'
run 1 api-nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
o="$(run 0 --exit-zero)"
has "text: ok" "$o" "example.com  ok → https://www.example.com (www.example.com too)"
has "text: no https" "$o" "plain.example.net  no https redirect"
has "text: changes nothing" "$o" "nothing was changed here"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
