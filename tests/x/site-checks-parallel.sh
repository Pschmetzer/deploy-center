#!/bin/bash
# The site checks ask several sites at once (probe_par), link-check also several links of a site.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
# A curl that answers only once a second request is under way at the same time (or after 5 s, which it notes).
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""; w=0
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w) w=1; shift ;; -A|--max-time|--max-redirs|-D) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
case "$u" in
  */p1|*/p2) kind=link ;;
  https://a.example.com/|https://b.example.com/|https://a.example.com|https://b.example.com) kind=site ;;
  *) kind="" ;;
esac
if [ -n "$kind" ]; then
  : > "$CURL_DIR/$kind.${u//\//_}"
  i=0; while [ "$(ls "$CURL_DIR" | grep -c "^$kind\.")" -lt 2 ]; do i=$((i + 1)); [ "$i" -lt 50 ] || { : > "$CURL_DIR/alone-$kind"; break; }; sleep 0.1; done
fi
case "$u" in https://a.example.com/) printf '<a href="/p1">1</a><a href="/p2">2</a>' > "$o" ;; esac
[ "$w" = 0 ] || printf '200'
C
chmod +x "$tmp/bin/curl"
for c in image_check legal_check seo_check link_check; do
  export CURL_DIR="$tmp/$c"; mkdir -p "$CURL_DIR"
  j="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"a\",\"domain\":\"a.example.com\"},{\"platform\":\"vercel\",\"name\":\"b\",\"domain\":\"b.example.com\"}]"; }
    json=1; x_'"$c"'_main --exit-zero')"
  expect "$c: both sites reported" "$(jq -c '[.sites[] | (.project // .name)] | length' <<<"$j")" "2"
  expect "$c: the sites are asked at the same time" "$([ -e "$CURL_DIR/alone-site" ] && echo one-by-one || echo parallel)" "parallel"
done
expect "link_check: the links of a site are asked at the same time" "$([ -e "$tmp/link_check/alone-link" ] && echo one-by-one || echo parallel)" "parallel"
exit "$fails"
