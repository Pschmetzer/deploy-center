#!/bin/bash
# Tests for `deploys control` (lib/x-control.sh) and the plugin hook integrations/claude-code/scripts/session-beacon.sh.
# A stand-in `claude` (a shell script of that name) runs the hook the way Claude Code would and starts a hung "test"
# (bash -c 'sleep 600; true'). No network, no real Claude Code. Run: tests/control-tests.sh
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
EOF
# A process whose executable is named claude (a link to bash), as the hook looks for the executable, not its args.
ln -s /bin/bash "$tmp/bin/claude"
"$tmp/bin/claude" "$tmp/fake.sh" & fake=$!
sleep 1.5

hb="$DEPLOYS_CONFIG/control/sessions/$sid.json"
expect "heartbeat written" "$([ -f "$hb" ] && echo yes)" "yes"
expect "heartbeat only for the user" "$(stat -f %Lp "$hb" 2>/dev/null || stat -c %a "$hb")" "600"
expect "pid is the claude process" "$(jq -r .pid "$hb")" "$fake"
# Never go on with a wrong pid: abort would end calls of whatever Claude Code runs this test.
[ "$(jq -r .pid "$hb")" = "$fake" ] || { echo "Stopping: the heartbeat names another process."; exit 1; }
expect "bash call recorded, newline folded" "$(jq -r .bash.command "$hb")" "npx vitest run"
expect "folder" "$(jq -r .cwd "$hb")" "/w/shop"

j="$("$D" control list --json --stuck-min 0)"
expect "listed as working" "$(jq -r '.[0].state' <<<"$j")" "working"
expect "stuck at threshold 0" "$(jq -r '.[0].stuck' <<<"$j")" "true"
expect "the hung call is found" "$(jq -r '.[0].calls | length' <<<"$j")" "1"
expect "not stuck at 20 min" "$("$D" control list --json | jq -r '.[0].stuck')" "false"

expect "resolve by folder" "$("$D" control send shop 'kurz Status bitte' --json | jq -r .session)" "$sid"
box="$DEPLOYS_CONFIG/control/inbox/$sid.jsonl"
expect "inbox only for the user" "$(stat -f %Lp "$box" 2>/dev/null || stat -c %a "$box")" "600"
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
pgrep -f "sleep 600" >/dev/null && ok "hung call still runs" || fail "hung call still runs" "ended without --yes"
"$D" control abort abcd1234 --min-age 0 --yes --note "nimm --run" >/dev/null
sleep 0.5
pgrep -f "sleep 600" >/dev/null && fail "abort --yes ends the call" "still running" || ok "abort --yes ends the call"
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
expect "stop clears the bash call" "$(jq -r .bash "$hb")" "null"
expect "folder kept when the input has none" "$(jq -r .cwd "$hb")" "/w/shop"

# A file someone else could write is not delivered.
"$D" control send "$sid" "x" >/dev/null; chmod 666 "$box"
expect "world-writable inbox is dropped" "$(hook '{"session_id":"'"$sid"'","hook_event_name":"PostToolUse"}')" ""
expect "and removed" "$([ -f "$box" ] && echo left || echo gone)" "gone"

expect "unknown session" "$("$D" control send nosuchthing hi 2>&1 >/dev/null | grep -c 'No session')" "1"
expect "bad session word" "$("$D" control send 'a;b' hi >/dev/null 2>&1; echo $?)" "2"

kill "$fake" 2>/dev/null; wait "$fake" 2>/dev/null; fake=""
hook '{"session_id":"'"$sid"'","hook_event_name":"SessionEnd"}'
expect "ended" "$("$D" control list --json | jq -r '.[0].state')" "ended"
expect "clean removes ended" "$("$D" control clean --days 0 --json | jq -r .removed)" "1"

echo; [ "$fails" = 0 ] && echo "All control tests passed." || { echo "$fails failed."; exit 1; }
