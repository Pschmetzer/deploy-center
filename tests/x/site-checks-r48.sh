#!/bin/bash
# Round 48: the site checks under errexit and pipefail, as `deploys` runs them: a page without a match no longer ends
# the run; header names and directives in any case; assets of every kind of address; plurals. Fakes only.
. "$(dirname "$0")/lib.sh"
set +e
r() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1"'; echo "rc=$?"' 2>&1; }
expect "link-check: a page without links" "$(r 'x="$(lc_links "<p>hi</p>" https://ex.test 0 | wc -l | tr -d " ")"; echo "$x"' | tr '\n' ' ')" "0 rc=0 "
expect "link-check: a sitemap without <loc>" "$(r 'x="$(lc_sitemap "<html>404</html>" https://ex.test)"; echo "[$x]"' | tr '\n' ' ')" "[] rc=0 "
expect "mixed-content: an empty page" "$(r 'x="$(mc_find "")"; echo "[$x]"' | tr '\n' ' ')" "[] rc=0 "
expect "mixed-content: tags without http://" "$(r 'x="$(mc_find "<script src=\"/a.js\"></script>")"; echo "[$x]"' | tr '\n' ' ')" "[] rc=0 "
expect "image-check: a page without <img>" "$(r 'x="$(printf "<div id=app></div>" | img_parse https://ex.test)"; echo "${x:-none}"' | tr '\n' ' ')" "[] rc=0 "
expect "sitemap-check: a 404 page" "$(r 'x="$(printf "<html>not found</html>" | sm_parse)"; jq -c .locs <<<"$x"' | tr '\n' ' ')" "[] rc=0 "
expect "meta-check: a plain text page" "$(r 'x="$(printf "OK" | meta_parse)"; jq -c .title <<<"$x"' | tr '\n' ' ')" "null rc=0 "
h=$'HTTP/2 200\nstrict-transport-security: Max-Age=31536000\ncontent-security-policy: Frame-Ancestors \'none\''
expect "headers-check: Max-Age and Frame-Ancestors" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; hdrc_eval "$1" | jq -c "[.checks.hsts, .checks.frames]"' _ "$h" 2>&1)" "[true,true]"
expect "cache-check: relative and protocol-relative bundles" "$(r 'cc_assets https://ex.test "<script src=\"main.4f.js\"></script><script src=\"//ex.test/b.js\"></script><script src=\"//cdn.test/x.js\"></script>"' | tr '\n' ' ')" "https://ex.test/main.4f.js https://ex.test/b.js rc=0 "
expect "cache-check: no script at all" "$(r 'x="$(cc_assets https://ex.test "<p>hi</p>")"; echo "[$x]"' | tr '\n' ' ')" "[] rc=0 "
# (the JSON and the expected value in variables: bash 3.2 brace-expands {a,b} written inside "$( )")
tls='[{"platform":"vercel","name":"old","url":"https://ex.test","reached":false,"http":"0","h3":false,"tls13":false,"oldTls":true}]'
want='[1,"answers only over TLS 1.0 or 1.1, which browsers dropped in 2020"]'
expect "tls-check: only TLS 1.0/1.1 is a problem" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; tls_from "$1" | jq -c "[.problems, .sites[0].problems[0]]"' _ "$tls" 2>&1)" "$want"
rows='[{"platform":"vercel","name":"a","url":"https://ex.test","status":200,"found":true,"file":{"contacts":["mailto:x@ex.test"],"expires":"2026-12-20T00:00:00Z","policy":null}}]'
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; x="$(stx_from "$1" 1797638400)"; stx_print "$x"' _ "$rows" 2>&1)"
has "security-txt: one contact" "$o" "1 contact,"
exit "$fails"
