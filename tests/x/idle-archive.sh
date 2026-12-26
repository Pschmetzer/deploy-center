#!/bin/bash
# deploys idle-archive with made-up desktop sessions: what is taken and what stays.
. "$(dirname "$0")/lib.sh"
set +e
fx="$tmp/fx"; base="$tmp/base"; live="$tmp/live"; d="$base/acct-a/org-a"; mkdir -p "$fx" "$d" "$live"
export DEPLOYS_DESKTOP_SESSIONS_BASE="$base" DEPLOYS_LOCAL_SESSIONS_DIR="$live" DEPLOYS_DESKTOP_SESSIONS_FIXTURE="$fx" DEPLOYS_CLAUDE_PROJECTS="$tmp/projects" DEPLOYS_NOTIFY=0
export DEPLOYS_DESKTOP_SESSIONS_NOW=1800000000 DEPLOYS_IDLEARCH_PS="$tmp/ps" DEPLOYS_IDLEARCH_GH="$tmp/gh"
echo '{"orgId":"org-a"}' > "$fx/auth.json"; echo '[]' > "$fx/agents.json"; : > "$fx/alive"
printf '#!/bin/bash\necho "{\\"mergeable\\":\\"CONFLICTING\\",\\"reviewDecision\\":\\"\\"}"\n' > "$tmp/gh"; chmod +x "$tmp/gh"
mk() {  # mk <n> <pid> <minutes ago> <extra JSON> [status]
  local id="local_00000000-0000-0000-0000-00000000000$1"
  jq -nc --arg t "s$1" --argjson a "$(( (1800000000 - $3 * 60) * 1000 ))" --argjson x "$4" '{title:$t, cwd:"/x", lastActivityAt:$a, prs:[]} + $x' > "$d/$id.json"
  jq -nc --argjson p "$2" --arg h "$id" --arg s "${5:-idle}" '{pid:$p, hostSessionId:$h, sessionId:("s"+($p|tostring)), status:$s}' > "$live/$2.json"
  echo "$2" >> "$fx/alive"
}
mk 1 101 120 '{}'
mk 2 102 10 '{}'
mk 3 103 120 '{}' busy
mk 4 104 120 '{"isPinned":true}'
mk 5 105 120 '{"prs":[{"state":"OPEN","prNumber":1,"url":"https://github.com/o/r/pull/1"}]}'
mk 6 106 120 '{}'
printf '900 106 /bin/zsh\n106 1 claude\n101 1 claude\n' > "$tmp/ps"
# A git watcher wrapper and a shell that does nothing for hours are no work; a busy one is.
mk 7 107 120 '{}'; mk 8 108 120 '{}'; mk 9 109 120 '{}'
{ printf '900 106 0:00.10 00:05 /bin/zsh -c x\n106 1 1:00.00 05:00:00 claude\n101 1 claude\n'
  printf '901 107 0:00.00 00:05 /bin/sh -c exec 3<&0; "$@" & watcher=$!; wait $watcher sh /usr/bin/git for-each-ref\n107 1 claude\n'
  printf '902 108 0:00.00 03:00:00 /bin/zsh -c sleep\n108 1 claude\n'
  printf '903 109 0:00.00 03:00:00 /bin/zsh -c build\n904 903 5:00.00 03:00:00 node\n109 1 claude\n'; } > "$tmp/ps"
