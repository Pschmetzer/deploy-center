#!/bin/bash
# deploys audit approvals (lib/x-audit.sh, IDEEN-74 197, 198, 229): waits and approvers from made-up journals, no network.
# The app's rule is ios/App/ApprovalStats.swift.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
now="$(date +%s)"
iso() { jq -rn --argjson t "$1" '$t | todate'; }
wait_line() {  # wait_line <seconds ago> <project> <sha>
  jq -nc --arg at "$(iso $((now - $1)))" --arg n "$2" --arg d "Waiting for approval: 0 of 1 for $3 (https://example.test/pr/1)" \
    '{at:$at, platform:"Vercel", name:$n, result:"skipped", seconds:null, detail:$d}' >> "$DEPLOYS_JOURNAL"
}
ok_line() {  # ok_line <seconds ago> <project> <sha> <approver>...
  local ago="$1" p="$2" sha="$3"; shift 3
  jq -nc --argjson at "$((now - ago))" --arg p "$p" --arg sha "$sha" --args \
    '{at:$at, kind:"approved", project:$p, platform:"vercel", sha:$sha, by:"dev-one", need:($ARGS.positional | length), approvals:[$ARGS.positional[] | {user:., via:"review"}]}' "$@" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
}
has "nothing yet" "$(cli audit approvals)" "No approval in the team journal in the last 90 days."
wait_line 7200 shop 3f2a9c1
wait_line 6000 shop 3f2a9c1                                   # asked again: the first one counts
ok_line 5400 shop 3f2a9c1d4e5b6a7 dev-two                     # 30 min after the first ask
wait_line 3000 shop 9b1d2e4
ok_line 2400 shop 9b1d2e4aaaa dev-two dev-three              # 10 min
ok_line 1200 shop 7c4e2a1 dev-three                           # approved before anyone asked: no wait
wait_line 1000 blog 1111111
ok_line 400 blog 1111111 dev-two                              # 10 min
ok_line $((86400 * 100)) shop 0000000 dev-four                # older than 90 days
printf '{"at":%s,"kind":"forced","project":"shop","sha":"5555555","by":"dev-one","need":1,"approvals":[],"reason":"x"}\n' "$((now - 100))" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
j="$(cli audit approvals --json)"
expect "json: approvals in the period" "$(jq .approvals <<<"$j")" "4"
expect "json: per project" "$(jq -c '[.projects[] | [.project, .approvals, .measured, .medianWaitMinutes, .maxWaitMinutes]]' <<<"$j")" '[["blog",1,1,10,10],["shop",3,2,20,30]]'
expect "json: approvers numbered" "$(jq -c '.approvers' <<<"$j")" '[{"login":"approver 1","count":3},{"login":"approver 2","count":2}]'
has "json: no login without --names" "$j" "approver 1"
expect "json: no login without --names (2)" "$(grep -c 'dev-' <<<"$j")" "0"
expect "--names: logins" "$(cli audit approvals --names --json | jq -c '[.approvers[] | [.login, .count]]')" '[["dev-two",3],["dev-three",2]]'
t="$(cli audit approvals)"
has "text: heading" "$t" "Approvals in the last 90 days: 4"
has "text: shop" "$t" "shop: 3 approved, median wait 20 min, longest 30 min (2 measured)"
c="$(cli audit approvals --csv --names)"
expect "csv: header" "$(head -n 1 <<<"$c")" "at,project,sha,by,need,approvers,wait_minutes"
has "csv: a row" "$c" '"shop","9b1d2e4aaaa","dev-one","2","dev-two dev-three","10"'
expect "csv: the one without a wait" "$(grep -c '"7c4e2a1","dev-one","1","dev-three",""' <<<"$c")" "1"
expect "--days 200 counts the old one too" "$(cli audit approvals --days 200 --json | jq .approvals)" "5"
cli audit approvals --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" "2"
cli audit approvals --nope >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" "2"
# A big journal: the texts and the team journal go to jq by file, not as one argument ("Argument list too long", backlog 0232712010).
big="$tmp/big"; mkdir -p "$big"
export DEPLOYS_JOURNAL="$big/journal.jsonl" DEPLOYS_CONFIG="$big/cfg"; mkdir -p "$DEPLOYS_CONFIG"
jq -nc --argjson now "$now" '[range(0; 20000) | {at:($now - 100 - .), platform:"Vercel", name:"shop", result:"ok", seconds:null,
  detail:("a detail text that is long enough to make the whole journal several megabytes " + (. | tostring) + " " + ("x" * 100))}] | .[] ' > "$DEPLOYS_JOURNAL"
jq -nc --argjson now "$now" '[range(0; 20000) | {at:($now - 100 - .), kind:"forced", project:"shop", sha:"5555555", by:"dev-one", need:1, approvals:[], reason:("y" * 100)}] | .[]' > "$DEPLOYS_CONFIG/team-journal.jsonl"
big_list="$(cli audit list --days 3 2>&1)"; big_rc=$?
expect "20000 lines: list works" "$big_rc" "0"
expect "20000 lines: no masking error" "$(grep -c 'could not be masked\|Argument list too long' <<<"$big_list")" "0"
expect "20000 lines: approvals work" "$(cli audit approvals --json 2>&1 | jq .approvals)" "0"
exit "$fails"
