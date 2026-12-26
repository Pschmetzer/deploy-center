#!/bin/bash
# The notes of deploys team doctor on risky settings (policy_doctor_repo, lib/x-policy.sh). GitHub is a stand-in.
. "$(dirname "$0")/lib.sh"
y="$(date +%Y)"; [ "$(date +%m%d)" -gt 0101 ] || y=$((y - 1))
notes() { # <team file as JSON>: the notes that are about its settings
  ( . lib/x-policy.sh; gh() { return 1; }; policy_doctor_repo acme/shop deploy-center.json "$1" ) \
    | jq -c '[.problems[] | select(test("approval|freeze"))]'
}
expect "no approval anywhere: one note" "$(notes '{"projects":{"shop":{},"docs":{"approvals":0}}}')" '["no project needs an approval (approvals: 0)"]'
expect "one project without, others with" "$(notes '{"approvals":1,"projects":{"shop":{},"docs":{"approvals":0}}}')" \
  '["projects.docs: a production deploy needs no approval (approvals: 0)"]'
expect "no default, one project with: the others are named" "$(notes '{"projects":{"shop":{"approvals":2},"docs":{}}}')" \
  '["projects.docs: a production deploy needs no approval (approvals: 0)"]'
expect "ignored, or approvals by weekday: no note" \
  "$(notes '{"approvals":1,"ignored":["old"],"projects":{"old":{"approvals":0},"a":{"approvals":0,"ignored":true},"b":{"approvals":0,"approvalsByDay":{"fri":1}}}}')" '[]'
expect "a freeze over this year end: no note" "$(notes "{\"approvals\":1,\"freeze\":{\"from\":\"$y-12-22\",\"to\":\"$((y + 1))-01-02\"}}")" '[]'
expect "a quiet day at the year end counts" "$(notes "{\"approvals\":1,\"quietDays\":[\"$y-12-31\"]}")" '[]'
expect "no freeze at all: no note" "$(notes '{"approvals":1}')" '[]'
old="[\"no freeze over the coming year end ($y-12-24 to $((y + 1))-01-01)\"]"
expect "only last year's freeze" "$(notes "{\"approvals\":1,\"freeze\":[{\"from\":\"$((y - 1))-12-22\",\"to\":\"$y-01-02\"}]}")" "$old"
expect "only a summer freeze of a project" "$(notes "{\"approvals\":1,\"projects\":{\"shop\":{\"freeze\":{\"from\":\"$((y + 1))-07-01\",\"to\":\"$((y + 1))-07-10 12:00\"}}}}")" "$old"
