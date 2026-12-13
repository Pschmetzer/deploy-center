#!/bin/bash
# deploys repo-match (lib/x-repo-match.sh): repos for projects by name, with a stand-in deploys for the repo list.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-}" in
  "tasks repos") echo '["acme/shop","acme/shop-api","me/Blog","me/landing-page","me/notes-app","acme/other"]' ;;
  "list --json") echo '[{"platform":"vercel","name":"shop-web","repo":null},{"platform":"render","name":"api","repo":"acme/shop-api"},{"platform":"vercel","name":"landingpage","repo":""}]' ;;
esac
S
chmod +x "$tmp/self"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_repo_match_main "$@"' _ "$tmp/self" "$@" 2>&1; }
j="$(run 1 shop blog notes zzz)"
expect "exact name first" "$(jq -c '.[0].matches | map(.repo)' <<<"$j")" '["acme/shop","acme/shop-api"]'
expect "exact scores 100" "$(jq -c '.[0].matches[0].score' <<<"$j")" "100"
expect "case does not count" "$(jq -c '.[1].matches[0] | [.repo, .score]' <<<"$j")" '["me/Blog",95]'
expect "a word like app does not count" "$(jq -c '.[2].matches[0] | [.repo, .score]' <<<"$j")" '["me/notes-app",85]'
expect "nothing alike, nothing shown" "$(jq -c '.[3].matches' <<<"$j")" "[]"
expect "punctuation does not count" "$(run 1 landingpage | jq -c '.[0].matches[0] | [.repo, .score]')" '["me/landing-page",95]'
expect "--all: only projects without a repo" "$(run 1 --all | jq -c 'map(.name)')" '["shop-web","landingpage"]'
expect "--all: shop-web finds acme/shop" "$(run 1 --all | jq -r '.[0].matches[0].repo')" "acme/shop"
o="$(run 0 vercel:shop-web)"
has "text: the match" "$o" "acme/shop  (85)"
has "text: the map command for Vercel" "$o" "deploys vercel map shop-web acme/shop"
has "text: no match" "$(run 0 zzz)" "no repo of yours looks like it"
has "no name: usage" "$(run 0)" "Usage: deploys repo-match"
has "a bad name is refused" "$(run 0 'a b')" "letters, digits"
has "more lists it" "$(cli more)" "repo-match"
exit "$fails"
