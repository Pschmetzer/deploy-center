#!/bin/bash
# deploys domains-expiry (lib/x-domains-expiry.sh): registration expiry from RDAP, with a stand-in curl and a
# stand-in project list (all_json). Never the real RDAP.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$CURL_LOG"
case "$u" in
  */domain/example.com) echo '{"events":[{"eventAction":"registration","eventDate":"2020-01-01T00:00:00Z"},{"eventAction":"expiration","eventDate":"2026-10-01T00:00:00Z"}]}' ;;
  */domain/example.co.uk) echo '{"events":[{"eventAction":"expiration","eventDate":"2027-09-21T00:00:00.000+00:00"}]}' ;;
  */domain/old-shop.dev) echo '{"events":[{"eventAction":"expiration","eventDate":"2026-09-01T00:00:00Z"}]}' ;;
  *) exit 22 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":\"https://docs.netlify.app\"},
      {\"platform\":\"render\",\"name\":\"uk\",\"domain\":\"www.example.co.uk\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"legacy\",\"domain\":\"old-shop.dev\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"odd\",\"domain\":\"nobody-knows.example\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"plain\",\"domain\":null,\"url\":\"https://plain.vercel.app\"}]"; }
    json="$1"; shift; x_domains_expiry_main "$@"' _ "$@"
}
reg() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; dexp_registered "$1"' _ "$1"; }
expect "registered: two labels" "$(reg Shop.Example.com.)" "example.com"
expect "registered: three under co.uk" "$(reg www.example.co.uk)" "example.co.uk"
expect "registered: already the name" "$(reg example.com)" "example.com"
j="$(run 1)"; rc=$?
expect "soonest first; platform addresses left out" "$(jq -c '.domains | map([.domain, .daysLeft, .state])' <<<"$j")" '[["old-shop.dev",-21,"expired"],["example.com",9,"warn"],["example.co.uk",364,"ok"],["nobody-knows.example",null,"unknown"]]'
expect "one name, every project on it" "$(jq -c '.domains[1].projects' <<<"$j")" '["netlify:docs","vercel:shop"]'
expect "problems" "$(jq .problems <<<"$j")" "2"
expect "exit 1 with a problem" "$rc" "1"
expect "each name asked once" "$(grep -c 'domain/example.com$' "$CURL_LOG")" "1"
: > "$CURL_LOG"; run 1 >/dev/null
expect "answers are kept for a day" "$(grep -c 'example.com$' "$CURL_LOG")" "0"
expect "a name without an answer is asked again" "$(grep -c 'nobody-knows' "$CURL_LOG")" "1"
expect "the cache holds no unanswered name" "$(jq -c 'keys' "$DEPLOYS_CONFIG/rdap-cache.json")" '["example.co.uk","example.com","old-shop.dev"]'
o="$(run 0)"
has "text: ran out" "$o" "old-shop.dev  RAN OUT 21 days ago"
has "text: soon" "$o" "example.com  9 days, until 2026-10-01  RENEW SOON"
has "text: unknown" "$o" "unknown (RDAP did not say)"
has "text: changes nothing" "$o" "nothing was changed here"
expect "--warn 5: example.com is fine" "$(run 1 --warn 5 | jq -r '.domains[1].state')" "ok"
run 0 --warn 0 >/dev/null 2>&1; expect "--warn 0 is refused" "$?" "2"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
run 1 --exit-zero >/dev/null; expect "--exit-zero: 0 all the same" "$?" "0"
has "more lists it" "$(cli more)" "domains-expiry"
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"odd\",\"domain\":\"nobody-knows.example\",\"url\":null},{\"platform\":\"vercel\",\"name\":\"run\",\"domain\":\"x.code.run\",\"url\":null}]"; }
    json="$1"; shift; x_domains_expiry_main "$@"' _ "$@"
}
expect "nothing readable is not an all-clear; .code.run is nobody's domain" "$(run2 1 >/dev/null; echo $?)" "1"
expect "only the custom one" "$(run2 1 | jq -c '[.domains[].domain]')" '["nobody-knows.example"]'
expect "com.ua has two levels" "$(reg www.example.com.ua)" "example.com.ua"
exit "$fails"
