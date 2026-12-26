#!/bin/bash
# deploys site-check (lib/x-site-check.sh): the four site checks in one run, with a stand-in deploys (SELF).
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
echo "$*" >> "$SELF_LOG"
[ -z "$LIST_LOG" ] || cat "${X_ALL_JSON:-/nonexistent}" >> "$LIST_LOG" 2>&1
case "$1" in
  dns-check) echo '{"domains":[{"host":"moved.example.com","state":"elsewhere"},{"host":"shop.example.com","state":"ok"}],"problems":1}' ;;
  seo-check) echo '{"sites":[{"name":"docs","state":"hidden","hidden":["noindex meta tag"]},{"name":"shop","state":"ok","hidden":[]}],"hidden":1}' ;;
  headers-check) echo '{"sites":[{"name":"shop","grade":"A","state":"ok"},{"name":"docs","grade":"E","state":"ok"}],"weak":0}' ;;
  redirect-check) [ -n "$SC_FAIL" ] && exit 1; echo '{"domains":[{"host":"example.com","state":"ok"}],"problems":0}' ;;
  meta-check) echo '{"sites":[{"project":"vercel:shop","problems":["no <title>"]}],"problems":1,"notes":0}' ;;
  sitemap-check) echo '{"sites":[{"project":"vercel:shop","problems":["addresses on another host, e.g. https://x"]}],"problems":1,"without":0}' ;;
  access-check) echo '{"sites":[{"project":"vercel:shop","problems":["1 link without text"]}],"problems":1}' ;;
  image-check) echo '{"sites":[{"project":"vercel:shop","problems":2}],"problems":2,"images":9}' ;;
  security-txt) echo '{"sites":[{"project":"vercel:shop","problems":[]}],"problems":0,"missing":1}' ;;
  notfound-check) echo '{"sites":[{"project":"netlify:app","problems":["a missing page answers 200: a soft 404"]}],"problems":1}' ;;
  tls-check) echo '{"sites":[{"project":"netlify:docs","problems":["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"]}],"problems":1}' ;;
  compress-check) echo '{"sites":[{"project":"vercel:shop","problems":0}],"problems":0}' ;;
  cache-check) echo '{"sites":[{"project":"vercel:shop","problems":1}],"problems":1}' ;;
  cookie-check) echo '{"sites":[{"project":"vercel:shop","weak":0,"cookies":[]}],"cookies":2,"weak":0}' ;;
  mixed-content) echo '{"sites":[{"project":"vercel:shop","blocked":[{"kind":"script","url":"http://x"}],"warned":[]}],"blocked":1,"warned":0}' ;;
