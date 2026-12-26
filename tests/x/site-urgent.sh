#!/bin/bash
# deploys check <url|project> (lib/x-site-check.sh): the site checks as one list by urgency, with a stand-in deploys.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
echo "$*" >> "$SELF_LOG"
cat <<'J'
{"dns":{"domains":[{"host":"shop.example.com","projects":["vercel:shop"],"state":"elsewhere"},{"host":"other.example.com","projects":["vercel:other"],"state":"none"}],"problems":2},
 "seo":{"sites":[{"name":"shop","platform":"vercel","state":"hidden","hidden":["noindex meta tag"]}]},
 "headers":{"sites":[{"name":"shop","platform":"vercel","grade":"E","state":"weak"}]},
 "meta":{"sites":[{"project":"vercel:shop","problems":["no <title>"]}]},
 "tls":{"sites":[{"project":"vercel:shop","problems":[]}]},
 "problems":5,"failed":["redirect-check"]}
J
S
chmod +x "$tmp/self"
export SELF_LOG="$tmp/self.log"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"url\":\"https://shop.vercel.app\",\"domain\":\"shop.example.com\"}]"; }; json="$1"; shift; x_check_target_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 https://shop.example.com/cart)"; rc=$?
expect "a URL names its project" "$(head -n 1 "$SELF_LOG")" "site-check vercel:shop --json --exit-zero"
expect "the most urgent first, other projects left out" "$(jq -c '[.findings[] | [.urgency, .check]]' <<<"$j")" '[[1,"dns-check"],[1,"seo-check"],[2,"headers-check"],[3,"meta-check"]]'
expect "exit 1 with a finding" "$rc" "1"
expect "security only" "$(run 1 shop --sicherheit --exit-zero | jq -c '[[.findings[].check], .failed]')" '[["dns-check","headers-check"],["redirect-check"]]'
o="$(run 0 shop --seo --exit-zero)"
has "text: now" "$o" "now    vercel:shop  seo-check: hidden from search engines: noindex meta tag"
has "text: failed" "$o" "could not run: deploys redirect-check"
expect "an address nobody serves" "$(run 0 https://nobody.example.org >/dev/null 2>&1; echo $?)" "1"
expect "the command reaches it" "$(DEPLOYS_LIB='' ./deploys check --help 2>/dev/null | grep -c 'deploys check <url|project>')" "1"
exit "$fails"
