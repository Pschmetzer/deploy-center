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

# --- drop-check changes the protection and the rulesets: only the named check goes, nothing else (stand-in gh keeps every body) ---
rm -f "$tmp/bin/gh"; mkdir -p "$tmp/bin"; : > "$tmp/gh.log"; rm -f "$tmp"/body-*
cat > "$tmp/bin/gh" <<G
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
body() { f="$tmp/body-\$1"; cat > "\$f"; }
case "\$*" in
  *"-X PATCH repos/acme/web/branches/main/protection/required_status_checks"*) [ -f "$tmp/patch-fails" ] && exit 1; body patch ;;
  *"repos/acme/web/branches/main/protection/required_status_checks"*)
    echo '{"strict":true,"checks":[{"context":"ci/test","app_id":1},{"context":"lint","app_id":2}],"contexts":["ci/test","lint"]}' ;;
  *"-X PUT repos/acme/web/rulesets/7"*) body put7 ;;
  *"-X PUT repos/acme/web/rulesets/8"*) body put8 ;;
  *"repos/acme/web/rulesets/7"*) echo '{"rules":[{"type":"deletion"},{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"ci/test"},{"context":"lint"}]}}]}' ;;
  *"repos/acme/web/rulesets/8"*) echo '{"rules":[{"type":"non_fast_forward"},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci/test"}]}}]}' ;;
  *"repos/acme/web/rules/branches/main"*)
    echo '[{"type":"required_status_checks","ruleset_source_type":"Repository","ruleset_id":7,"parameters":{"required_status_checks":[{"context":"ci/test"},{"context":"lint"}]}},
           {"type":"required_status_checks","ruleset_source_type":"Repository","ruleset_id":8,"parameters":{"required_status_checks":[{"context":"ci/test"}]}},
           {"type":"required_status_checks","ruleset_source_type":"Organization","ruleset_source":"acme","ruleset_id":9,"parameters":{"required_status_checks":[{"context":"ci/test"}]}},
           {"type":"required_status_checks","ruleset_source_type":"Repository","ruleset_id":5,"parameters":{"required_status_checks":[{"context":"lint"}]}}]' ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
o="$(PATH="$tmp/bin:$PATH" bash ./deploys prs drop-check acme/web main ci/test --yes 2>&1)"; rc=$?
expect "drop-check: succeeds" "$rc" 0
expect "drop-check: the protection keeps every other check" "$(jq -c '[.checks[].context]' "$tmp/body-patch" 2>&1)" '["lint"]'
expect "drop-check: a ruleset keeps its other check and its other rule" "$(jq -c '[.rules[] | .type, (.parameters.required_status_checks // [] | map(.context))]' "$tmp/body-put7" 2>&1)" '["deletion",[],"required_status_checks",["lint"]]'
expect "drop-check: a ruleset left with no check loses that rule only" "$(jq -c '[.rules[].type]' "$tmp/body-put8" 2>&1)" '["non_fast_forward"]'
expect "drop-check: a ruleset without the check is not written" "$(grep -c 'rulesets/5' "$tmp/gh.log"):$(grep -c -- '-X PUT' "$tmp/gh.log")" "0:2"
has "drop-check: an organization ruleset is named, not changed" "$o" "ruleset of the organization acme"
expect "drop-check: the organization ruleset is never called" "$(grep -c 'rulesets/9' "$tmp/gh.log")" 0
: > "$tmp/gh.log"
PATH="$tmp/bin:$PATH" bash ./deploys prs drop-check acme/web main ci/test >/dev/null 2>&1
expect "drop-check: without --yes no call to GitHub" "$(wc -c < "$tmp/gh.log" | tr -d ' ')" 0
touch "$tmp/patch-fails"
PATH="$tmp/bin:$PATH" bash ./deploys prs drop-check acme/web main ci/test --yes >/dev/null 2>&1; rc=$?
expect "drop-check: a failed PATCH ends with a non-zero exit" "$([ "$rc" -ne 0 ] && echo yes || echo no)" yes
# --- a pass keeps its state in memory: what drop-check took out meanwhile stays out after the pass's next step ---
o="$(CONFIG_DIR="$tmp/cfg" PRS_STATE="$tmp/state.json" bash -c '. ./lib/prsfix.sh
  prs_state() { jq -c . "$PRS_STATE"; }; prs_state_save() { cat > "$PRS_STATE"; }
  echo "{\"deadChecks\":{\"acme/web main\":{},\"acme/api main\":{}}}" > "$PRS_STATE"; PRS_RUN_STATE="$(prs_state)"
  ( PRS_RUN_STATE="$(prs_state)"; prs_put ".deadChecks |= del(.[\"acme/web main\"])" )   # drop-check, another process
  prs_put ".run = {at: 1}"; jq -c ".deadChecks | keys" "$PRS_STATE"')"
expect "dead checks: a running pass does not bring back a dropped one" "$o" '["acme/api main"]'
[ ! -e "$tmp/cfg/locks/prs-state" ]; expect "dead checks: the state lock is given back" "$?" 0
[ "$fails" -eq 0 ] && echo "All dead-check tests passed." || { echo "$fails failed"; exit 1; }
