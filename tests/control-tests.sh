#!/bin/bash
# Tests for `deploys control` (lib/x-control.sh) and the plugin hook integrations/claude-code/scripts/session-beacon.sh.
# A stand-in `claude` (a shell script of that name) runs the hook the way Claude Code would and starts a hung "test"
# (bash -c 'sleep 600; true'). No network, no real Claude Code. Run: tests/control-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; fake=""
trap '[ -n "$fake" ] && pkill -P "$fake" 2>/dev/null; [ -n "$fake" ] && kill "$fake" 2>/dev/null; rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
B="$PWD/integrations/claude-code/scripts/session-beacon.sh"
D="$PWD/deploys"
sid="abcd1234-5678-0000"
hook() { printf '%s' "$1" | "$B"; }

# Off by default: no option, no file.
hook '{"session_id":"x1","hook_event_name":"SessionStart","cwd":"/w/off"}'
expect "off by default writes nothing" "$([ -e "$DEPLOYS_CONFIG/control" ] && echo yes || echo no)" "no"
export DEPLOYS_SESSION_CONTROL=1

# Like Claude Code: hooks run through sh -c (whose arguments name the plugin folder), Bash calls are a shell with a
# snapshot and a multi-line command, under the integrations/mcp folder.
cat > "$tmp/fake.sh" <<EOF
printf '%s' '{"session_id":"$sid","hook_event_name":"SessionStart","cwd":"/w/shop","transcript_path":""}' | /bin/sh -c "'$B'"
printf '%s' '{"session_id":"$sid","hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"/w/shop","tool_input":{"command":"npx vitest\nrun"}}' | /bin/sh -c "'$B'"
/bin/bash -c 'true shell-snapshots/x.sh
cd integrations/mcp && sleep 600; true' &
wait
# the stand-in stays alive after its call is ended, as Claude Code does (same pid, so the session is not "gone")
exec sleep 599
EOF
# A process whose executable is named claude (a link to bash), as the hook looks for the executable, not its args.
ln -s /bin/bash "$tmp/bin/claude"
"$tmp/bin/claude" "$tmp/fake.sh" & fake=$!
fake_up() { pgrep -f "sleep 599" >/dev/null; }
wait_for 10 fake_up

hb="$DEPLOYS_CONFIG/control/sessions/$sid.json"
expect "heartbeat written" "$([ -f "$hb" ] && echo yes)" "yes"
expect "heartbeat only for the user" "$(stat -c %a "$hb" 2>/dev/null || stat -f %Lp "$hb")" "600"
expect "pid is the claude process" "$(jq -r .pid "$hb")" "$fake"
# Never go on with a wrong pid: abort would end calls of whatever Claude Code runs this test.
[ "$(jq -r .pid "$hb")" = "$fake" ] || { echo "Stopping: the heartbeat names another process."; exit 1; }
expect "bash call recorded, newline folded" "$(jq -r .bash.command "$hb")" "npx vitest run"
expect "folder" "$(jq -r .cwd "$hb")" "/w/shop"
# another tool, or another Bash command of the same session, ending does not take the running command away
cp "$hb" "$hb.keep"
hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Read"}' >/dev/null
hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"git status"}}' >/dev/null
expect "a parallel tool keeps the running bash call" "$(jq -r .bash.command "$hb")" "npx vitest run"
hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"npx vitest\nrun"}}' >/dev/null
expect "its own end clears it" "$(jq -r .bash "$hb")" "null"
mv "$hb.keep" "$hb"
expect "list --json: folder, the last part of cwd" "$("$D" control list --json | jq -r '.[0].folder')" "shop"

j="$("$D" control list --json --stuck-min 0)"
expect "listed as working" "$(jq -r '.[0].state' <<<"$j")" "working"
expect "stuck at threshold 0" "$(jq -r '.[0].stuck' <<<"$j")" "true"
case "$(jq -r '.[0].reason' <<<"$j")" in *"its limit is 0"*) ok "the reason names the limit" ;; *) fail "the reason names the limit" "$(jq -r '.[0].reason' <<<"$j")" ;; esac
expect "the hung call is found" "$(jq -r '.[0].calls | length' <<<"$j")" "1"
expect "--stuck: only the stuck ones, exit 1 while one hangs" "$("$D" control list --json --stuck --stuck-min 0 | jq length; echo "rc=${PIPESTATUS[0]}")" "$(printf '1\nrc=1')"
expect "--stuck: none, exit 0" "$("$D" control list --stuck; echo "rc=$?")" "$(printf 'No stuck session.\nrc=0')"
expect "--folder: one folder" "$("$D" control list --json --folder shop | jq -r '.[0].session')" "$sid"
expect "--folder: a path is read by its last part" "$("$D" control list --json --folder /x/shop | jq length)" "1"
expect "--folder: another folder" "$("$D" control list --folder other)" "No session in other."
expect "not stuck at 20 min" "$("$D" control list --json | jq -r '.[0].stuck')" "false"

