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
expect "only the waiting one" "$(cli idle-archive --json | jq -r '[.sessions[].title]|join(",")')" s1
cli idle-archive --yes >/dev/null 2>&1
expect "queued for archiving" "$(jq -r '[.queue[]|.title+":"+.why]|join(",")' "$DEPLOYS_CONFIG/archive-queue.json")" "s1:idle"
cli idle-archive on --minutes 90 >/dev/null; expect "switch and minutes" "$(cli idle-archive status)" "on (90 min)"
exit "$fails"
