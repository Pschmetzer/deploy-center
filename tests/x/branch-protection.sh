#!/bin/bash
# deploys branch-protection (lib/x-branch-protection.sh): classic protection and rulesets of the default branch, with a
# stand-in gh (it prints what --jq would) and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u=""
for a; do case "$a" in repos/*) u="$a" ;; esac; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop) echo '{"default":"main","private":false}' ;;
  repos/acme/shop/branches/main) echo '{"protected":true,"checks":0}' ;;
  repos/acme/shop/rules/branches/main) echo '[]' ;;
  repos/acme/shop/branches/main/protection) echo '{"pullRequest":true,"statusChecks":true,"forcePush":false,"deletion":false}' ;;
  repos/acme/api) echo '{"default":"trunk","private":true}' ;;
  repos/acme/api/branches/trunk) echo '{"protected":false,"checks":0}' ;;
  repos/acme/api/rules/branches/trunk) echo '[]' ;;
  repos/acme/web) echo '{"default":"release/v2","private":false}' ;;
  repos/acme/web/branches/release%2Fv2) echo '{"protected":false,"checks":0}' ;;
  repos/acme/web/rules/branches/release%2Fv2) echo '["deletion","pull_request"]' ;;
  repos/acme/docs) echo '{"default":"main","private":false}' ;;
  repos/acme/docs/branches/main) echo '{"protected":true,"checks":2}' ;;
  repos/acme/docs/rules/branches/main) echo '[]' ;;
  *) echo '{"message":"Not Found"}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},{\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"netlify\",\"name\":\"web\",\"repo\":\"acme/web\"},{\"platform\":\"vercel\",\"name\":\"docs\",\"repo\":\"acme/docs\"},
      {\"platform\":\"vercel\",\"name\":\"gone\",\"repo\":\"acme/gone\"},{\"platform\":\"vercel\",\"name\":\"local\"}]"; }
    json="$1"; shift; x_branch_protection_main "$@"' _ "$@"
}
repo() { jq -c --arg r "$1" ".repos[] | select(.repo == \$r) | $2" <<<"$j"; }
j="$(run 1)"; rc=$?
expect "order: unprotected, partial, ok" "$(jq -c '[.repos[] | [.repo, .state]]' <<<"$j")" '[["acme/api","unprotected"],["acme/docs","partial"],["acme/web","partial"],["acme/shop","ok"]]'
expect "classic protection read by an admin" "$(repo acme/shop '[.pullRequest, .statusChecks, .forcePushBlocked, .deletionBlocked, .notes]')" '[true,true,true,true,[]]'
expect "a ruleset alone protects" "$(repo acme/web '[.protected, .pullRequest, .statusChecks, .forcePushBlocked, .deletionBlocked]')" '[true,true,false,false,true]'
expect "ruleset notes" "$(repo acme/web .notes)" '["no status check required","force pushes allowed"]'
expect "without admin: unknown, not a guess" "$(repo acme/docs '[.pullRequest, .statusChecks, .notes[0]]')" '[null,true,"pull request rule unknown (only an admin can read it)"]'
expect "without admin: force push and deletion unknown, not blocked" "$(repo acme/docs '[.forcePushBlocked, .deletionBlocked, (.notes | map(select(test("^(force push|deletion) rule unknown"))) | length)]')" '[null,null,2]'
expect "the branch name is encoded" "$(grep -c '^repos/acme/web/rules/branches/release%2Fv2$' "$GH_LOG")" "1"
expect "the classic settings are only read when protected" "$(grep -c 'trunk/protection' "$GH_LOG")" "0"
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["acme/gone"]'
expect "totals" "$(jq -c '[.unprotected, .partial]' <<<"$j")" '[1,2]'
expect "projects per repo" "$(repo acme/api .projects)" '["render:api"]'
expect "exit 1 on an unprotected branch" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: unprotected" "$o" "acme/api  trunk  UNPROTECTED  (render:api)"
has "text: free plan" "$o" "https://github.com/acme/api/settings/branches  (on a free plan, private repos cannot protect branches)"
has "text: ok" "$o" "acme/shop  main  protected: pull request and checks required"
has "text: unreadable" "$o" "Not readable: acme/gone"
: > "$GH_LOG"
j="$(run 1 --repo acme/shop --repo acme/shop)"
expect "--repo, once each" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/shop"]'
run 1 --repo nope >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
# The verdicts the iPhone's BranchProtection.swift is checked with too (ios/Tests/fixtures/branch-protection/cases.json).
. lib/x-branch-protection.sh
bcases=ios/Tests/fixtures/branch-protection/cases.json
expect "fixture: 12 cases" "$(jq length "$bcases")" "12"
while IFS= read -r c; do
  expect "same verdict as the iPhone: $(jq -r .case <<<"$c")" \
    "$(bpr_from "[$(jq -c '.row + {projects: []}' <<<"$c")]" | jq -c '.repos[0] | {state, protected, pullRequest, statusChecks, forcePushBlocked, deletionBlocked, notes}')" \
    "$(jq -c .want <<<"$c")"
done < <(jq -c '.[]' "$bcases")
exit "$fails"