# Stuck thresholds per command: a long build may run longer than a test.
lim="$("$D" control limit --json)"
expect "limit: xcodebuild is built in at 45 min" "$(jq -r '.xcodebuild' <<<"$lim")" "45"
expect "limit: the test call gets the default" "$("$D" control list --json | jq -r '.[0].stuckAfterMin')" "20"
"$D" control limit vitest 90 >/dev/null
expect "limit: an own rule is written" "$(jq -r .vitest "$DEPLOYS_CONFIG/control/stuck.json")" "90"
expect "limit: the matching call gets it" "$("$D" control list --json | jq -r '.[0].stuckAfterMin')" "90"
expect "limit: a matching call is not stuck at --stuck-min 0" "$("$D" control list --json --stuck-min 0 | jq -r '.[0].stuck')" "false"
"$D" control limit xcodebuild 60 >/dev/null
expect "limit: an own rule overrides a built-in one" "$("$D" control limit --json | jq -r .xcodebuild)" "60"
expect "limit: the text list marks built-in rules" "$("$D" control limit | grep -c '(built in)')" "$(jq -r 'length - 1' <<<"$lim")"
"$D" control limit vitest --unset >/dev/null
"$D" control limit xcodebuild --unset >/dev/null
expect "limit: --unset goes back" "$("$D" control limit --json | jq -c '[.vitest, .xcodebuild]')" "[null,45]"
expect "limit: a bad word is refused" "$("$D" control limit 'a;b' 5 >/dev/null 2>&1; echo $?)" "2"
expect "limit: 0 minutes is refused" "$("$D" control limit vitest 0 >/dev/null 2>&1; echo $?)" "2"
printf 'not json' > "$DEPLOYS_CONFIG/control/stuck.json"
expect "limit: a broken file falls back to the built-in rules" "$("$D" control limit --json | jq -r .xcodebuild)" "45"
rm -f "$DEPLOYS_CONFIG/control/stuck.json"

# watch: the list again and again; --count ends it
w="$("$D" control watch --count 2 --every 1)"
expect "watch: prints the list each round" "$(grep -c '^1 live' <<<"$w")" "2"
expect "watch: a time line per round" "$(grep -c 'every 1s, Ctrl-C ends' <<<"$w")" "2"
expect "watch --json: one JSON array per round" "$("$D" control watch --json --count 2 --every 1 | jq -s 'map(type) | join(",")' -r)" "array,array"
expect "watch: a pipe gets no escape codes" "$(printf '%s' "$w" | grep -c $'\033')" "0"
expect "watch: passes --folder and --stuck on to list" "$("$D" control watch --count 1 --every 1 --folder other --stuck | grep -c '^No stuck session in other.')" "1"
expect "watch --stuck: goes on while a session hangs" "$("$D" control watch --json --count 2 --every 1 --stuck --stuck-min 0 | jq -s 'length')" "2"
expect "watch: --every 0 is refused" "$("$D" control watch --every 0 >/dev/null 2>&1; echo $?)" "2"
expect "watch: --every 00 is refused too" "$("$D" control watch --every 00 --count 1 >/dev/null 2>&1; echo $?)" "2"

