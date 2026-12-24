#!/bin/bash
# deploys control loops / list / alert (lib/x-control.sh): sessions that turn in circles, from made-up transcripts.
# The one live session is a plain `sleep` of this test; nothing of a real Claude Code session is read or touched.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_CLAUDE_PROJECTS="$tmp/projects" DEPLOYS_CONTROL_LOOP_NOW=1799150400   # 2027-01-05 12:00 UTC
p="$DEPLOYS_CLAUDE_PROJECTS/-work-shop"; mkdir -p "$p" "$DEPLOYS_CLAUDE_PROJECTS/-work-blog"
# call <session> <id> <time> <tool> <command>; err <session> <id> <time> <text>
call() { jq -nc --arg s "$1" --arg id "$2" --arg t "$3" --arg n "$4" --arg c "$5" \
  '{type:"assistant", sessionId:$s, cwd:"/work/shop", timestamp:$t, message:{id:("m" + $id), model:"claude-sonnet-5-5",
    content:[{type:"tool_use", id:("tu" + $id), name:$n, input:{command:$c, file_path:$c}}]}}'; }
err() { jq -nc --arg s "$1" --arg id "$2" --arg t "$3" --arg x "$4" \
  '{type:"user", sessionId:$s, cwd:"/work/shop", timestamp:$t, message:{role:"user", content:[{type:"tool_result", tool_use_id:("tu" + $id), is_error:true, content:$x}]}}'; }
# s1: the same test fails three times in five minutes (the numbers differ) → an error loop
{ for i in 1 2 3; do call s1-loop "$i" "2027-01-05T11:5$((i + 3)):00Z" Bash "npm test -- --run $i"; err s1-loop "$i" "2027-01-05T11:5$((i + 3)):30Z" "Error: expected 200 got 50$i in api.test.ts:4$i"; done; } > "$p/s1-loop.jsonl"
# s2: the same call four times → a call loop; reads of one file do not count
{ for i in 1 2 3 4; do call s2-call "$i" "2027-01-05T11:5$i:00Z" Bash "git push origin feature"; call s2-call "r$i" "2027-01-05T11:5$i:10Z" Read /work/shop/a.ts; done; } > "$DEPLOYS_CLAUDE_PROJECTS/-work-blog/s2-call.jsonl"
# s3: the same error three times, but an hour ago → outside the 10 minutes
{ for i in 1 2 3; do err s3-old "$i" "2027-01-05T10:0$i:00Z" "Error: boom"; done; } > "$p/s3-old.jsonl"
# s4: two errors only → none
{ for i in 1 2; do err s4-two "$i" "2027-01-05T11:5$i:00Z" "Error: boom"; done; } > "$p/s4-two.jsonl"

j="$(cli control loops --json)"
expect "loops: two sessions" "$(jq -c '[.[] | [.session, .kind, .count]] | sort' <<<"$j")" '[["s1-loop","error",3],["s2-call","call",4]]'
has "loops: what came again" "$(jq -r '.[] | select(.session == "s2-call") | .what' <<<"$j")" "Bash git push origin feature"
expect "loops: the folder" "$(jq -r '.[] | select(.session == "s1-loop") | .folder' <<<"$j")" "shop"
expect "loops: --min 120 sees the old one" "$(cli control loops --min 120 --json | jq -c '[.[] | .session] | sort')" '["s1-loop","s2-call","s3-old"]'
expect "loops: --n 4 leaves the error loop out" "$(cli control loops --n 4 --json | jq -c '[.[] | .session]')" '["s2-call"]'
expect "loops: DEPLOYS_CONTROL_LOOP_N" "$(DEPLOYS_CONTROL_LOOP_N=2 cli control loops --json | jq -c '[.[] | .session] | sort')" '["s1-loop","s2-call","s4-two"]'
t="$(cli control loops)"
has "loops: text" "$t" "the same error 3x in 10 min"
has "loops: only shown" "$t" "nothing was stopped"
expect "loops: none" "$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli control loops)" "No session turns in circles (the same error or call 3 times within 10 min)."
cli control loops --n 1 >/dev/null 2>&1; expect "loops: --n 1 is refused" "$?" 2
# test, change, test, change, test: the same call three times, but an Edit between each → no loop; without edits it is one
{ for i in 1 2 3; do call s6-edit "t$i" "2027-01-05T11:5$i:00Z" Bash "npm test"; [ "$i" = 3 ] || call s6-edit "e$i" "2027-01-05T11:5$i:30Z" Edit "/work/shop/a.ts"; done; } > "$p/s6-edit.jsonl"
expect "loops: an edit between the calls ends the count" "$(cli control loops --json | jq -c '[.[] | .session] | index("s6-edit")')" null
rm "$p/s6-edit.jsonl"
# a key in an error text is masked
fake="ghp_$(printf 'a%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20)"
{ for i in 1 2 3; do err s5-key "$i" "2027-01-05T11:5$i:00Z" "fatal: auth failed for $fake"; done; } > "$p/s5-key.jsonl"
expect "loops: keys masked" "$(cli control loops --json | grep -c "$fake")" 0
rm "$p/s5-key.jsonl"

# list: a live session (a sleep of this test) whose transcript is s1 gets the mark and the line
sleep 300 & spid=$!
mkdir -p "$DEPLOYS_CONFIG/control/sessions"
jq -nc --argjson pid "$spid" --arg tr "$p/s1-loop.jsonl" '{session:"s1-loop", cwd:"/work/shop", pid:$pid, state:"working", startedAt:1799150000, lastAt:1799150400, transcript:$tr}' > "$DEPLOYS_CONFIG/control/sessions/s1-loop.json"
l="$(cli control list --json)"
expect "list --json: .loop" "$(jq -c '.[0].loop | [.kind, .count]' <<<"$l")" '["error",3]'
has "list: the mark and the line" "$(cli control list)" "in circles: the same error 3x"
cli control list --loops >/dev/null; expect "list --loops: exit 1 while one turns in circles" "$?" 1
# alert: once per loop, through the notify command
export DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notified'"
a="$(cli control alert --json)"
expect "alert: both loops told" "$(jq '.notified | length' <<<"$a")" 2
expect "alert: with the folder" "$(grep -c '^Claude Code session turns in circles in shop: the same error 3x in 10 min' "$tmp/notified")" 1
expect "alert: the same loop only once" "$(cli control alert --json | jq -c .notified)" "[]"
kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
exit "$fails"
