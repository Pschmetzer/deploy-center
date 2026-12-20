#!/bin/bash
# deploys sitemap-check (lib/x-sitemap-check.sh): robots.txt, the sitemap and a sample of its addresses, with a
# stand-in curl, a stand-in project list (all_json) and a fixed now. No real request.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1797120000   # 2026-12-13
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w|-A|--max-time) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
w() { printf '%b' "$2" > "$o"; printf '%s' "$1"; }
case "$u" in
  https://shop.example.com/robots.txt) w 200 'User-agent: *\nAllow: /\nSitemap: https://shop.example.com/sm-index.xml\n' ;;
  https://shop.example.com/sm-index.xml) w 200 '<?xml version="1.0"?><sitemapindex><sitemap><loc>https://shop.example.com/sm-1.xml</loc></sitemap></sitemapindex>' ;;
  https://shop.example.com/sm-1.xml) w 200 '<?xml version="1.0"?>\n<urlset>\n<url><loc>https://shop.example.com/</loc><lastmod>2026-12-01</lastmod></url>\n<url><loc>https://www.shop.example.com/a?x=1&amp;y=2</loc><lastmod>2026-11-01T10:00:00Z</lastmod></url>\n<url><loc>https://shop.example.com/old</loc></url>\n<url><loc>https://other.example.org/x</loc></url>\n</urlset>' ;;
  https://shop.example.com/) printf '200' ;;
  'https://www.shop.example.com/a?x=1&y=2') printf '301' ;;
  https://shop.example.com/old) printf '404' ;;
  https://docs.example.com/robots.txt) w 404 'nope' ;;
  https://docs.example.com/sitemap.xml) w 200 '<urlset><url><loc>https://docs.example.com/</loc><lastmod>2025-01-01</lastmod></url></urlset>' ;;
  https://docs.example.com/) printf '200' ;;
  https://blog.example.com/robots.txt) w 200 'Sitemap: https://blog.example.com/missing.xml' ;;
  https://blog.example.com/missing.xml) w 200 '<!doctype html><html></html>' ;;
  https://bare.example.com/robots.txt) w 200 'User-agent: *' ;;
  https://bare.example.com/sitemap.xml) w 404 'Not found' ;;
  https://gz.example.com/robots.txt) w 200 'User-agent: *' ;;
  https://gz.example.com/sitemap.xml) printf '<urlset><url><loc><![CDATA[https://gz.example.com/p]]></loc></url></urlset>' | gzip -c > "$o"; printf 200 ;;
  https://gz.example.com/p) printf 200 ;;
  *) printf '000'; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    # not printf "{…}" inside "$(…)": bash 3.2 brace-expands the JSON there
    all_json() { local h o=""; for h in shop docs blog bare down; do o="$o,{\"platform\":\"vercel\",\"name\":\"$h\",\"domain\":\"$h.example.com\",\"url\":null}"; done; printf "[%s]" "${o#,}"; }
    json="$1"; shift; x_sitemap_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
st() { jq -c --arg p "vercel:$1" '.sites[] | select(.project == $p) | [.state, .problems, .notes]' <<<"$j"; }
expect "an index followed to its first sitemap" "$(jq -c '.sites[] | select(.project == "vercel:shop") | [.state, .named, .count, .lastmod, .lastmodDays, (.probes | map(.status))]' <<<"$j")" '["ok",true,4,"2026-12-01",12,[200,301,404]]'
expect "a foreign host and a 404 are problems, a redirect a note" "$(st shop)" '["ok",["addresses on another host, e.g. https://other.example.org/x","1 of the first 3 addresses answer 404: https://shop.example.com/old"],["1 address redirects; list the final ones"]]'
expect "the default place, an old lastmod" "$(st docs)" '["ok",[],["newest lastmod is 711 days old"]]'
expect "named but HTML" "$(st blog)" '["broken",["the sitemap named in robots.txt does not load as XML (200): https://blog.example.com/missing.xml"],[]]'
expect "none at all is a note" "$(st bare)" '["none",[],["no sitemap (not in robots.txt, none at /sitemap.xml)"]]'
expect "unreached" "$(st down)" '["unreached",[],[]]'
expect "the foreign address is not asked" "$(grep -c 'other.example.org' "$CURL_LOG")" "0"
expect "totals" "$(jq -c '[.problems, .without, .sites[0].project]' <<<"$j")" '[3,1,"vercel:shop"]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "no sitemap alone: exit 0" "$(run 1 bare docs >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: ok" "$o" "vercel:docs  1 address in https://docs.example.com/sitemap.xml"
has "text: broken" "$o" "vercel:blog  broken: https://blog.example.com/missing.xml"
has "text: none" "$o" "vercel:bare  none"
has "text: advice" "$o" "Regenerate the sitemap"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"gz\",\"domain\":\"gz.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_sitemap_check_main "$@"' _ "$@"
}
expect "a gzipped sitemap with CDATA" "$(run2 1 | jq -c '.sites[0] | [.state, .count, .problems]')" '["ok",1,[]]'
exit "$fails"
