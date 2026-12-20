#!/bin/bash
# A required check that never runs (GitHub Actions off) is found from a refused merge and shown; removing it is a
# command the user runs. Stand-in gh; nothing on GitHub is read or changed.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  *protection/required_status_checks*--jq*) echo "ci/test" ;;
  *rules/branches/main*--jq*) echo "deploy-center/verify"; echo "lint" ;;
  *check-runs*) echo "lint" ;;
  *statuses*) ;;
esac
G
chmod +x "$tmp/bin/gh"
o="$(PATH="$tmp/bin:$PATH" bash -c '. ./lib/prsfix.sh; prs_dead_checks acme/web main abc')"
expect "dead checks: the required one with no run, not one that ran and not Deploy Center's own" "$o" "ci/test"
o="$(PATH="$tmp/bin:$PATH" bash -c '. ./lib/prsfix.sh; PRS_RUN_STATE="{}"; prs_state_save() { cat > /dev/null; }
  prs_dead_note "{\"repo\":\"acme/web\",\"base\":\"main\",\"headOid\":\"abc\"}" failed "gh pr merge: GraphQL: Base branch policy prohibits the merge"
  jq -c .deadChecks <<<"$PRS_RUN_STATE"
  prs_dead_note "{\"repo\":\"acme/web\",\"base\":\"main\"}" merged ""; jq -c .deadChecks <<<"$PRS_RUN_STATE"')"
expect "dead checks: noted from the refusal, cleared by a merge" "$o" $'{"acme/web main":{"repo":"acme/web","base":"main","checks":["ci/test"]}}\n{}'
has "dead checks: removing one needs --yes" "$(bash ./deploys prs drop-check acme/web main ci/test 2>&1)" "--yes"
[ "$fails" -eq 0 ] && echo "All dead-check tests passed." || { echo "$fails failed"; exit 1; }
