#!/bin/bash
# deploys claude-report (lib/x-claude-report.sh): one day of Claude Code, from made-up transcripts, a made-up journal
# and a fake gh.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_CLAUDE_PROJECTS="$tmp/projects" DEPLOYS_CLAUDE_USAGE_NOW=1799150400   # 2027-01-05 12:00 UTC
export DEPLOYS_NOTIFY=0
p="$DEPLOYS_CLAUDE_PROJECTS/-work-shop"; mkdir -p "$p"
# user <session> <time> <text>; ans <session> <id> <time> <model> <out> [<tool name>]
user() { jq -nc --arg s "$1" --arg t "$2" --arg x "$3" '{type:"user", sessionId:$s, cwd:"/work/shop", gitBranch:"main", timestamp:$t, message:{role:"user", content:$x}}'; }
ans() { jq -nc --arg s "$1" --arg id "$2" --arg t "$3" --arg m "$4" --argjson o "$5" --arg tool "${6:-}" \
  '{type:"assistant", sessionId:$s, cwd:"/work/shop", gitBranch:"main", timestamp:$t, requestId:("r" + $id),
    message:{id:$id, model:$m, usage:{input_tokens:1000, output_tokens:$o, cache_creation_input_tokens:0, cache_read_input_tokens:0},
             content:(if $tool == "" then [{type:"text", text:"ok"}] else [{type:"tool_use", id:("t" + $id), name:$tool, input:{file_path:("/work/shop/" + $id)}}] end)}}'; }
pr() { jq -nc --arg s "$1" --argjson n "$2" --arg t "$3" '{type:"pr-link", sessionId:$s, prNumber:$n, prRepository:"acme/shop", prUrl:"https://example.invalid/pr", timestamp:$t}'; }
# s1 (today): Opus for a small lookup, waits 30 min for you, links PR 7
{ user s1-opus 2027-01-05T08:00:00Z "what is the status of the build"; ans s1-opus a1 2027-01-05T08:01:00Z claude-opus-5-5 2000
  user s1-opus 2027-01-05T08:31:00Z "and the second one?"; ans s1-opus a2 2027-01-05T08:32:00Z claude-opus-5-5 1000
  pr s1-opus 7 2027-01-05T08:33:00Z; } > "$p/s1.jsonl"
# s2 (today): Sonnet, edits a file, links PR 8; a night away (10 h) counts only 4 h
{ user s2-sonn 2027-01-04T22:00:00Z "Add the footer"; ans s2-sonn b1 2027-01-04T22:01:00Z claude-sonnet-5-5 500 Edit
  user s2-sonn 2027-01-05T08:01:00Z "Now the header"; ans s2-sonn b2 2027-01-05T08:05:00Z claude-sonnet-5-5 500 Edit
  pr s2-sonn 8 2027-01-05T08:06:00Z; } > "$p/s2.jsonl"
# s3 (yesterday only)
{ user s3-yest 2027-01-04T10:00:00Z "Fix the cart"; ans s3-yest c1 2027-01-04T10:05:00Z claude-sonnet-5-5 300 Edit; } > "$p/s3.jsonl"
touch -t 202701051200 "$p"/*.jsonl
{ echo '{"at":"2027-01-05T07:00:00Z","platform":"vercel","name":"shop","result":"failed","detail":"Build failed"}'
  echo '{"at":"2027-01-04T07:00:00Z","platform":"vercel","name":"blog","result":"failed","detail":"old"}'
  echo '{"at":"2027-01-05T07:30:00Z","platform":"vercel","name":"shop","result":"live","detail":"ok"}'; } > "$DEPLOYS_JOURNAL"
# a fake gh: PR 7 merged, PR 8 open; every call is written down
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<EOF
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in *pulls/7*) echo "2027-01-05T09:00:00Z" ;; *) echo "" ;; esac
EOF
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

j="$(cli claude-report --json)"
expect "today: two sessions" "$(jq '.sessions' <<<"$j")" 2
expect "today: tokens (s2 only its answer of today)" "$(jq '.tokens' <<<"$j")" 6500
has "today: a cost estimate" "$(jq '.usd' <<<"$j")" "0."
expect "PRs: two linked, one merged" "$(jq -c '[.prs.linked, .prs.merged, [.prs.list[] | [.number, .merged]]]' <<<"$j")" '[2,1,[[8,false],[7,true]]]'
expect "gh asked for owner/name and number only" "$(sort "$tmp/gh.log" | tr '\n' ' ')" "api repos/acme/shop/pulls/7 --jq .merged_at // \"\" api repos/acme/shop/pulls/8 --jq .merged_at // \"\" "
expect "failed builds of today only" "$(jq -c '[.builds.failed, .builds.list[0].name]' <<<"$j")" '[1,"shop"]'
expect "waited: 30 min + 4 h cap (not 10 h)" "$(jq '.waitedMin' <<<"$j")" 270
expect "the waster with a hint comes first" "$(jq -c '[.wasters[] | .session]' <<<"$j")" '["s1-opus","s2-sonn"]'
has "its hint: the model" "$(jq -r '.wasters[0].flags[0]' <<<"$j")" "Opus for a small task"
t="$(cli claude-report)"
has "text: the headline" "$t" "Claude Code, today (2027-01-05)"
has "text: waited" "$t" "Waited for you: 4 h 30 min"
has "text: only a report" "$t" "nothing was stopped"
expect "no prompt text" "$(grep -c 'status of the build' <<<"$t$j")" 0
rm -f "$tmp/gh.log"
o="$(cli claude-report --offline --json)"
expect "--offline: gh not asked" "$([ -f "$tmp/gh.log" ] && echo asked || echo no)" no
expect "--offline: merged unknown" "$(jq -c '[.prs.linked, .prs.merged]' <<<"$o")" '[2,null]'
y="$(cli claude-report --yesterday --offline --json)"
expect "yesterday: its sessions and day" "$(jq -c '[.day, .sessions, .builds.failed]' <<<"$y")" '["2027-01-04",2,1]'
export DEPLOYS_NOTIFY_CMD="cat >> '$tmp/pushed'"
cli claude-report --offline --push >/dev/null
has "--push: one line through notify" "$(cat "$tmp/pushed" 2>/dev/null)" "Claude today: 6k tokens"
unset DEPLOYS_NOTIFY_CMD
expect "a wrong option" "$(cli claude-report --week >/dev/null 2>&1; echo $?)" 2
e="$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" cli claude-report --offline --json)"
expect "no transcripts: an empty day" "$(jq -c '[.sessions, .tokens, (.wasters | length)]' <<<"$e")" '[0,0,0]'
# morning and digest carry it
m="$(cli morning --offline --no-notify --no-file --json)"
expect "morning: yesterday's Claude line" "$(jq -c '.claude | [.which, .sessions]' <<<"$m")" '["yesterday",2]'
has "morning text" "$(cli morning --offline --no-notify --no-file)" "Claude Code yesterday:"
d="$(cli digest --no-savings --json)"
expect "digest: Claude tokens of its days" "$(jq -c '.claude | [.days, .tokens > 0]' <<<"$d")" '[7,true]'
has "digest text" "$(cli digest --no-savings)" "Claude Code:"
exit "$fails"