esac
S
chmod +x "$tmp/self"
export SELF_LOG="$tmp/self.log"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_site_check_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1)"; rc=$?
expect "each check's JSON" "$(jq -c '[.dns.problems, .seo.hidden, .headers.weak, .redirects.problems, .mixed.blocked, .cookies.weak, .cache.problems, .compression.problems, .meta.problems, .tls.problems, .notfound.problems, .securitytxt.problems, .images.problems, .sitemap.problems, .a11y.problems]' <<<"$j")" '[1,1,0,0,1,0,1,0,1,1,1,0,2,1,1]'
expect "problems add up" "$(jq .problems <<<"$j")" "11"
expect "nothing failed" "$(jq -c .failed <<<"$j")" "[]"
expect "exit 1 with a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
: > "$SELF_LOG"; run 1 shop --exit-zero >/dev/null
expect "the projects go to the three that take them" "$(sort "$SELF_LOG" | tr '\n' '|')" "access-check shop --json --exit-zero|cache-check shop --json --exit-zero|compress-check shop --json --exit-zero|cookie-check shop --json --exit-zero|dns-check --json --exit-zero|headers-check shop --json --exit-zero|image-check shop --json --exit-zero|meta-check shop --json --exit-zero|mixed-content shop --json --exit-zero|notfound-check shop --json --exit-zero|redirect-check shop --json --exit-zero|security-txt shop --json --exit-zero|seo-check shop --json --exit-zero|sitemap-check shop --json --exit-zero|tls-check shop --json --exit-zero|"
printf '#!/bin/bash\nexit 1\n' > "$tmp/dead"; chmod +x "$tmp/dead"
expect "no check ran: exit 3, not 0" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_site_check_main >/dev/null 2>&1; echo $?' _ "$tmp/dead")" "3"
expect "a check that cannot run is null" "$(SC_FAIL=1 run 1 --exit-zero | jq -c '[.redirects, .failed]')" '[null,["redirect-check"]]'
o="$(run 0 --exit-zero)"
has "text: dns" "$o" "DNS             2 domains, 1 not pointing at their host: moved.example.com"
has "text: seo" "$o" "Search engines  2 sites, 1 HIDDEN: docs (noindex meta tag)"
has "text: headers" "$o" "Headers         shop A, docs E"
has "text: redirects" "$o" "Redirects       1 domain, each leads to one https address"
has "text: meta" "$o" "Head tags       1 to fix: vercel:shop"
has "text: tls" "$o" "TLS             1 accept TLS 1.0 or 1.1: netlify:docs"
has "text: notfound" "$o" "Missing pages   1 do not answer 404: netlify:app"
has "text: security.txt" "$o" "security.txt    valid where there is one; 1 site has none"
has "text: images" "$o" "Images          2 to fix: vercel:shop"
has "text: a11y" "$o" "Accessibility   1 to fix: vercel:shop"
has "text: sitemap" "$o" "Sitemap         1 to fix: vercel:shop"
has "text: compression" "$o" "Compression     text files are sent compressed"
has "text: cache" "$o" "Caching         1 cache too long: vercel:shop"
has "text: cookies" "$o" "Cookies         2 cookies, none weak"
has "text: mixed" "$o" "Mixed content   1 blocked, 0 warned: vercel:shop"
has "text: failed" "$(SC_FAIL=1 run 0 --exit-zero)" "could not run (deploys redirect-check)"
# the projects are read once, by site-check itself, and handed to every check
share() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; all_json() { echo x >> "$COUNT"; echo "[{\"name\":\"shop\"}]"; return "${ALL_RC:-0}"; }; json=1; x_site_check_main --exit-zero >/dev/null 2>&1; echo $?' _ "$tmp/self"; }
: > "$tmp/count"; : > "$tmp/list.log"; COUNT="$tmp/count" LIST_LOG="$tmp/list.log" share >/dev/null
expect "the list is read once" "$(wc -l < "$tmp/count" | tr -d ' ')" "1"
expect "and each of the fifteen checks gets it" "$(grep -c '"name":"shop"' "$tmp/list.log")" "15"
printf '[{"name":"shared"}]\n' > "$tmp/shared"
used() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; all_json() { echo "[\"asked\"]"; }; X_PARTIAL="$1.mark"; x_all_json; echo "rc $?"' _ "$1"; }
expect "a check uses the shared list" "$(X_ALL_JSON="$tmp/shared" used "$tmp/u" | tr '\n' ' ')" '[{"name":"shared"}] rc 0 '
: > "$tmp/shared.partial"
expect "a list read in part stays partial" "$(X_ALL_JSON="$tmp/shared" used "$tmp/u" | tail -n 1)" "rc 1"
expect "and marks the check" "$([ -e "$tmp/u.mark" ] && echo yes)" "yes"
expect "without one the check asks" "$(used "$tmp/u2" | head -n 1)" '["asked"]'
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
# what is new and what is fixed since the last run
last="$DEPLOYS_CONFIG/site-check-last.json"; rm -f "$last"
expect "first run: nothing to compare" "$(run 1 --exit-zero | jq -c '[.since, .new, .fixed]')" '[null,[],[]]'
expect "same again: nothing new, nothing fixed" "$(run 1 --exit-zero | jq -c '[(.since != null), .new, .fixed]')" '[true,[],[]]'
has "text says so" "$(run 0 --exit-zero)" "  New:   nothing"
jq '.bad["meta-check"] = [] | .bad["cookie-check"] = ["vercel:shop"]' "$last" > "$last.t" && mv "$last.t" "$last"
o="$(run 0 --exit-zero)"
has "a finding that was not there is new" "$o" "  New:   meta-check vercel:shop"
has "one that is gone is fixed" "$o" "  Fixed: cookie-check vercel:shop"
jq '.bad["redirect-check"] = ["example.com"]' "$last" > "$last.t" && mv "$last.t" "$last"
expect "a check that did not run fixes nothing" "$(SC_FAIL=1 run 1 --exit-zero | jq -c .fixed)" '[]'
expect "and keeps what was known" "$(jq -c '.bad["redirect-check"]' "$last")" '["example.com"]'
echo '{broken' > "$last"
o="$(run 0 --exit-zero 2>&1)"; has "a damaged file is named" "$o" "damaged JSON"
expect "and left as it is" "$(cat "$last")" "{broken"
rm -f "$last"
exit "$fails"
