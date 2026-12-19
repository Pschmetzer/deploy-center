#!/bin/bash
# deploys claude-usage (lib/x-claude-usage.sh): tokens per session, project, model and day from made-up transcripts.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
# 2027-01-05 12:00 UTC
export DEPLOYS_CLAUDE_USAGE_NOW=1799150400
p="$DEPLOYS_CLAUDE_PROJECTS"; mkdir -p "$p/-work-shop-web/s1/subagents" "$p/-work-blog"
# line <session> <cwd> <model> <msg id> <time> <in> <out> <cache write> <cache read>
line() { jq -nc --arg s "$1" --arg c "$2" --arg m "$3" --arg id "$4" --arg t "$5" --argjson i "$6" --argjson o "$7" --argjson cw "$8" --argjson cr "$9" \
  '{type:"assistant", sessionId:$s, cwd:$c, timestamp:$t, requestId:("req_" + $id),
    message:{id:$id, model:$m, role:"assistant", content:[{type:"text", text:"secret words"}],
             usage:{input_tokens:$i, output_tokens:$o, cache_creation_input_tokens:$cw, cache_read_input_tokens:$cr}}}'; }
{
  echo '{"type":"user","sessionId":"s1-aaaa","message":{"role":"user","content":"hello"}}'
  # one answer in two lines (streamed): counted once, with the last numbers
  line s1-aaaa /work/shop-web claude-opus-5-5 m1 2027-01-05T09:00:00.000Z 100 10 1000 0
  line s1-aaaa /work/shop-web claude-opus-5-5 m1 2027-01-05T09:00:01.000Z 100 50 1000 0
  line s1-aaaa /work/shop-web claude-opus-5-5 m2 2027-01-05T09:05:00.000Z 200 100 0 10000
  line s1-aaaa /work/shop-web '<synthetic>' m3 2027-01-05T09:06:00.000Z 0 0 0 0
  echo 'not json'
} > "$p/-work-shop-web/s1-aaaa.jsonl"
# a subagent of the same session, on Haiku
line s1-aaaa /work/shop-web claude-haiku-5-5 m4 2027-01-05T09:07:00.000Z 1000 1000 0 0 > "$p/-work-shop-web/s1/subagents/agent-x.jsonl"
# another project, two days ago, and an unknown model
{ line s2-bbbb /work/blog claude-sonnet-5-5 m5 2027-01-03T10:00:00Z 1000000 0 0 0
  line s2-bbbb /work/blog acme-model-1 m6 2027-01-03T10:01:00Z 5 5 0 0; } > "$p/-work-blog/s2-bbbb.jsonl"
touch -t 202701051200 "$p"/*/*.jsonl "$p"/*/*/*/*.jsonl 2>/dev/null || true

j="$(cli claude-usage --today --json)"
expect "today: answers (streamed one once, synthetic out)" "$(jq '.answers' <<<"$j")" 3
expect "today: totals" "$(jq -c '.total | [.in, .out, .cacheWrite, .cacheRead, .tokens]' <<<"$j")" '[1300,1150,1000,10000,13450]'
# opus 5.5: (300*4 + 150*20 + 1000*5 + 10000*0.2)/1e6 = 0.0112; haiku 5.5: (1000*0.1 + 1000*0.5)/1e6 = 0.0006
expect "today: estimated cost" "$(jq '.total.usd' <<<"$j")" 0.01
expect "today: by model" "$(jq -c '[.byModel[] | .model]' <<<"$j")" '["claude-opus-5-5","claude-haiku-5-5"]'
expect "today: one session with its subagent" "$(jq -c '[.sessions[] | [.session, .project, .model, .answers]]' <<<"$j")" '[["s1-aaaa","shop-web","claude-opus-5-5",3]]'
j="$(cli claude-usage --days 7 --json)"
expect "7 days: two projects" "$(jq -c '[.byProject[] | .project]' <<<"$j")" '["blog","shop-web"]'
expect "7 days: by day" "$(jq -c '[.byDay[] | .day]' <<<"$j")" '["2027-01-03","2027-01-05"]'
expect "an unknown model has no price" "$(jq -c '[.priced, (.byModel[] | select(.model == "acme-model-1") | .usd)]' <<<"$j")" '[false,null]'
expect "--project" "$(cli claude-usage --days 7 --project blog --json | jq '.answers')" 2
expect "--session (its start)" "$(cli claude-usage --days 7 --session s2-b --json | jq '.answers')" 2
expect "--top" "$(cli claude-usage --days 7 --top 1 --json | jq '.sessions | length')" 1
# own prices win
echo '{"acme-model":{"in":1000000,"out":0}}' > "$DEPLOYS_CONFIG/claude-prices.json"
expect "claude-prices.json" "$(cli claude-usage --days 7 --project blog --json | jq -c '[.priced, (.byModel[] | select(.model == "acme-model-1") | .usd)]')" '[true,5]'
rm "$DEPLOYS_CONFIG/claude-prices.json"
t="$(cli claude-usage --today)"
has "text: the day's sum" "$t" "Claude Code today: 13.4k tokens"
has "text: the session" "$t" "s1-aaaa"
expect "no text of a message is shown" "$(grep -c 'secret words' <<<"$t$j")" 0
expect "nothing there" "$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli claude-usage --today)" "No Claude Code use today (transcripts in $tmp/none)."
expect "nothing there: JSON" "$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli claude-usage --json | jq -c '[.answers, .total.tokens, .total.usd]')" '[0,0,null]'
cli claude-usage --days 0 >/dev/null 2>&1; expect "--days 0 is a usage error" "$?" 2
cli claude-usage --bogus >/dev/null 2>&1; expect "unknown option" "$?" 2
exit "$fails"