# alert: one notification per hang, with the folder; the same hang only once
export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notified'"
# Two hours wide: the call may start in the next hour (a run at 13:59:59), and the window still holds it.
h=$((10#$(date +%H))); q="$h-$(( (h + 2) % 24 ))"
a="$(DEPLOYS_CONTROL_QUIET="$q" "$D" control alert --stuck-min 0 --json)"
expect "alert: quiet hours tell nothing" "$(jq -c '[.notified, .quiet]' <<<"$a")" '[[],true]'
expect "alert: quiet hours mark nothing as told" "$([ -s "$DEPLOYS_CONFIG/control/alerted.json" ] && echo marked || echo none)" "none"
expect "alert: quiet hours in text" "$(DEPLOYS_CONTROL_QUIET="$q" "$D" control alert --stuck-min 0 | cut -c1-12)" "Quiet hours "
expect "alert: other hours are not quiet" "$(DEPLOYS_CONTROL_QUIET="$(( (h + 3) % 24 ))-$(( (h + 4) % 24 ))" "$D" control alert --stuck-min 0 --json | jq -c '[.quiet]'; rm -f "$DEPLOYS_CONFIG/control/alerted.json")" '[false]'
expect "alert: a broken value is never quiet" "$(DEPLOYS_CONTROL_QUIET="nachts" "$D" control alert --json | jq .quiet)" "false"
: > "$tmp/notified"
a="$("$D" control alert --stuck-min 0 --json)"
expect "alert: the stuck session is told, with its folder" "$(jq -r '.notified[0]' <<<"$a" | cut -c1-26)" "shop: a Bash call runs for"
expect "alert: through the notify command" "$(grep -c '^Claude Code session stuck in shop: ' "$tmp/notified")" "1"
expect "alert: the same hang only once" "$("$D" control alert --stuck-min 0 --json | jq -c .notified)" "[]"
expect "alert: nothing new in text" "$("$D" control alert --stuck-min 0)" "Nothing new: no new stuck session, no new open permission question."
expect "alert: not stuck, no notification" "$("$D" control alert --json | jq -c .notified)" "[]"
expect "alert: a hang that ended is forgotten" "$(jq -c . "$DEPLOYS_CONFIG/control/alerted.json")" "{}"
expect "watch --notify: tells it again after it was over" "$("$D" control watch --notify --count 1 --stuck-min 0 | grep -c 'Notified about 1 session')" "1"
expect "alert: the file is only for the user" "$(stat -c %a "$DEPLOYS_CONFIG/control/alerted.json" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/control/alerted.json")" "600"
unset DEPLOYS_NOTIFY_CMD

# CPU and memory, measured as deploys local-sessions does (the session's process and everything under it)
j="$("$D" control list --json)"
expect "cpu and mb: numbers for a live session" "$(jq -r '.[0] | [(.cpu | type), (.mb | type)] | join(" ")' <<<"$j")" "number number"
expect "cpu and mb: in the text list" "$("$D" control list | grep -c '% CPU, [0-9]* MB')" "1"

expect "resolve by folder" "$("$D" control send shop 'kurz Status bitte' --json | jq -r .session)" "$sid"
box="$DEPLOYS_CONFIG/control/inbox/$sid.jsonl"
expect "pending: a message waits" "$("$D" control list --json | jq -r '.[0] | [.pending, (.pendingS < 5)] | map(tostring) | join(" ")')" "true true"
# a damaged record and one that is no object are left out; the others are still read (one jq for all of them)
printf '{"cut' > "$DEPLOYS_CONFIG/control/sessions/broken99.json"; echo '[1]' > "$DEPLOYS_CONFIG/control/sessions/list9999.json"
expect "a damaged record is left out, the live one stays" "$("$D" control list --json | jq -c '[.[] | [.session, .alive, .pending]]')" "[[\"$sid\",true,true]]"
rm -f "$DEPLOYS_CONFIG/control/sessions/broken99.json" "$DEPLOYS_CONFIG/control/sessions/list9999.json"
expect "show: the row with its unread message" "$("$D" control show shop --json | jq -c '[.session, .unread, .alive]')" "[\"$sid\",1,true]"
"$D" control send "$sid" 'noch etwas' >/dev/null
expect "unsend: takes back both unread messages" "$("$D" control unsend shop --json | jq -r .withdrawn)" "2"
# a message that is only "--stop" after "--" is text, not a stop; --stdin and a lone "-" keep the text out of the process list
"$D" control send "$sid" -- --stop >/dev/null
expect "send --: the text --stop is a note, not a stop" "$(jq -rs 'map(.kind) | last' "$box")" "note"
expect "send --: and the text is --stop" "$(jq -rs 'map(.text) | last' "$box")" "--stop"
printf 'from stdin' | "$D" control send "$sid" --stdin >/dev/null
expect "send --stdin: the text comes from stdin" "$(jq -rs 'map(.text) | last' "$box")" "from stdin"
printf 'lone dash' | "$D" control send "$sid" - >/dev/null
expect "send -: reads stdin too" "$(jq -rs 'map(.text) | last' "$box")" "lone dash"
expect "send --stdin with text arguments is refused" "$(printf x | "$D" control send "$sid" --stdin extra >/dev/null 2>&1; echo $?)" "2"
expect "send --stdin without text is refused" "$("$D" control send "$sid" --stdin </dev/null >/dev/null 2>&1; echo $?)" "2"
"$D" control unsend shop >/dev/null
expect "unsend: nothing waits any more" "$("$D" control list --json | jq -r '.[0] | [.pending, .pendingS] | map(tostring) | join(" ")')" "false null"
expect "unsend: a second time finds nothing" "$("$D" control unsend "$sid" | grep -c 'no message waits')" "1"
# The limit counts characters as the app does, also in the C locale the app starts bash in: 1500 umlauts are 3000 bytes.
long="$(printf 'ä%.0s' $(seq 1 1500))"
expect "send: 1500 umlauts fit in the C locale" "$(LC_ALL=C LANG=C "$D" control send "$sid" "$long" >/dev/null 2>&1 && echo sent || echo refused)" "sent"
expect "send: 2001 characters are refused" "$(LC_ALL=C LANG=C "$D" control send "$sid" "$(printf 'a%.0s' $(seq 1 2001))" >/dev/null 2>&1 && echo sent || echo refused)" "refused"
"$D" control unsend "$sid" >/dev/null
"$D" control send shop 'kurz Status bitte' >/dev/null
expect "inbox only for the user" "$(stat -c %a "$box" 2>/dev/null || stat -f %Lp "$box")" "600"
expect "a note is not delivered before a tool call" \
  "$(hook '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"Read"}')" ""
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Read"}')"
expect "note delivered after a tool call" "$(jq -r .hookSpecificOutput.additionalContext <<<"$out" | tail -1)" "- kurz Status bitte"
expect "inbox emptied" "$([ -f "$box" ] && echo left || echo gone)" "gone"
expect "never allows" "$(printf '%s' "$out" | grep -c '"allow"')" "0"

# The Bash call is still in the heartbeat from the stand-in's PreToolUse; abort without --yes ends nothing.
hook '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npx vitest"}}'
dry="$("$D" control abort abcd1234 --min-age 0 --json)"
expect "abort without --yes only shows" "$(jq -r '.wouldEnd | length' <<<"$dry")" "1"
pgrep -f "sleep 600; true" >/dev/null && ok "hung call still runs" || fail "hung call still runs" "ended without --yes"
# --pid: only the calls a confirmation listed; another one (here a pid that is no call of it) is left running.
expect "abort --pid of another call ends nothing" "$("$D" control abort abcd1234 --min-age 0 --pid 1 --yes --json | jq -r '.ended | length')" "0"
pgrep -f "sleep 600; true" >/dev/null && ok "abort --pid: the unlisted call still runs" || fail "abort --pid: the unlisted call still runs" "ended"
"$D" control abort abcd1234 --min-age 0 --yes --note "nimm --run" >/dev/null
hung_gone() { ! pgrep -f "sleep 600; true" >/dev/null; }
wait_for 5 hung_gone
pgrep -f "sleep 600; true" >/dev/null && fail "abort --yes ends the call" "still running" || ok "abort --yes ends the call"
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUseFailure","tool_name":"Bash"}')"
case "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" in
  *"ended by the user from Deploy Center"*"nimm --run"*) ok "session told why" ;;
  *) fail "session told why" "$out" ;;
