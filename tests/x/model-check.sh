#!/bin/bash
# deploys model-check (lib/x-model-check.sh): sessions whose model does not fit the task, from made-up transcripts.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_CLAUDE_PROJECTS="$tmp/projects" DEPLOYS_CLAUDE_USAGE_NOW=1799150400   # 2027-01-05 12:00 UTC
p="$DEPLOYS_CLAUDE_PROJECTS/-work-shop"; mkdir -p "$p/s9/subagents"
user() { jq -nc --arg s "$1" --arg t "$2" --arg x "$3" '{type:"user", sessionId:$s, cwd:"/work/shop", timestamp:$t, message:{role:"user", content:$x}}'; }
# ans <session> <model> <id> <time> [tool name] [file]: one answer, with one tool call when a tool is named
ans() { jq -nc --arg s "$1" --arg m "$2" --arg id "$3" --arg t "$4" --arg tool "${5:-}" --arg f "${6:-}" \
  '{type:"assistant", sessionId:$s, cwd:"/work/shop", timestamp:$t,
    message:{id:$id, model:$m, usage:{input_tokens:10, output_tokens:5},
      content:(if $tool == "" then [{type:"text", text:"ok"}] else [{type:"tool_use", id:("tu_" + $id), name:$tool, input:{file_path:$f}}] end)}}'; }
err() { jq -nc --arg s "$1" --arg id "$2" '{type:"user", sessionId:$s, timestamp:"2027-01-05T10:00:00Z", message:{role:"user", content:[{type:"tool_result", tool_use_id:("tu_" + $id), is_error:true, content:"boom"}]}}'; }
# s1: Opus to look something up → hint: haiku
{ user s1 2027-01-05T09:00:00Z "Look up which version of node we pin"; ans s1 claude-opus-5-5 a1 2027-01-05T09:00:05Z Read /work/shop/package.json; ans s1 claude-opus-5-5 a2 2027-01-05T09:00:09Z; } > "$p/s1.jsonl"
# s2: Haiku editing ten files → hint: sonnet
{ user s2 2027-01-05T09:00:00Z "Add the billing page"; for i in 1 2 3 4 5 6 7 8 9 10; do ans s2 claude-haiku-5-5 "b$i" "2027-01-05T09:0$((i % 10)):00Z" Edit "/work/shop/f$i.ts"; done; } > "$p/s2.jsonl"
# s3: Opus on an architecture task → fits
{ user s3 2027-01-05T09:00:00Z "Plan the architecture of the sync"; ans s3 claude-opus-5-5 c1 2027-01-05T09:01:00Z; } > "$p/s3.jsonl"
# s4: Sonnet, a normal implementation with three files → fits
{ user s4 2027-01-05T09:00:00Z "Add a dark mode toggle"; for i in 1 2 3; do ans s4 claude-sonnet-5-5 "d$i" 2027-01-05T09:0$i:00Z Edit "/work/shop/g$i.ts"; done; } > "$p/s4.jsonl"
# s5: Sonnet with six failed tool calls → info: opus
{ user s5 2027-01-05T09:00:00Z "Make the tests pass"; for i in 1 2 3 4 5 6; do ans s5 claude-sonnet-5-5 "e$i" 2027-01-05T09:0$i:00Z Bash; err s5 "e$i"; done; } > "$p/s5.jsonl"
# s6: yesterday → not in today's list
{ user s6 2027-01-04T09:00:00Z "Look up the status"; ans s6 claude-opus-5-5 f1 2027-01-04T09:00:05Z; } > "$p/s6.jsonl"
# a subagent on Haiku is never judged
{ user s9 2027-01-05T09:00:00Z "look up"; ans s9 claude-haiku-5-5 g1 2027-01-05T09:00:05Z Edit /x; } > "$p/s9/subagents/agent-1.jsonl"

j="$(cli model-check --json)"
expect "hints and notes, ordered" "$(jq -c '[.sessions[] | [.session, .verdict, .suggest, .size]]' <<<"$j")" '[["s1","hint","haiku","small"],["s2","hint","sonnet","large"],["s5","info","opus","hard"]]'
expect "two hints" "$(jq '.hints' <<<"$j")" 2
has "why: the word" "$(jq -r '.sessions[0].why' <<<"$j")" 'the task names "look up"'
expect "no prompt text in the JSON" "$(grep -c 'node we pin' <<<"$j")" 0
expect "--all: every session today" "$(cli model-check --all --json | jq -c '[.sessions[] | .session] | sort')" '["s1","s2","s3","s4","s5"]'
expect "--days 2 sees yesterday" "$(cli model-check --days 2 --json | jq -c '[.sessions[] | .session] | sort')" '["s1","s2","s5","s6"]'
t="$(cli model-check)"
has "text: the suggestion" "$t" "use haiku"
has "text: only a hint" "$t" "nothing was switched"
# own rule: Opus is fine for small work too, and "pin" is a hard word
echo '{"small":"opus","hardWords":["pin"]}' > "$DEPLOYS_CONFIG/model-rule.json"
expect "model-rule.json" "$(cli model-check --json | jq -c '[.sessions[] | [.session, .size]]')" '[["s2","large"],["s5","hard"]]'
has "rule shows own keys" "$(cli model-check rule)" "hardWords: pin"
echo 'nope' > "$DEPLOYS_CONFIG/model-rule.json"
has "a broken rule is said, defaults apply" "$(cli model-check 2>&1)" "could not be read"
rm "$DEPLOYS_CONFIG/model-rule.json"
expect "nothing there" "$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli model-check)" "Every Claude Code session today fits its model (rule: deploys model-check rule)."
cli model-check --bogus >/dev/null 2>&1; expect "unknown option" "$?" 2
exit "$fails"
