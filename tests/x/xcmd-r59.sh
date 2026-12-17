#!/bin/bash
# Round 59 (docs/IDEEN-59.md): site-check, seo-check, domains-expiry, project-budget, why, deploy-diff and plurals.
# Stand-in functions and files only; no network, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; '"$1" _ "${@:2}"; }

# seo-check: "max-image-preview:none" is no noindex; "none" and "googlebot: noindex" are.
seo() { lib 'jq -n --arg m "$1" "[{platform:\"vercel\",name:\"web\",url:\"https://w\",site:{status:200,robotsHeader:null,robotsMeta:\$m,robots:{status:200,sitemap:true}}}]" > "$2"; seo_from "$(cat "$2")" | jq -r ".sites[0].state"' "$1" "$tmp/seo.json"; }
expect "seo: max-image-preview:none is indexable" "$(seo 'index, follow, max-image-preview:none')" ok
expect "seo: none hides" "$(seo 'none')" hidden
expect "seo: googlebot: noindex hides" "$(seo 'googlebot: noindex')" hidden

# domains-expiry: a cache of the wrong shape is asked again, not a jq crash; an unreadable list is an error.
mkdir -p "$tmp/bin"; printf '#!/bin/bash\necho %s\n' "'{\"events\":[{\"eventAction\":\"expiration\",\"eventDate\":\"2027-01-01T00:00:00Z\"}]}'" > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
printf '{"example.com":"2027-01-01"}' > "$DEPLOYS_CONFIG/rdap-cache.json"
out="$(PATH="$tmp/bin:$PATH" lib 'all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example.com\"}]"; }; json=1; x_domains_expiry_main --exit-zero' 2>&1)"; rc=$?
expect "domains-expiry: a odd cache entry does not crash" "$rc" 0
expect "domains-expiry: and is asked again" "$(jq -r '.domains[0].expires[0:10]' <<<"$out" 2>/dev/null)" "2027-01-01"
out="$(lib 'all_json() { return 1; }; x_domains_expiry_main' 2>&1)"; rc=$?
expect "domains-expiry: an unreadable list is an error" "$rc" 1
has "domains-expiry: and says so" "$out" "Could not read the projects"
# (the JSON in a variable: bash 3.2 brace-expands {a,b} written inside "$( )")
day='{"domains":[{"domain":"a.dev","daysLeft":1,"expires":"2026-12-16","state":"warn","projects":[]}],"problems":1}'
export DAY="$day"
expect "domains-expiry: one day" "$(lib 'dexp_print "$DAY"' | sed -n 2p)" "  a.dev  1 day, until 2026-12-16  RENEW SOON"

# project-budget: a line set as platform:name matches the forecast.
r="$(lib 'pbudget_rows "{\"projects\":{\"vercel:web\":{\"monthlyUsd\":10}}}" "{\"spentUsd\":30,\"projects\":[{\"platform\":\"vercel\",\"name\":\"web\",\"deploys\":1,\"estimateUsd\":30}]}" 80')"
expect "project-budget: vercel:web is web on Vercel" "$(jq -c '.[0] | [.deploys, .warning]' <<<"$r")" '[1,"over"]'
has "project-budget: one deploy" "$(lib 'pbudget_print' <<<"$r")" "1 deploy so far"

# site-check: a sub-check that failed is "could not run", not a crash.
mkdir -p "$tmp/sc"; printf '#!/bin/bash\necho %s\nexit 1\n' "'{\"error\":{\"message\":\"x\",\"code\":1}}'" > "$tmp/sc/self"; chmod +x "$tmp/sc/self"
out="$(SELF="$tmp/sc/self" lib 'SELF="$1"; x_site_check_main' "$tmp/sc/self" 2>&1)"; rc=$?
has "site-check: a failed check could not run" "$out" "DNS             could not run"
expect "site-check: no jq error" "$(grep -c 'jq: error' <<<"$out")" 0

# why: a damaged deploy-at.json is no jq error.
printf '["web"]' > "$DEPLOYS_CONFIG/deploy-at.json"
expect "why: no jq error on a damaged deploy-at.json" "$(cli why web --offline 2>&1 | grep -c 'jq: error')" 0

# deploy-diff: a deploy against itself is a wrong call.
expect "deploy-diff web 1: a wrong call" "$(cli deploy-diff web 1 --offline >/dev/null 2>&1; echo $?)" 2

# Singular texts.
has "now: the real text" "$(grep -c '"Waiting: \\(.waiting.projects) project\\(if' lib/x-now.sh)" 1
has "site-check: 1 domain" "$(lib 'site_check_print "$1"' '{"dns":{"domains":[{"host":"a.dev","state":"ok"}],"problems":0}}' 2>/dev/null)" "1 domain, all point"
has "unreleased: 1 commit" "$(lib 'unrel_print "$1"' '{"repos":[{"repo":"acme/web","ahead":1,"default":"main","release":{"tag":"v1"},"releaseDays":1,"pullRequests":[1],"commits":[]}],"neverReleased":[]}')" "1 commit on main since v1 (1 day ago), 1 pull request"

[ "$fails" -eq 0 ] && echo "All round 59 tests passed." || { echo "$fails failed"; exit 1; }
