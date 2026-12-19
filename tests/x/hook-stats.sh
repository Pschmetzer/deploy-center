#!/bin/bash
# deploys hook-stats (lib/x-hook-stats.sh): counts from a made-up hook-events.jsonl.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
cat > "$DEPLOYS_CONFIG/hook-events.jsonl" <<'J'
{"at":"2026-09-21T10:00:00Z","hook":"perf-gate","decision":"blocked","session":"s1","folder":"shop","reason":"the Mac stayed overloaded for the whole wait"}
{"at":"2026-09-21T11:00:00Z","hook":"perf-gate","decision":"waited","session":"s1","folder":"shop","reason":"held 40 s until the Mac had room"}
{"at":"2026-09-20T09:00:00Z","hook":"perf-gate","decision":"blocked","session":"s2","folder":"api","reason":"the Mac stayed overloaded for the whole wait"}
{"at":"2026-09-20T09:30:00Z","hook":"stale-guard","decision":"blocked","session":"s2","folder":"api","reason":"branch far behind origin/main"}
{"at":"2026-09-19T08:00:00Z","hook":"claude-code","decision":"asked","session":"s3","folder":"shop","reason":"permission"}
{"at":"2026-09-01T08:00:00Z","hook":"perf-gate","decision":"blocked","session":"s9","folder":"old","reason":"old"}
not json
J
j="$(cli hook-stats --json)"
expect "events in 7 days" "$(jq .events <<<"$j")" "5"
expect "per hook and decision" "$(jq -c '[.hooks[] | [.hook, .decisions, .sessions]]' <<<"$j")" \
  '[["perf-gate",{"blocked":2,"waited":1},2],["claude-code",{"asked":1},1],["stale-guard",{"blocked":1},1]]'
expect "the most frequent reason" "$(jq -c '.reasons[0] | [.hook, .events]' <<<"$j")" '["perf-gate",2]'
expect "per day" "$(jq -c '[.perDay[] | [.day, .events, .blocked, .asked]]' <<<"$j")" '[["2026-09-19",1,0,1],["2026-09-20",2,2,0],["2026-09-21",2,1,0]]'
expect "folders" "$(jq -c '.folders | map(.folder)' <<<"$j")" '["shop","api"]'
expect "--days 30 takes the old one" "$(cli hook-stats --days 30 --json | jq .events)" "6"
expect "--hook" "$(cli hook-stats --hook stale-guard --json | jq -c '[.events, .hook]')" '[1,"stale-guard"]'
o="$(cli hook-stats)"
has "text: heading" "$o" "Hook decisions, last 7 days: 5"
has "text: a hook" "$o" "perf-gate: 2 blocked, 1 waited (2 sessions)"
has "text: a reason" "$o" "2×  perf-gate: the Mac stayed overloaded"
has "none" "$(cli hook-stats --hook nope)" "No hook decision in the last 7 days"
has "--setup names the snippet" "$(cli hook-stats --setup)" "dc_hook_log stale-guard blocked"
expect "--setup prints valid settings" "$(cli hook-stats --setup | sed -n '/^{/,/^}/p' | jq -c 'keys')" '["Notification","PreToolUse","SessionEnd","UserPromptSubmit"]'
# the snippet, sourced by a hook of your own: one line, no control characters, the folder's last part only
( . integrations/hooks/hook-log.sh; dc_hook_log stale-guard blocked $'far\nbehind' '{"session_id":"s/7","cwd":"/work/x/web"}' )
expect "dc_hook_log writes a line" "$(tail -n 1 "$DEPLOYS_CONFIG/hook-events.jsonl" | jq -c '[.hook, .decision, .session, .folder, .reason]')" '["stale-guard","blocked","s7","web","far behind"]'
cli hook-stats --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
cli hook-stats --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "hook-stats"
[ "$fails" = 0 ] && echo "hook-stats: all ok"; exit "$fails"