esac

"$D" control send "$sid" --stop >/dev/null
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}')"
expect "stop denies the next call" "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" "deny"

"$D" control send "$sid" "noch eins" >/dev/null
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"Stop","stop_hook_active":true}')"
expect "no block while a stop hook is active (no loop)" "$out" ""
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"Stop","stop_hook_active":false}')"
expect "a waiting note keeps the turn going" "$(jq -r .decision <<<"$out")" "block"
# A permission question: shown, never answered; the hung-call rule does not call it stuck.
hook '{"session_id":"'"$sid"'","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"rm -rf build"}}'
out="$(hook '{"session_id":"'"$sid"'","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}')"
expect "asking: the hook answers nothing" "$out" ""
expect "asking: kept in the heartbeat" "$(jq -r '.asking.kind + " " + .state + " " + .bash.command' "$hb")" "permission working rm -rf build"
jq '.bash.since -= 1500' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
j="$("$D" control list --json)"
expect "asking: not stuck while it waits for an answer" "$(jq -r '.[0] | [.stuck, (.askingS >= 0)] | map(tostring) | join(" ")' <<<"$j")" "false true"
: > "$tmp/notified"; export DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notified'"
expect "alert: a permission question open under 10 min is not told" "$("$D" control alert --json | jq -c .notified)" "[]"
expect "alert: one open over --asking-min is told" "$("$D" control alert --asking-min 0 --json | jq -r '.notified[0]' | cut -c1-37)" "shop: a permission question is open f"
expect "alert: the same question only once" "$("$D" control alert --asking-min 0 --json | jq -c .notified)" "[]"
expect "alert: through the notify command, saying it is answered in the session" "$(grep -c '^Claude Code session waits in shop: .*answer it in the session' "$tmp/notified")" "1"
expect "alert: --asking-min takes minutes" "$("$D" control alert --asking-min x >/dev/null 2>&1; echo $?)" "2"
unset DEPLOYS_NOTIFY_CMD
jq '.asking.since -= 1500' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
j="$("$D" control list --json)"
expect "asking: past the limit an approved call may hang, stuck again" "$(jq -r '.[0] | [.stuck, (.reason | test("permission question for 25 min"))] | map(tostring) | join(" ")' <<<"$j")" "true true"
jq '.asking.since += 1500' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "--waiting: a permission question counts too" "$("$D" control list --json --waiting | jq -r '.[0].asking.kind')" "permission"
expect "--waiting: none while it works" "$(hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Read"}' >/dev/null; jq '.asking = null' "$hb" > "$hb.t" && mv "$hb.t" "$hb"; "$D" control list --waiting; echo "rc=$?")" "$(printf 'No session waits for you.\nrc=0')"
jq '.asking = {kind: "permission", since: (now | floor)}' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "count: a permission question is asking, not waiting" "$("$D" control count --json | jq -c '[.asking, .waiting, .working]')" "[1,0,1]"
expect "asking: the text list says so" "$("$D" control list | grep -c -e 'waits for your answer to a permission question' -e '1 waits for your answer' -e '^  ? ')" "2"
hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse","tool_name":"Bash"}' >/dev/null
expect "asking: cleared by the next step" "$(jq -r .asking "$hb")" "null"
hook '{"session_id":"'"$sid"'","hook_event_name":"Notification","message":"Claude is waiting for your input"}'
expect "asking: an older message without a type is read too" "$(jq -r .asking.kind "$hb")" "input"
hook '{"session_id":"'"$sid"'","hook_event_name":"Notification","notification_type":"auth_success","message":"ok"}'
expect "asking: another notification keeps what was there" "$(jq -r .asking.kind "$hb")" "input"
hook '{"session_id":"'"$sid"'","hook_event_name":"Stop","stop_hook_active":true}'
expect "waiting: the session waits for you" "$("$D" control list --json | jq -r '.[0] | [.state, (.waitingS < 5)] | map(tostring) | join(" ")')" "waiting true"
jq '.lastAt -= 720 | .waitingSince -= 720' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "waiting: waitingS counts from the end of its turn" "$("$D" control list --json | jq -r '.[0].waitingS | . >= 720 and . < 760')" "true"
hook '{"session_id":"'"$sid"'","hook_event_name":"Notification","notification_type":"idle_prompt","message":"Claude is waiting for your input"}'
expect "waiting: a reminder later does not restart it" "$("$D" control list --json | jq -r '.[0] | [.state, (.waitingS >= 720)] | map(tostring) | join(" ")')" "waiting true"
export DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notified'"
expect "alert: a finished session is not told unless asked for" "$("$D" control alert --json | jq -c .notified)" "[]"
expect "alert --waiting-min: told once" "$("$D" control alert --waiting-min 10 --json | jq -r '.notified[0]')" "shop: done, waits for you for 12 min"
expect "alert --waiting-min: the same turn only once" "$(DEPLOYS_CONTROL_WAITING_MIN=10 "$D" control alert --json | jq -c .notified)" "[]"
expect "alert --waiting-min: not before its minutes" "$(rm -f "$DEPLOYS_CONFIG/control/alerted.json"; "$D" control alert --waiting-min 30 --json | jq -c .notified)" "[]"
cp "$hb" "$tmp/hb.waiting"
jq '.startedAt = ((now | floor) - 7200)' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "alert --budget-min: a session that waits for you is not running" "$("$D" control alert --budget-min 60 --json | jq -c .notified)" "[]"
jq '.state = "working" | .lastAt = (now | floor)' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "alert --budget-min: a session over it is told" "$("$D" control alert --budget-min 60 --json | jq -r '.notified[0]')" "shop: runs for 120 min, the budget is 60"
expect "alert --budget-min: only once" "$("$D" control alert --budget-min 60 --json | jq -c .notified)" "[]"
expect "alert --budget-min: not under it" "$(rm -f "$DEPLOYS_CONFIG/control/alerted.json"; "$D" control alert --budget-min 180 --json | jq -c .notified)" "[]"
expect "alert --budget-min: takes minutes" "$("$D" control alert --budget-min x >/dev/null 2>&1; echo $?)" "2"
cp "$tmp/hb.waiting" "$hb"
expect "alert --waiting-min: takes minutes" "$("$D" control alert --waiting-min x >/dev/null 2>&1; echo $?)" "2"
unset DEPLOYS_NOTIFY_CMD
expect "waiting: the text list says so" "$("$D" control list | grep -c 'waits for you 12 min')" "1"
expect "--waiting: the one whose turn ended, exit 1" "$("$D" control list --json --waiting | jq length; echo "rc=${PIPESTATUS[0]}")" "$(printf '1\nrc=1')"
expect "--waiting: with --folder of another folder, none" "$("$D" control list --waiting --folder other; echo "rc=$?")" "$(printf 'No session waits for you in other.\nrc=0')"
expect "count: the numbers as JSON" "$("$D" control count --json | jq -c '[.live, .working, .waiting, .asking, .stuck]')" "[1,0,1,0,0]"
expect "count: one short line, zeros left out" "$("$D" control count)" "1 live · 1 waiting"
expect "count: a bad option is refused" "$("$D" control count --nope >/dev/null 2>&1; echo $?)" "2"
expect "waiting: the summary counts it apart from permission questions" "$("$D" control list | head -n 1)" "1 live, 0 stuck, 1 waits for you"
expect "waiting: a working session has no waitingS" "$(hook '{"session_id":"'"$sid"'","hook_event_name":"UserPromptSubmit"}' >/dev/null; "$D" control list --json | jq -r '.[0].waitingS')" "null"
expect "stop clears the bash call" "$(jq -r .bash "$hb")" "null"
expect "folder kept when the input has none" "$(jq -r .cwd "$hb")" "/w/shop"

