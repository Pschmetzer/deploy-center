#!/bin/bash
# deploys deputies (lib/x-deputies.sh): who stands in for an owner while they are away. Local files only, no account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW="wed 10:00 2026-12-16"
cli owners set 'shop-*' team-web >/dev/null; cli owners set api dev-one >/dev/null
expect "no stand-ins yet" "$(cli deputies)" "No stand-ins. Set one: deploys deputies set <owner> <deputy> [--until YYYY-MM-DD]"
expect "set" "$(cli deputies set team-web sam --until 2027-01-03)" "sam stands in for team-web until 2027-01-03."
cli deputies set dev-one dev-two --from 2026-12-20 >/dev/null
expect "list as JSON, with the state today" "$(cli --json deputies | jq -c 'map([.owner, .deputy, .state])')" '[["team-web","sam","now"],["dev-one","dev-two","planned"]]'
has "list as text" "$(cli deputies)" "stands in today"
expect "who: the deputy while the owner is away" "$(cli deputies who shop-web)" "shop-web: team-web, away; ask sam (stands in until 2027-01-03)."
expect "who: a planned stand-in does not count yet" "$(cli deputies who api)" "api: ask dev-one."
expect "who as JSON" "$(cli --json deputies who shop-web | jq -c '[.owner, .deputy, .ask]')" '["team-web","sam","sam"]'
has "who: no owner" "$(cli deputies who blog)" "blog has no owner"
expect "after --until it has ended" "$(DEPLOYS_NOW="mon 09:00 2027-01-04" cli deputies who shop-web)" "shop-web: ask team-web."
has "an ended one says how to remove it" "$(DEPLOYS_NOW="mon 09:00 2027-01-04" cli deputies)" "ended (deploys deputies prune)"
expect "the last day counts" "$(DEPLOYS_NOW="sun 09:00 2027-01-03" cli --json deputies who shop-web | jq -r .ask)" "sam"
cli deputies set team-web team-web >/dev/null 2>&1; expect "no stand-in for oneself: exit 2" "$?" 2
cli deputies set team-web sam --until 2026-02-30 >/dev/null 2>&1; expect "a date that is no day: exit 2" "$?" 2
cli deputies set team-web sam --until 2026-12-01 >/dev/null 2>&1; expect "an end in the past: exit 2" "$?" 2
cli deputies set team-web sam --from 2027-01-05 --until 2027-01-01 >/dev/null 2>&1; expect "until before from: exit 2" "$?" 2
cli deputies remove dev-one >/dev/null; expect "remove" "$(cli --json deputies | jq -c 'map(.owner)')" '["team-web"]'
cli deputies remove dev-one >/dev/null 2>&1; expect "remove one without a stand-in: exit 1" "$?" 1
cli deputies set sam kim --until 2026-12-31 >/dev/null
expect "a stand-in who is away too is named" "$(cli deputies set team-ops sam | tail -1)" "Note: sam is away today too (kim stands in for sam)."
cli deputies remove team-ops >/dev/null
expect "prune: nothing ended yet" "$(cli deputies prune)" "No stand-in has ended."
expect "prune: the ended ones go" "$(DEPLOYS_NOW="mon 09:00 2027-01-04" cli deputies prune)" "Removed the ended stand-ins of: team-web, sam."
expect "prune: the file is empty after" "$(jq -c . "$DEPLOYS_CONFIG/deputies.json")" '{"deputies":{}}'
echo '{"deputies":' > "$DEPLOYS_CONFIG/deputies.json"
cli deputies set x y >/dev/null 2>&1; expect "a damaged file is not written over" "$?:$(cat "$DEPLOYS_CONFIG/deputies.json")" '1:{"deputies":'
# The owner and the stand-in the iPhone's Owners.swift finds for the same files (ios/Tests/fixtures/owners/cases.json).
oc=ios/Tests/fixtures/owners/cases.json
jq '{owners}' "$oc" > "$DEPLOYS_CONFIG/owners.json"; jq '{deputies}' "$oc" > "$DEPLOYS_CONFIG/deputies.json"
expect "fixture: 14 projects" "$(jq '.cases | length' "$oc")" "14"
while IFS= read -r c; do
  expect "same as the iPhone: $(jq -r .case <<<"$c")" \
    "$(DEPLOYS_NOW="fri 10:00 $(jq -r .today "$oc")" cli deputies who "$(jq -r .project <<<"$c")" --json | jq -c '[.owner, .deputy, .until]')" \
    "$(jq -c '[.owner, .deputy, .until]' <<<"$c")"
done < <(jq -c '.cases[]' "$oc")
exit "$fails"
