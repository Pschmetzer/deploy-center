#!/bin/bash
# deploys site-check (lib/x-site-check.sh): the four site checks in one run, with a stand-in deploys (SELF).
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
echo "$*" >> "$SELF_LOG"
case "$1" in
  dns-check) echo '{"domains":[{"host":"moved.example.com","state":"elsewhere"},{"host":"shop.example.com","state":"ok"}],"problems":1}' ;;
  seo-check) echo '{"sites":[{"name":"docs","state":"hidden","hidden":["noindex meta tag"]},{"name":"shop","state":"ok","hidden":[]}],"hidden":1}' ;;
  headers-check) echo '{"sites":[{"name":"shop","grade":"A","state":"ok"},{"name":"docs","grade":"E","state":"ok"}],"weak":0}' ;;
  redirect-check) [ -n "$SC_FAIL" ] && exit 1; echo '{"domains":[{"host":"example.com","state":"ok"}],"problems":0}' ;;
esac
S
chmod +x "$tmp/self"
export SELF_LOG="$tmp/self.log"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_site_check_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1)"; rc=$?
expect "each check's JSON" "$(jq -c '[.dns.problems, .seo.hidden, .headers.weak, .redirects.problems]' <<<"$j")" '[1,1,0,0]'
expect "problems add up" "$(jq .problems <<<"$j")" "2"
expect "nothing failed" "$(jq -c .failed <<<"$j")" "[]"
expect "exit 1 with a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
: > "$SELF_LOG"; run 1 shop --exit-zero >/dev/null
expect "the projects go to the three that take them" "$(sort "$SELF_LOG" | tr '\n' '|')" "dns-check --json --exit-zero|headers-check shop --json --exit-zero|redirect-check shop --json --exit-zero|seo-check shop --json --exit-zero|"
expect "a check that cannot run is null" "$(SC_FAIL=1 run 1 --exit-zero | jq -c '[.redirects, .failed]')" '[null,["redirect-check"]]'
o="$(run 0 --exit-zero)"
has "text: dns" "$o" "DNS             2 domains, 1 not pointing at their host: moved.example.com"
has "text: seo" "$o" "Search engines  2 sites, 1 HIDDEN: docs (noindex meta tag)"
has "text: headers" "$o" "Headers         shop A, docs E"
has "text: redirects" "$o" "Redirects       1 domains, each leads to one https address"
has "text: failed" "$(SC_FAIL=1 run 0 --exit-zero)" "could not run (deploys redirect-check)"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