# A file someone else could write is not delivered.
"$D" control send "$sid" "x" >/dev/null; chmod 666 "$box"
expect "world-writable inbox is dropped" "$(hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse"}')" ""
expect "and removed" "$([ -f "$box" ] && echo left || echo gone)" "gone"

expect "unknown session" "$("$D" control send nosuchthing hi 2>&1 >/dev/null | grep -c 'No session')" "1"
expect "bad session word" "$("$D" control send 'a;b' hi >/dev/null 2>&1; echo $?)" "2"

# doctor: session control in its text lines
dr="$("$D" doctor --text 2>/dev/null)"
expect "doctor: the newest heartbeat" "$(grep -c '^ok   session control (the newest heartbeat [0-9]* min ago)' <<<"$dr")" "1"
rm -f "$box.refused"   # the refused inbox above is kept on purpose (#2509); only the heartbeat should count here
chmod 644 "$hb"
expect "doctor: a heartbeat others can read is a FIX" "$("$D" doctor --text 2>/dev/null | grep -c '^FIX  1 session control file(s) others can read')" "1"
chmod 600 "$hb"
jq '.lastAt -= 9 * 86400' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "doctor: none for 9 days is a NOTE" "$("$D" doctor --text 2>/dev/null | grep -c '^NOTE session control: no Claude Code session reported for 9 days')" "1"
jq '.lastAt += 9 * 86400' "$hb" > "$hb.t" && mv "$hb.t" "$hb"
expect "doctor: no line without session control" "$(DEPLOYS_CONFIG="$tmp/none" "$D" doctor --text 2>/dev/null | grep -c 'session control')" "0"

