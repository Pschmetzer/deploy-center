#!/bin/bash
# deploys long-sessions (lib/x-long-sessions.sh): sessions too long or with several tasks, from made-up transcripts.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_CLAUDE_PROJECTS="$tmp/projects" DEPLOYS_CLAUDE_USAGE_NOW=1799150400   # 2027-01-05 12:00 UTC
p="$DEPLOYS_CLAUDE_PROJECTS/-work-shop"; mkdir -p "$p"
# user <session> <time> <text> [branch]; ans <session> <id> <time> <context tokens> [branch]
user() { jq -nc --arg s "$1" --arg t "$2" --arg x "$3" --arg b "${4:-feature-a}" '{type:"user", sessionId:$s, cwd:"/work/shop", gitBranch:$b, timestamp:$t, message:{role:"user", content:$x}}'; }
ans() { jq -nc --arg s "$1" --arg id "$2" --arg t "$3" --argjson c "$4" --arg b "${5:-feature-a}" \
  '{type:"assistant", sessionId:$s, cwd:"/work/shop", gitBranch:$b, timestamp:$t, message:{id:$id, model:"claude-sonnet-5-5", usage:{input_tokens:100, cache_read_input_tokens:($c - 100), output_tokens:50}, content:[{type:"text", text:"ok"}]}}'; }
# s1: short and one task → fine
{ user s1 2027-01-05T09:00:00Z "Add the footer"; ans s1 a1 2027-01-05T09:01:00Z 20000; } > "$p/s1.jsonl"
# s2: a context of 250k → too long
{ user s2 2027-01-05T08:00:00Z "Refactor the cart"; ans s2 b1 2027-01-05T08:10:00Z 120000; ans s2 b2 2027-01-05T09:10:00Z 250000; } > "$p/s2.jsonl"
# s3: a second task after a two-hour pause, on another branch, with two pull requests
{ user s3 2027-01-05T07:00:00Z "Fix the login redirect on the account page please"; ans s3 c1 2027-01-05T07:05:00Z 30000
  echo '{"type":"pr-link","sessionId":"s3","prNumber":11,"prRepository":"acme/shop","prUrl":"https://example.invalid/acme/shop/pull/11","timestamp":"2027-01-05T07:06:00Z"}'
  user s3 2027-01-05T09:30:00Z "Now something else: add a CSV export to the orders admin view" feature-b; ans s3 c2 2027-01-05T09:35:00Z 60000 feature-b
  echo '{"type":"pr-link","sessionId":"s3","prNumber":12,"prRepository":"acme/shop","prUrl":"https://example.invalid/acme/shop/pull/12","timestamp":"2027-01-05T09:36:00Z"}'; } > "$p/s3.jsonl"
# s4: compacted twice
{ user s4 2027-01-05T09:00:00Z "Go on"; for i in 1 2; do echo '{"type":"user","sessionId":"s4","isCompactSummary":true,"timestamp":"2027-01-05T09:0'$i':00Z","message":{"role":"user","content":"summary"}}'; done; ans s4 d1 2027-01-05T09:05:00Z 9000; } > "$p/s4.jsonl"

j="$(cli long-sessions --json)"
expect "three too long, the most reasons first" "$(jq -c '[.sessions[] | .session]' <<<"$j")" '["s3","s2","s4"]'
expect "s2: the context" "$(jq -c '.sessions[] | select(.session == "s2") | .reasons' <<<"$j")" '["context 250k tokens (over 200k)"]'
expect "s3: several tasks" "$(jq -c '.sessions[] | select(.session == "s3") | [.tasks, .reasons]' <<<"$j")" '[2,["2 branches","2 pull requests"]]'
expect "s4: compacted" "$(jq -c '.sessions[] | select(.session == "s4") | .reasons' <<<"$j")" '["compacted 2 times"]'
expect "--all lists the short one too" "$(cli long-sessions --all --json | jq -c '[.sessions[] | select(.long | not) | .session]')" '["s1"]'
t="$(cli long-sessions)"
has "text: the advice" "$t" "archive it and start a new session"
has "text: only a hint" "$t" "nothing was archived"
expect "no prompt text" "$(grep -c 'CSV export' <<<"$t$j")" 0
# a pause alone, on one branch and with no pull request, also counts as a new task
{ user s5 2027-01-05T07:00:00Z "Write the onboarding email texts for the new plan"; ans s5 e1 2027-01-05T07:05:00Z 30000
  user s5 2027-01-05T10:00:00Z "Next: the pricing table needs a yearly toggle and new copy"; ans s5 e2 2027-01-05T10:05:00Z 40000; } > "$p/s5.jsonl"
expect "a long prompt after a pause" "$(cli long-sessions --json | jq -c '.sessions[] | select(.session == "s5") | .reasons')" '["1 new task after a pause of 45 min or more"]'
echo '{"contextMax":300000,"prsMax":5,"branchesMax":5,"taskGapMin":600}' > "$DEPLOYS_CONFIG/long-sessions.json"
expect "own limits" "$(cli long-sessions --json | jq -c '[.sessions[] | .session]')" '["s4"]'
has "limits shows them" "$(cli long-sessions limits)" "contextMax: 300000"
rm "$DEPLOYS_CONFIG/long-sessions.json"
expect "nothing there" "$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli long-sessions)" "No Claude Code session of the last 2 days is too long (limits: deploys long-sessions limits)."
cli long-sessions --nope >/dev/null 2>&1; expect "unknown option" "$?" 2
exit "$fails"
