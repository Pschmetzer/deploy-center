#!/bin/bash
# deploys star (lib/x-star.sh): favourites in stars.json; changed, plan and deploy-changed put them first (star_first).
. "$(dirname "$0")/lib.sh"
set +e
has "no stars yet" "$(cli star)" "No stars yet"
expect "no stars, json" "$(cli star --json)" "[]"
has "star two" "$(cli star web vercel:shop)" "Starred: web vercel:shop"
expect "stored" "$(jq -c . "$DEPLOYS_CONFIG/stars.json")" '["vercel:shop","web"]'
cli star web >/dev/null; expect "starring again keeps one" "$(cli star list --json)" '["vercel:shop","web"]'
has "list" "$(cli star list)" "★ web"
cli star 'we b' >/dev/null 2>&1; expect "a bad name is refused" "$?" "2"
cli star --bogus >/dev/null 2>&1; expect "an unknown option is refused" "$?" "2"
cli star --off >/dev/null 2>&1; expect "--off without a project is refused" "$?" "2"
o="$(cli star blog --off 2>&1)"; has "unstarring what was not starred says so" "$o" "blog was not starred"
# star_first: starred first in the order they had, marked; --starred keeps only them
rows='[{"platform":"vercel","name":"api"},{"platform":"render","name":"shop"},{"platform":"vercel","name":"shop"},{"platform":"render","name":"web"},{"platform":"vercel","name":"blog"}]'
sf() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; starred="$1"; star_first <<<"$2"' _ "$1" "$2"; }
expect "starred first, order kept" "$(sf "" "$rows" | jq -c 'map("\(.platform):\(.name)")')" '["vercel:shop","render:web","vercel:api","render:shop","vercel:blog"]'
expect "marked starred" "$(sf "" "$rows" | jq -c 'map(.starred // false)')" '[true,true,false,false,false]'
expect "--starred: only them" "$(sf 1 "$rows" | jq -c 'map(.name)')" '["shop","web"]'
cli star web --off >/dev/null; expect "--off" "$(cli star --json)" '["vercel:shop"]'
cli star --clear >/dev/null; expect "--clear" "$(cli star --json)" "[]"
expect "no stars: rows unchanged" "$(sf "" "$rows" | jq -c 'map(.name)')" '["api","shop","shop","web","blog"]'
expect "no stars and --starred: nothing" "$(sf 1 "$rows")" "[]"
echo '{"broken":' > "$DEPLOYS_CONFIG/stars.json"; expect "a damaged file reads as no stars" "$(cli star --json)" "[]"
o="$(cli star web 2>&1)"; has "and is kept aside when written" "$o" "kept as"; expect "the new star" "$(cli star --json)" '["web"]'
for c in changed plan deploy-changed; do
  has "$c takes --starred" "$(cli $c --starred --bogus 2>&1)" "Unknown option --bogus"
done
has "more lists it" "$(cli more)" "star"
exit "$fails"