# Old messages (they wait while a session sits idle): Deploy Center's own go after an hour, a stop after an hour when a
# new prompt would carry it (after a day anyway); what you typed stays and says how old it is.
old="$tmp/oldmsg" obox="$tmp/oldmsg/control/inbox/old1.jsonl"; mkdir -p "$(dirname "$obox")"
ohook() { DEPLOYS_CONFIG="$old" hook '{"session_id":"old1","hook_event_name":"'"$1"'","tool_name":"Read","cwd":"/w/shop"}'; }
omsg() { ( umask 077; jq -cn --arg f "$1" --arg k "$2" --arg t "$3" --argjson at "$(($(date +%s) - $4))" '{at: $at, from: $f, kind: $k, text: $t}' >> "$obox" ); }
omsg deploy-center stop "halt-two-days" 172900
expect "old: a stop from two days ago denies nothing" "$(ohook PreToolUse)" ""
omsg auto note "go-on-nudge" 3700
omsg deploy-center note "my-note" 172900
out="$(ohook UserPromptSubmit | jq -r .hookSpecificOutput.additionalContext)"
expect "old: your own note says how old it is" "$(grep -c '^- (written 2 days ago) my-note$' <<<"$out")" "1"
expect "old: no old stop and no old nudge with it" "$(grep -c -e halt-two-days -e go-on-nudge -e 'stop what you are doing' <<<"$out")" "0"
expect "old: what was dropped is in the delivery log" "$(grep -c 'dropped as too old: .*halt-two-days.*go-on-nudge' "$old/control/delivered-old1.log")" "1"
omsg deploy-center stop "halt-before-prompt" 3700
expect "old: an hour-old stop does not go out with a new prompt" "$(ohook UserPromptSubmit):$([ -f "$obox" ] && echo kept || echo gone)" ":gone"
omsg deploy-center stop "halt-long-build" 3700
expect "old: an hour-old stop still ends a turn that runs" "$(ohook PreToolUse | jq -r .hookSpecificOutput.permissionDecision)" "deny"
omsg auto note "fresh-nudge" 60
expect "old: a fresh nudge arrives, without an age" "$(ohook PostToolUse | jq -r .hookSpecificOutput.additionalContext | tail -n 1)" "- fresh-nudge"
# A half-written line does not take the messages next to it with it; it is kept, not deleted.
omsg deploy-center note "before-the-broken-line" 10
printf '{"at": 1, "text": "half\n' >> "$obox"
expect "broken line: the other message still arrives" "$(ohook PostToolUse | jq -r .hookSpecificOutput.additionalContext | tail -n 1)" "- before-the-broken-line"
expect "broken line: kept aside" "$(grep -c '"half' "$obox.refused")" "1"
rm -f "$obox.refused"
# A turn that ends on a stop: a note typed beside it waits for the next prompt.
omsg deploy-center note "for-later" 10
omsg deploy-center stop "halt" 10
ohook Stop >/dev/null
expect "stop at turn end: the note stays" "$(jq -r .text "$obox" 2>/dev/null)" "for-later"
expect "stop at turn end: the note is not logged as delivered" "$(grep -c 'for-later' "$old/control/delivered-old1.log")" "0"
expect "stop at turn end: and arrives with the next prompt" "$(ohook UserPromptSubmit | jq -r .hookSpecificOutput.additionalContext | tail -n 1)" "- for-later"
"$D" control send "$sid" "typed" >/dev/null
expect "send: what you type is not marked automatic" "$(jq -r .from "$DEPLOYS_CONFIG/control/inbox/$sid.jsonl")" "deploy-center"
"$D" control unsend "$sid" >/dev/null