mk 6 106 120 '{}'; printf '905 106 0:00.00 03:00:00 /bin/zsh -c poll\n906 905 0:00.00 00:10 sleep 30\n' >> "$tmp/ps"
mk 9 110 120 '{"spawnedFrom":null}'; mk 5 111 120 '{"spawnedFrom":{"sessionId":"local_00000000-0000-0000-0000-000000000009","sideSession":true}}' busy
expect "a polling loop is work, a parent with a live child stays" "$(cli idle-archive --json | jq -r '[.sessions[].title]|sort|join(",")')" s1,s7
rm "$d"/*9.json "$live"/110.json "$live"/111.json
mk 5 105 120 '{"prs":[{"state":"OPEN","prNumber":1,"url":"https://github.com/o/r/pull/1"}]}'
expect "watchers are no work, a quiet shell is" "$(cli idle-archive --json | jq -r '[.sessions[].title]|sort|join(",")')" s1,s7
rm "$d"/*[789].json "$live"/10[789].json
printf '900 106 /bin/zsh\n106 1 claude\n101 1 claude\n' > "$tmp/ps"

# A nudge answered without a change is no activity; one that led to a commit is.
export DEPLOYS_DESKTOP_SESSIONS_NOW=1800000000
ts() { jq -nr --argjson m "$1" '(1800000000 - $m * 60) | todate | sub("Z$"; ".123Z")'; }
line() { jq -nc --arg t "$1" --arg at "$(ts "$2")" --argjson c "$3" --argjson o "$4" '{type:$t, timestamp:$at, origin:$o, message:{content:$c}}'; }
mkdir -p "$tmp/projects/p"
nudged() {  # nudged <n> <cli> <tool command>
  mk "$1" "10$1" 2 "{\"cliSessionId\":\"$2\"}"
  { line user 200 '"do it"' '{"kind":"human"}'; line assistant 190 '[{"type":"text","text":"done"}]' null
    line user 3 '"Another Claude session sent a message: go on"' '{"kind":"peer"}'
    line assistant 2 "[{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"$3\"}}]" null
    line assistant 2 '[{"type":"text","text":"FERTIG"}]' null; } > "$tmp/projects/p/$2.jsonl"
}
nudged 7 aaaa1111 "gh pr list"; nudged 8 bbbb2222 "git commit -m x"
expect "a nudge without a result keeps the session idle" "$(cli idle-archive --json | jq -r '[.sessions[].title]|sort|join(",")')" s1,s7
rm "$d"/*[78].json "$live"/10[78].json

expect "only the waiting one" "$(cli idle-archive --json | jq -r '[.sessions[].title]|join(",")')" s1
cli idle-archive --yes >/dev/null 2>&1
expect "queued for archiving" "$(jq -r '[.queue[]|.title+":"+.why]|join(",")' "$DEPLOYS_CONFIG/archive-queue.json")" "s1:idle"
cli idle-archive on --minutes 90 >/dev/null; expect "switch and minutes" "$(cli idle-archive status)" "on (90 min)"

# Two in one folder: the older idle one goes, the other is told; a side session family stays.
export CONTROL_SKIP=1; rm "$d"/*.json "$live"/*.json; : > "$tmp/ps"
printf '#!/bin/bash\necho "{}"\n' > "$tmp/gh"
w="$tmp/work"; mkdir -p "$w/a" "$w/b"
mk 1 101 5 "{\"cwd\":\"$w/a\",\"cliSessionId\":\"cccc3333\"}"; mk 2 102 120 "{\"cwd\":\"$w/a\",\"cliSessionId\":\"dddd4444\"}"
mk 3 103 5 "{\"cwd\":\"$w/b\"}"; mk 4 104 120 "{\"cwd\":\"$w/b\",\"spawnedFrom\":{\"sessionId\":\"local_00000000-0000-0000-0000-000000000003\",\"sideSession\":true}}"
line assistant 120 '[{"type":"text","text":"halfway there"}]' null > "$tmp/projects/p/dddd4444.jsonl"
expect "without a heartbeat nobody is told, so nobody goes" "$(cli idle-archive duplicates)" "No second session in a folder to end."
mkdir -p "$DEPLOYS_CONFIG/control/sessions"; echo '{"session":"keeper","pid":101,"state":"waiting","lastAt":1}' > "$DEPLOYS_CONFIG/control/sessions/keeper.json"
echo '{"session":"k3","pid":103,"state":"waiting","lastAt":1}' > "$DEPLOYS_CONFIG/control/sessions/k3.json"
expect "the older one of a folder" "$(cli idle-archive duplicates --json | jq -r '[.sessions[].title]|join(",")')" s2
rm -f "$DEPLOYS_CONFIG/archive-queue.json"; cli idle-archive duplicates --yes >/dev/null 2>&1
expect "queued as duplicate" "$(jq -r '[.queue[]|.title+":"+.why]|join(",")' "$DEPLOYS_CONFIG/archive-queue.json")" "s2:duplicate"
expect "the one that stays is told" "$(jq -r '.text | test("s2.*halfway there")' "$DEPLOYS_CONFIG/control/inbox/keeper.jsonl")" true
expect "the handed-over answer is no nudge: it is not dropped when old" "$(jq -r .from "$DEPLOYS_CONFIG/control/inbox/keeper.jsonl")" deploy-center
cli idle-archive duplicates on >/dev/null; expect "switch" "$(cli idle-archive duplicates status)" "on (10 min)"
# --json only lists: with --yes it is refused, not silently ignored
rc=0; cli idle-archive --yes --json >/dev/null 2>&1 || rc=$?; expect "--yes with --json is refused" "$rc" 2
rc=0; cli idle-archive duplicates --yes --json >/dev/null 2>&1 || rc=$?; expect "duplicates --yes with --json is refused" "$rc" 2
exit "$fails"
