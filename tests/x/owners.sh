#!/bin/bash
# deploys owners (lib/x-owners.sh) and deploys digest --by-owner.
. "$(dirname "$0")/lib.sh"
printf 'shop\nshop-admin\napi\nblog\n' > "$DEPLOYS_CONFIG/names"
has "no owner yet" "$(cli owners)" "shop"
has "set" "$(cli owners set shop team-web)" "shop: team-web"
cli owners set "vercel:api" team-api >/dev/null
cli owners set "shop-*" "web rota" >/dev/null
expect "stored" "$(jq -c .owners "$DEPLOYS_CONFIG/owners.json")" '{"shop":"team-web","vercel:api":"team-api","shop-*":"web rota"}'
j="$(cli owners --json)"
expect "exact name" "$(jq -r '.[] | select(.name == "shop") | .owner' <<<"$j")" "team-web"
expect "prefix" "$(jq -r '.[] | select(.name == "shop-admin") | .owner' <<<"$j")" "web rota"
expect "no owner" "$(jq -c '.[] | select(.name == "blog") | .owner' <<<"$j")" "null"
has "the platform entry is listed" "$(cli owners)" "vercel:api (entry)"
cli owners set "../x" a >/dev/null 2>&1; expect "a path is no project: exit 2" "$?" "2"
cli owners set shop >/dev/null 2>&1; expect "no owner: exit 2" "$?" "2"
# the digest per owner
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"live","detail":""}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"shop-admin","result":"failed","detail":"build"}\n' "$now"
  printf '{"at":"%s","platform":"Vercel","name":"api","result":"live","detail":""}\n' "$now"
  printf '{"at":"%s","platform":"Render","name":"api","result":"live","detail":""}\n' "$now"
  printf '{"at":"%s","platform":"Render","name":"blog","result":"other","detail":"Started from the terminal"}\n' "$now"
  printf '{"at":"2020-01-01T00:00:00Z","platform":"Vercel","name":"shop","result":"live","detail":""}\n'
} > "$DEPLOYS_JOURNAL"
d="$(cli digest --by-owner --json)"
expect "team-web: shop" "$(jq -c '.byOwner[] | select(.owner == "team-web") | [.deploys, .failures]' <<<"$d")" '[1,0]'
expect "the rota: shop-admin failed" "$(jq -c '.byOwner[] | select(.owner == "web rota") | [.deploys, .failures]' <<<"$d")" '[0,1]'
expect "vercel:api only on Vercel" "$(jq -c '.byOwner[] | select(.owner == "team-api") | .projects' <<<"$d")" '["api"]'
expect "the rest has no owner" "$(jq -c '.byOwner[] | select(.owner == null) | [.deploys, .projects]' <<<"$d")" '[2,["api","blog"]]'
expect "no owner comes last" "$(jq -c '.byOwner[-1].owner' <<<"$d")" "null"
t="$(cli digest --by-owner --days 3)"
has "text" "$t" "team-web: 1 deploy, 0 failed (shop)"
has "text: no owner" "$t" "no owner: 2 deploys"
cli digest --by-owner --format markdown >/dev/null 2>&1; expect "markdown is refused: exit 1" "$?" "1"
has "remove" "$(cli owners remove shop)" "no owner any more"
cli owners remove shop >/dev/null 2>&1; expect "remove twice: exit 1" "$?" "1"
has "listed in more" "$(cli more)" "owners"
exit "$fails"