# show: one session, everything (read only)
hook '{"session_id":"'"$sid"'","hook_event_name":"Stop","stop_hook_active":true}' >/dev/null
sh="$("$D" control show shop --json)"
expect "show: the session by its folder" "$(jq -r '.session + " " + .state' <<<"$sh")" "$sid waiting"
expect "show: the last handover" "$(jq -r '.lastHandover.event' <<<"$sh")" "$(tail -n 1 "$DEPLOYS_CONFIG/control/delivered-$sid.log" | cut -f2)"
"$D" control send "$sid" "eins" >/dev/null; "$D" control send "$sid" "zwei" >/dev/null
st="$("$D" control show "$sid")"
expect "show: failed tool calls are counted" "$(jq -r '.failures' "$hb"):$(grep -c 'tool calls (1 failed)' <<<"$st")" "1:1"
expect "show: unread messages" "$(grep -c '^  unread     2 message' <<<"$st")" "1"
expect "show: the folder in the first line" "$(head -n 1 <<<"$st")" "$sid  shop  (/w/shop)"
expect "show: waiting for you" "$(grep -c '^  waiting    for you' <<<"$st")" "1"
"$D" control unsend "$sid" >/dev/null
expect "show: extra words are refused" "$("$D" control show "$sid" more >/dev/null 2>&1; echo $?)" "2"

# log: what was handed over, when and at which step (read only)
lg="$("$D" control log "$sid" --json)"
expect "log: every delivery is listed" "$(jq -r '.delivered | length' <<<"$lg")" "$(wc -l < "$DEPLOYS_CONFIG/control/delivered-$sid.log" | tr -d ' ')"
expect "log: the first was the note after a tool call" "$(jq -r '.delivered[0] | .event + " " + .text' <<<"$lg")" "PostToolUse kurz Status bitte"
expect "log: --last 1" "$("$D" control log "$sid" --last 1 --json | jq -r '.delivered | length')" "1"
expect "log: text list" "$("$D" control log abcd1234 | grep -c 'PostToolUse *kurz Status bitte')" "1"
expect "log: --last 0 is refused" "$("$D" control log "$sid" --last 0 >/dev/null 2>&1; echo $?)" "2"
mv "$DEPLOYS_CONFIG/control/delivered-$sid.log" "$tmp/dl"
expect "log: none yet" "$("$D" control log "$sid")" "abcd1234: nothing handed over yet."
mv "$tmp/dl" "$DEPLOYS_CONFIG/control/delivered-$sid.log"

kill "$fake" 2>/dev/null; wait "$fake" 2>/dev/null; fake=""
hook '{"session_id":"'"$sid"'","hook_event_name":"SessionEnd"}'
expect "ended" "$("$D" control list --json | jq -r '.[0].state')" "ended"
expect "cpu and mb: null when the session is gone" "$("$D" control list --json | jq -c '.[0] | [.cpu, .mb]')" "[null,null]"
"$D" control send "$sid" 'too late' >/dev/null 2>&1; expect "send to an ended session: refused" "$?" "1"
expect "send to an ended session: nothing queued" "$(cat "$DEPLOYS_CONFIG/control/inbox/$sid.jsonl" 2>/dev/null | grep -c 'too late')" "0"
expect "clean removes ended" "$("$D" control clean --days 0 --json | jq -r .removed)" "1"

