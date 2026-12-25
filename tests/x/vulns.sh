#!/bin/bash
# deploys vulns (lib/x-vulns.sh): open Dependabot alerts per repo, with a stand-in gh and a stand-in project list
# (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop/dependabot/alerts*) cat <<'J'
[{"security_advisory":{"severity":"high","summary":"Prototype pollution"},"security_vulnerability":{"package":{"name":"lodash","ecosystem":"npm"},"first_patched_version":{"identifier":"4.17.21"}},"dependency":{"manifest_path":"package-lock.json"},"created_at":"2026-10-31T10:00:00Z","html_url":"https://github.com/acme/shop/security/dependabot/1"},
 {"security_advisory":{"severity":"moderate","summary":"ReDoS"},"security_vulnerability":{"package":{"name":"semver","ecosystem":"npm"},"first_patched_version":null},"created_at":"2026-11-20T10:00:00Z"},
 {"security_advisory":{"severity":"low","summary":"Small thing"},"security_vulnerability":{"package":{"name":"debug","ecosystem":"npm"},"first_patched_version":{"identifier":"4.3.1"}},"created_at":"2026-11-25T10:00:00Z"}]
J
  ;;
  repos/acme/api/dependabot/alerts*) echo '[{"security_advisory":{"severity":"critical","summary":"RCE"},"security_vulnerability":{"package":{"name":"pillow","ecosystem":"pip"},"first_patched_version":{"identifier":"10.3.0"}},"created_at":"2026-11-29T00:00:00Z"}]' ;;
  repos/acme/clean/dependabot/alerts*) echo '[]' ;;
  *) echo '{"message":"Dependabot alerts are disabled for this repository."}'; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-staging\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"netlify\",\"name\":\"clean\",\"repo\":\"acme/clean\"},
      {\"platform\":\"vercel\",\"name\":\"closed\",\"repo\":\"acme/closed\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_vulns_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "worst first: the critical one leads" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/api","acme/shop"]'
expect "counts per severity; moderate is medium" "$(jq -c '.repos[1].counts' <<<"$j")" '{"critical":0,"high":1,"medium":1,"low":1}'
expect "the projects on one repo" "$(jq -c '.repos[1].projects' <<<"$j")" '["vercel:shop","vercel:shop-staging"]'
expect "alerts worst first, with the fix" "$(jq -c '.repos[1].alerts | map([.severity, .package, .fix])' <<<"$j")" '[["high","lodash","4.17.21"],["medium","semver",null],["low","debug","4.3.1"]]'
expect "oldest open" "$(jq .repos[1].oldestDays <<<"$j")" "29"
expect "all open" "$(jq .open <<<"$j")" "4"
expect "unreadable repos" "$(jq -c .unreadable <<<"$j")" '["acme/closed"]'
expect "a project without a repo is counted" "$(jq .noRepo <<<"$j")" "1"
expect "exit 1 when one is open" "$rc" "1"
expect "each repo read once" "$(grep -c 'acme/shop/' "$GH_LOG")" "1"
expect "--min high" "$(run 1 --min high | jq -c '[.open, [.repos[].counts | .high + .critical]]')" '[2,[1,1]]'
expect "--min critical leaves one repo" "$(run 1 --min critical | jq -c '[.repos[].repo]')" '["acme/api"]'
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0)"
has "text: the repo line" "$o" "acme/shop  1 high, 1 medium, 1 low, oldest 29 days"
has "text: one day" "$o" "acme/api  1 critical, oldest 1 day
"
has "text: a fix" "$o" "high  lodash → 4.17.21  Prototype pollution"
has "text: no fix" "$o" "medium  semver (no fix yet)  ReDoS"
has "text: unreadable" "$o" "Not readable (Dependabot alerts off, or no access): acme/closed"
has "text: changes nothing" "$o" "nothing was changed here"
run 1 --min severe >/dev/null 2>&1; expect "--min with another word" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo '[]'
G
o="$(run 0)"; rc=$?
has "nothing open" "$o" "No open security alert in the projects' repos."
expect "exit 0 when nothing is open" "$rc" "0"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
exit 1
G
o="$(run 0)"; rc=$?
has "nothing readable: said so" "$o" "this is not an all-clear"
expect "nothing readable: exit 1" "$rc" "1"
run 0 --exit-zero >/dev/null; expect "nothing readable with --exit-zero: exit 0" "$?" "0"

# Alerts in CISA's catalog of exploited vulnerabilities come first (stand-in curl, never the real catalog).
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
case "$u" in
  repos/acme/shop/*) echo '[{"security_advisory":{"severity":"critical","cve_id":"CVE-2026-0001"},"security_vulnerability":{"package":{"name":"aaa"}}},
    {"security_advisory":{"severity":"medium","cve_id":"CVE-2026-0002"},"security_vulnerability":{"package":{"name":"zzz"}}}]' ;;
  repos/acme/api/*) echo '[{"security_advisory":{"severity":"critical","cve_id":null},"security_vulnerability":{"package":{"name":"pillow"}}}]' ;;
  *) echo '[]' ;;
esac
G
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
echo "$*" >> "$CURL_LOG"
[ -z "${CURL_DOWN:-}" ] || exit 7
echo '{"vulnerabilities":[{"cveID":"CVE-2026-0002"},{"cveID":"CVE-2020-9999"}]}'
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log"; : > "$CURL_LOG"; rm -f "$DEPLOYS_CONFIG/kev-cache.json"
o="$(CURL_DOWN=1 run 0)"
has "no catalog: said" "$o" "could not be read: the order is by severity only"
j="$(run 1)"
expect "exploited: its repo leads" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/shop","acme/api"]'
expect "exploited: above a critical one" "$(jq -c '.repos[0].alerts | map([.package, .exploited])' <<<"$j")" '[["zzz",true],["aaa",false]]'
expect "exploited: counted; worst stays the severity" "$(jq -c '[.exploited, .repos[0].exploited, .repos[0].worst, .kev.state]' <<<"$j")" '[1,1,"critical","fresh"]'
o="$(run 0)"
has "text: marked" "$o" "medium  BEING EXPLOITED (CVE-2026-0002)  zzz"
has "text: the repo line" "$o" "acme/shop  1 being exploited, 1 critical, 1 medium"
expect "catalog downloaded once that day" "$(grep -c known_exploited "$CURL_LOG")" "2"
o="$(CURL_DOWN=1 DEPLOYS_NOW=1796172800 run 0)"
has "old copy still marks" "$o" "BEING EXPLOITED"
has "old copy: its age is said" "$o" "the copy used is 2 days old"
rm -f "$DEPLOYS_CONFIG/kev-cache.json" "$tmp/bin/curl"

# The counts the iPhone's SupplyChain.count is checked with too (ios/Tests/fixtures/vulns/cases.json).
vcases=ios/Tests/fixtures/vulns/cases.json
expect "fixture: 4 cases" "$(jq length "$vcases")" "4"
while IFS= read -r c; do
  cat > "$tmp/bin/gh" <<G
#!/bin/bash
cat <<'J'
$(jq -c .alerts <<<"$c")
J
G
  got="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; . lib/x-vulns.sh
    a="$(vulns_alerts acme/shop)"; vulns_from "[{\"repo\":\"acme/shop\",\"projects\":[],\"alerts\":$a}]" 1796000000 low' | jq -c '(.repos[0].counts // {critical: 0, high: 0, medium: 0, low: 0})')"
  expect "same counts as the iPhone: $(jq -r .case <<<"$c")" "$got" "$(jq -c .want <<<"$c")"
done < <(jq -c '.[]' "$vcases")
exit "$fails"
