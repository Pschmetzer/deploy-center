#!/bin/bash
# deploys approvals (lib/x-approvals.sh) and integrations/hooks/hook-log.sh as a Notification hook: sessions that wait for
# you, from made-up heartbeats and waiting marks; --notify through DEPLOYS_NOTIFY_CMD (no desktop notice, no webhook).
. "$(dirname "$0")/lib.sh"
set +e
now="$(date +%s)"
hook() { printf '%s' "$1" | bash integrations/hooks/hook-log.sh; }
# hook-log.sh as a hook: a permission notice makes a mark and one "asked" line; a reminder keeps the first time; the next step removes it
hook '{"session_id":"hook-a","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash","cwd":"/work/api"}'
expect "a mark" "$(jq -c '[.session, .kind, .folder]' "$DEPLOYS_CONFIG/hooks/waiting/hook-a.json")" '["hook-a","permission","api"]'
first="$(jq .since "$DEPLOYS_CONFIG/hooks/waiting/hook-a.json")"
sleep 1; hook '{"session_id":"hook-a","hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/work/api"}'
expect "a reminder keeps the first time" "$(jq .since "$DEPLOYS_CONFIG/hooks/waiting/hook-a.json")" "$first"
expect "one asked line" "$(grep -c '"decision":"asked"' "$DEPLOYS_CONFIG/hook-events.jsonl")" "1"
hook '{"session_id":"hook-a","hook_event_name":"PreToolUse","tool_name":"Bash"}'
expect "the next step removes the mark" "$([ -f "$DEPLOYS_CONFIG/hooks/waiting/hook-a.json" ] && echo there || echo gone)" "gone"
hook '{"session_id":"hook-b","hook_event_name":"Notification","notification_type":"auth_success"}'
expect "another notice makes none" "$([ -f "$DEPLOYS_CONFIG/hooks/waiting/hook-b.json" ] && echo there || echo none)" "none"
expect "a broken input: exit 0, silent" "$(printf 'nope' | bash integrations/hooks/hook-log.sh; echo "rc=$?")" "rc=0"
# marks and heartbeats (the test shell's pid is alive)
mkdir -p "$DEPLOYS_CONFIG/hooks/waiting" "$DEPLOYS_CONFIG/control/sessions"
echo "{\"session\":\"hook-c\",\"kind\":\"input\",\"since\":$((now - 600)),\"folder\":\"web\",\"message\":\"\"}" > "$DEPLOYS_CONFIG/hooks/waiting/hook-c.json"
echo "{\"session\":\"hook-d\",\"kind\":\"permission\",\"since\":$((now - 30)),\"folder\":\"docs\",\"message\":\"\"}" > "$DEPLOYS_CONFIG/hooks/waiting/hook-d.json"
echo "{\"session\":\"ctl-1\",\"kind\":\"input\",\"since\":$((now - 900)),\"folder\":\"shop\"}" > "$DEPLOYS_CONFIG/hooks/waiting/ctl-1.json"
echo "{\"session\":\"ctl-1\",\"cwd\":\"/work/shop\",\"pid\":$$,\"startedAt\":$((now - 3600)),\"lastAt\":$((now - 300)),\"state\":\"working\",\"asking\":{\"kind\":\"permission\",\"since\":$((now - 300))}}" > "$DEPLOYS_CONFIG/control/sessions/ctl-1.json"
echo "{\"session\":\"ctl-2\",\"cwd\":\"/work/app\",\"pid\":$$,\"startedAt\":$((now - 3600)),\"lastAt\":$((now - 60)),\"state\":\"working\"}" > "$DEPLOYS_CONFIG/control/sessions/ctl-2.json"
echo "{\"session\":\"ctl-2\",\"kind\":\"input\",\"since\":$((now - 1200)),\"folder\":\"app\"}" > "$DEPLOYS_CONFIG/hooks/waiting/ctl-2.json"
j="$(cli approvals --json)"
expect "waiting: the heartbeat wins, a working session's old mark is left out" "$(jq -c '[.waiting[] | [.session, .kind, .source, .folder]]' <<<"$j")" \
  '[["hook-c","input","hook","web"],["ctl-1","permission","control","shop"],["hook-d","permission","hook","docs"]]'
expect "minutes and due (--min 2)" "$(jq -c '[.waiting[] | [.waitingMin, .due]]' <<<"$j")" '[[10,true],[5,true],[0,false]]'
o="$(cli approvals)"
has "text: heading" "$o" "Waiting for you: 3"
has "text: a row" "$o" "ctl-1  shop  a permission question, 5 min"
has "text: nothing approved" "$o" "nothing is approved from here"
export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="cat >> '$tmp/told'"
expect "--notify tells the due ones" "$(cli approvals --notify --json | jq '.told | length')" "2"
has "the push text" "$(cat "$tmp/told")" "Claude Code waits for your approval for 5 min in shop."
expect "--notify again: nothing new" "$(cli approvals --notify --json | jq '.told | length')" "0"
expect "--min 0 tells the young one" "$(cli approvals --notify --min 0 --json | jq -c '.told')" "[\"hook-d:$((now - 30))\"]"
rm -f "$DEPLOYS_CONFIG/hooks/waiting/hook-c.json"
cli approvals --notify >/dev/null
expect "an ended wait drops out of the state" "$(jq '.told | length' "$DEPLOYS_CONFIG/approvals-state.json")" "2"
expect "notify check tells about a wait of 2 min too" "$(cli notify check --dry-run --json | jq -c '[.toTell[] | select(.kind == "waiting-approval") | .text]')" '["Claude Code waits for your approval in shop. deploys approvals"]'
rm -rf "$DEPLOYS_CONFIG/hooks" "$DEPLOYS_CONFIG/control"
has "none" "$(cli approvals)" "No Claude Code session waits for you."
cli approvals --min x >/dev/null 2>&1; expect "--min needs minutes" "$?" "2"
cli approvals --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
# control_rows measured askingS / waitingS a second before approvals took its own time: since stays the recorded one
rows='[{"session":"a","state":"working","askingS":10,"asking":{"kind":"permission","since":1000}},{"session":"b","state":"waiting","waitingS":20,"waitingSince":990}]'
expect "since does not move with the clock" "$(. ./lib/x-approvals.sh; approvals_from "$rows" '[]' 1011 2 | jq -c '[.waiting[].since]')" '[990,1000]'
has "more lists it" "$(cli more)" "approvals"
[ "$fails" = 0 ] && echo "approvals: all ok"; exit "$fails"