# history: clean leaves one line per session it removes
h="$("$D" control history --json)"
expect "history: the cleaned session is remembered" "$(jq -r '.[0] | .session + " " + .cwd + " " + .how' <<<"$h")" "$sid /w/shop ended"
expect "show: a cleaned session from the history" "$("$D" control show abcd1234 | tail -n 1)" "  (from the history: its record was cleaned)"
expect "show --json: a cleaned session is marked" "$("$D" control show "$sid" --json | jq -r '.cleaned')" "true"
expect "show: an unknown session still says so" "$("$D" control show nosuchthing 2>&1 >/dev/null | grep -c 'No session')" "1"
expect "history: failed tool calls too" "$(jq -r '.[0].failures' <<<"$h")" "1"
expect "history: tool calls and prompts are counted" "$(jq -r '.[0] | [(.tools > 0), (.prompts >= 1)] | map(tostring) | join(" ")' <<<"$h")" "true true"
expect "history: only for the user" "$(stat -c %a "$DEPLOYS_CONFIG/control/history.jsonl" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/control/history.jsonl")" "600"
expect "history: text, one line" "$("$D" control history | grep -c 'abcd1234  shop ')" "1"
expect "history: --folder of another folder" "$("$D" control history --folder other | grep -c '^No ended session in other')" "1"
expect "history: --last 0 is refused" "$("$D" control history --last 0 >/dev/null 2>&1; echo $?)" "2"
expect "history --summary: per folder" "$("$D" control history --summary --json | jq -c 'map([.folder, .sessions, (.tools > 0)])')" '[["shop",1,true]]'
expect "history --summary: text" "$("$D" control history --summary --folder shop | tail -n 2 | head -n 1 | cut -c1-29)" "  shop            1 session, "
expect "history --summary: a total line" "$("$D" control history --summary | tail -n 1 | cut -c1-19)" "  total           1"
expect "history --days: today's session is in" "$("$D" control history --days 1 --json | jq length)" "1"
expect "history --csv: header and one line" "$("$D" control history --csv | cut -d, -f2 | head -n 2 | tr '\n' ' ')" '"folder" "shop" '
expect "history --summary --csv" "$("$D" control history --summary --csv | head -n 1)" '"folder","sessions","seconds","toolCalls","failures"'
for i in $(seq 1 505); do echo '{"session":"old'"$i"'","cwd":"/w/old","tools":1}'; done >> "$DEPLOYS_CONFIG/control/history.jsonl"
printf '{"session":"gone1234","cwd":"/w/old","pid":1,"startedAt":1,"lastAt":2,"state":"working"}' > "$DEPLOYS_CONFIG/control/sessions/gone1234.json"
"$D" control clean --days 0 >/dev/null
expect "history: kept to the last 500 lines" "$(wc -l < "$DEPLOYS_CONFIG/control/history.jsonl" | tr -d ' ')" "500"
expect "history --summary: the most time first" "$("$D" control history --summary --last 500 --json | jq -c 'map(.folder)')" '["old"]'
expect "history: a session that went without SessionEnd" "$("$D" control history --last 1 --json | jq -r '.[0].how')" "gone"

# end_tree on a made-up process list (pids above any real one; kill and sleep are stand-ins, nothing is signalled): after
# TERM, 1000002 went to a new process and 1000003 now runs something else; 1000001 and the orphaned 1000004 still live.
cat > "$tmp/endtree.sh" <<'SH'
. lib/x-control.sh
sleep() { :; }
kill() { echo "$1 $2" >> "$T/kills"; }
control_ps() {
  if [ ! -f "$T/seen" ]; then : > "$T/seen"
    printf '1000001\t1\t50\tbash -c t\n1000002\t1000001\t40\tsleep 9\n1000003\t1000001\t40\tnode a\n1000004\t1000001\t40\tnode b\n'
  else printf '1000001\t1\t50\tbash -c t\n1000002\t1\t0\tsleep 9\n1000003\t1\t40\tnode other\n1000004\t1\t40\tnode b\n'; fi
}
control_end_tree 1000001
rm -f "$T/seen"
control_end_tree 1999999
SH
T="$tmp" bash "$tmp/endtree.sh"
expect "end_tree: TERM to the call and all under it" "$(grep -c '^-TERM 10' "$tmp/kills")" "4"
expect "end_tree: KILL only to the same processes, never to a reused pid" "$(grep '^-KILL' "$tmp/kills" | cut -d' ' -f2 | tr '\n' ' ')" "1000001 1000004 "
expect "end_tree: a pid that is gone gets no signal" "$(grep -c 1999999 "$tmp/kills")" "0"

# alert: a notification that fails is not marked as told
cat > "$tmp/alert.sh" <<'SH'
. lib/x-control.sh
control_rows() { echo '[{"session":"s1","cwd":"/w/shop","state":"working","stuck":true,"reason":"r","lastAt":1}]'; }
af_notify() { return "$RC"; }
control_alert
SH
expect "alert: a failed notification is not reported as told" "$(DEPLOYS_CONFIG="$tmp/al" RC=1 bash "$tmp/alert.sh")" ""
expect "alert: a failed notification is tried again" "$(DEPLOYS_CONFIG="$tmp/al" RC=0 bash "$tmp/alert.sh")" "shop: r"
expect "alert: and only once after it went out" "$(DEPLOYS_CONFIG="$tmp/al" RC=0 bash "$tmp/alert.sh")" ""

echo; [ "$fails" = 0 ] && echo "All control tests passed." || { echo "$fails failed."; exit 1; }
