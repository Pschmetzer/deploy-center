#!/bin/bash
# deploys org-hygiene (lib/x-org-hygiene.sh): the score against ios/Tests/fixtures/org-hygiene/cases.json (the cases the
# iPhone's OrgHygiene.swift is checked with too), and what gh reads, with a fake gh: an owner's view, a member's view
# (what only owners may read is not known, not zero), an organization that cannot be read. Made-up names, no network.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/org-hygiene/cases.json
. lib/x-org-hygiene.sh
while IFS=$'\t' read -r name ok_; do expect "score: $name" "$ok_" "true"; done < <(jq -r "$ORG_HYGIENE_JQ"'.[] | [.case,
  ((.org | org_score) as $s | [$s.score, $s.failing, ($s.unknown | sort)] == [.score, .failing, ((.unknown // []) | sort)] | tostring)] | @tsv' "$cases")

mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift ;; -*) ;; *) path="$1" ;; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
people() { jq -nc --argjson n "$1" '[range($n) | {login: "member-\(.)"}]'; }
case "$path" in
  orgs/acme-web) echo '{"login":"acme-web","two_factor_requirement_enabled":false,"default_repository_permission":"write","members_can_create_public_repositories":false}' | answer ;;
  "orgs/acme-web/members?role=admin&per_page=100") people 2 ;;
  "orgs/acme-web/members?per_page=100") people 100; people 20 ;;   # two pages
  "orgs/acme-web/members?filter=2fa_disabled&per_page=100") people 1 ;;
  "orgs/acme-web/outside_collaborators?per_page=100") echo '[]' ;;
  orgs/acme-docs) echo '{"login":"acme-docs"}' | answer ;;
  "orgs/acme-docs/members?role=admin&per_page=100") people 3 ;;
  "orgs/acme-docs/members?per_page=100") people 8 ;;
  orgs/acme-docs/*) echo "gh: Must be an organization owner. (HTTP 403)" >&2; exit 1 ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
j="$(cli org-hygiene --org acme-web --org acme-docs --org acme-gone --json)"
expect "owner's view: the facts" "$(jq -c '.[0].facts | [.twoFactorRequired, .basePermission, .publicReposByMembers, .owners, .members, .without2FA, .outside]' <<<"$j")" '[false,"write",false,2,120,1,0]'
expect "owner's view: false stays false, the score" "$(jq -c '.[0] | [.score, .failing]' <<<"$j")" '[30,["2fa-required","2fa-members","base-permission"]]'
expect "member's view: refused lists are not known, not zero" "$(jq -c '.[1].facts | [.without2FA, .outside, .twoFactorRequired]' <<<"$j")" '[null,null,null]'
expect "member's view: only the owners count is scored" "$(jq -c '.[1] | [.score, (.unknown | length)]' <<<"$j")" '[100,5]'
expect "an organization that cannot be read" "$(jq -r '.[2].error' <<<"$j")" "not readable (no such organization, or no access)"
expect "counts only: no login in the answer" "$(grep -c 'member-' <<<"$j")" "0"
t="$(cli org-hygiene --org acme-web)"
has "text: the score" "$t" "acme-web: score 30"
has "text: a finding" "$t" "FIX 2fa-members     1 member(s) without two-factor sign-in"
has "text: counts only" "$t" "Counts only, no names."
cli org-hygiene --org acme-web --min-score 50 >/dev/null; expect "--min-score: below it exit 1" "$?" "1"
cli org-hygiene --org acme-docs --min-score 50 >/dev/null; expect "--min-score: above it exit 0" "$?" "0"
cli org-hygiene --org 'acme;rm' >/dev/null 2>&1; expect "a bad name: usage error" "$?" "2"
has "listed in more" "$(cli more)" "org-hygiene"
exit "$fails"
