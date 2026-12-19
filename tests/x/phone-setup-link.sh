#!/bin/bash
# deploys phone-setup-link (lib/x-phone-setup-link.sh): every case of ios/Tests/fixtures/setup-link/cases.json (the table
# the iPhone's SetupLink.swift is checked with too), --from-config, and that a link never carries a key.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/setup-link/cases.json
expect "fixture: 4 links to write" "$(jq '.build | length' "$cases")" "4"
expect "fixture: 27 links to read" "$(jq '.parse | length' "$cases")" "27"
while IFS= read -r c; do
  name="$(jq -r .case <<<"$c")"
  args=(); while IFS= read -r a; do args+=("$a"); done < <(jq -r '.args[]' <<<"$c")
  expect "write: $name" "$(cli phone-setup-link "${args[@]}" 2>/dev/null)" "$(jq -r .link <<<"$c")"
  expect "write --json: $name" "$(cli phone-setup-link "${args[@]}" --json | jq -c .fields)" "$(jq -c .fields <<<"$c")"
done < <(jq -c '.build[]' "$cases")
while IFS= read -r c; do
  name="$(jq -r .case <<<"$c")"
  have="$(cli phone-setup-link check "$(jq -r .link <<<"$c")" --json)"
  expect "read: $name" "$(jq -c 'if .ok then {fields} else {refused: .code} end' <<<"$have")" "$(jq -c 'if .fields then {fields} else {refused} end' <<<"$c")"
done < <(jq -c '.parse[]' "$cases")

t="$(cli phone-setup-link check 'deploycenter://setup?v=1&providers=vercel&teamRepo=acme-web%2Fshop')"
has "check: the hosts" "$t" "Hosts:        vercel"
has "check: the repos" "$t" "Team repos:   acme-web/shop"
has "check: no key" "$t" "each person adds their own"
r="$(cli phone-setup-link check 'deploycenter://setup?v=1&providers=vercel&token=x' 2>&1)"; rc=$?
has "check: refused" "$r" "never carries one"
expect "check: refused is exit 1" "$rc" "1"
expect "no provider is refused" "$(cli phone-setup-link --label x >/dev/null 2>&1; echo $?)" "2"
has "an unknown host is refused" "$(cli phone-setup-link --provider netlify 2>&1)" "providers is vercel, render or github"
has "a key as a label is refused" "$(cli phone-setup-link --provider vercel --label ghp_abc 2>&1)" "never carries one"
expect "and nothing is written" "$(cli phone-setup-link --provider vercel --label ghp_abc 2>/dev/null | wc -c | tr -d ' ')" "0"

# --from-config: the providers switched on here (Vercel, Render on by default) and the repos of deploys team.
printf '{"enabled":["vercel","render"]}' > "$DEPLOYS_CONFIG/providers.json"
printf 'acme-web/shop\nacme-web/docs\n' > "$DEPLOYS_CONFIG/team-repos"
expect "--from-config" "$(cli phone-setup-link --from-config --label Ops 2>/dev/null)" "deploycenter://setup?v=1&providers=vercel,render&teamRepo=acme-web%2Fdocs&teamRepo=acme-web%2Fshop&label=Ops"
expect "--from-config and one more host" "$(cli phone-setup-link --from-config --provider github --json | jq -c .fields.providers)" '["vercel","render","github"]'

# Whatever is set in the environment, no link holds it.
l="$(VERCEL_TOKEN=vercel_fake_k3y RENDER_API_KEY=rnd_fake_k3y GITHUB_TOKEN=ghp_fake_k3y cli phone-setup-link --from-config --provider github 2>/dev/null)"
case "$l" in *k3y*|*token*|*Token*) fail "no key in the link" "$l" ;; *) ok "no key in the link" ;; esac
exit "$fails"
