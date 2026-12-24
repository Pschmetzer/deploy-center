#!/bin/bash
# Tests for `deploys control nudge` (lib/x-control.sh): sessions that turn in circles or stand still; one whose turn
# ended is left alone. Made-up heartbeats and transcripts, one stand-in process for "alive"; no Claude Code, no network.
# Run: tests/control-nudge-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; live=""
trap '[ -n "$live" ] && kill "$live" 2>/dev/null; rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG/control/sessions"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
D="$PWD/deploys"
sleep 600 & live=$!
now="$(date +%s)"
S="$DEPLOYS_CONFIG/control/sessions"

# transcripts: an assistant line per message, as Claude Code writes them
say() { jq -cn --arg t "$1" '{type: "assistant", message: {content: [{type: "text", text: $t}]}}'; }
call() { jq -cn --arg c "$1" '{type: "assistant", message: {content: [{type: "tool_use", name: "Bash", input: {command: $c}}]}}'; }
beat() {  # beat <id> <state> <transcript> <lastAt> [extra JSON]
  local x="${5:-}"; [ -n "$x" ] || x="{}"   # bash 3.2 keeps the backslash of ${5:-{\}}
  jq -cn --arg s "$1" --arg st "$2" --arg tp "$3" --argjson at "$4" --argjson pid "$live" --argjson x "$x" \
    '{session: $s, cwd: "/w/\($s)", transcript: $tp, pid: $pid, startedAt: ($at - 60), lastAt: $at, state: $st, tools: 9} + $x' > "$S/$1.json"
}

{ say "Done with the parser."; say "Next I will wire it into the CLI."; } > "$tmp/idle.jsonl"
{ say "Two ways to go."; say "Soll ich die alte Datei löschen oder behalten?"; } > "$tmp/ask.jsonl"
{ say "Running tests."; for _ in 1 2 3 4; do call "npm test"; done; } > "$tmp/loop.jsonl"
{ say "x"; for _ in 1 2 3 4; do call "npm test"; call "cat log"; done; } > "$tmp/pingpong.jsonl"
say "Working." > "$tmp/fine.jsonl"
beat idle1111 waiting "$tmp/idle.jsonl" $((now - 1200)) "{\"waitingSince\": $((now - 1200))}"
beat ask22222 waiting "$tmp/ask.jsonl" $((now - 1200)) "{\"waitingSince\": $((now - 1200))}"
beat perm3333 working "$tmp/fine.jsonl" $((now - 1200)) "{\"asking\": {\"kind\": \"permission\", \"since\": $((now - 1200))}}"
beat loop4444 working "$tmp/loop.jsonl" $((now - 5))
beat ping5555 working "$tmp/pingpong.jsonl" $((now - 5))
beat fine6666 working "$tmp/fine.jsonl" $((now - 5))
beat done7777 ended "$tmp/idle.jsonl" $((now - 1200))

j="$("$D" control nudge --json)"
expect "without --yes nothing is done" "$(jq -r .done <<<"$j")" "false"
expect "the sessions to nudge, not the one whose turn ended" "$(jq -r '[.nudges[] | .session] | sort | join(" ")' <<<"$j")" "loop4444 ping5555"
case "$(jq -r '.nudges[] | select(.session == "loop4444") | .why' <<<"$j")" in *"npm test"*) ok "the circle names the call" ;; *) fail "the circle names the call" "$j" ;; esac
expect "nothing written yet" "$(ls "$DEPLOYS_CONFIG/control/inbox" 2>/dev/null | wc -l | tr -d ' ')" "0"

# the facts of one transcript
f="$(bash -c '. lib/x-control.sh; control_transcript_facts "$1" 4' _ "$tmp/ask.jsonl")"
expect "a German question counts as asking the user" "$(jq -r .asksUser <<<"$f")" "true"
f="$(bash -c '. lib/x-control.sh; control_transcript_facts "$1" 4' _ "$tmp/nothere.jsonl")"
expect "a missing transcript says nothing" "$f" "{}"

out="$("$D" control nudge --yes)"
case "$out" in Nudged:*) ok "with --yes it nudges" ;; *) fail "with --yes it nudges" "$out" ;; esac
expect "a message in the inbox of the circling one" "$(jq -r .kind "$DEPLOYS_CONFIG/control/inbox/loop4444.jsonl")" "note"
expect "none for the one whose turn ended" "$([ -e "$DEPLOYS_CONFIG/control/inbox/idle1111.jsonl" ] && echo yes || echo no)" "no"
expect "it is marked as written by Deploy Center (dropped when old)" "$(jq -r .from "$DEPLOYS_CONFIG/control/inbox/loop4444.jsonl")" "auto"
expect "none for the one that asks" "$([ -e "$DEPLOYS_CONFIG/control/inbox/ask22222.jsonl" ] && echo yes || echo no)" "no"
expect "none for the permission question" "$([ -e "$DEPLOYS_CONFIG/control/inbox/perm3333.jsonl" ] && echo yes || echo no)" "no"
expect "the same cause only once" "$("$D" control nudge --json | jq '.nudges | length')" "0"

# still no step 31 minutes after the nudge: standstill, into the journal, told once
jq -c 'with_entries(.value.at -= 1860)' "$DEPLOYS_CONFIG/control/nudged.json" > "$tmp/n" && mv "$tmp/n" "$DEPLOYS_CONFIG/control/nudged.json"
# loop4444 made a step since its nudge; the others did not
jq -c --argjson at "$((now + 1))" '.lastAt = $at' "$S/loop4444.json" > "$tmp/b" && mv "$tmp/b" "$S/loop4444.json"
j="$("$D" control nudge --yes --json)"
expect "standstill after the nudge, not for one that moved" "$(jq -r '[.nudges[] | select(.action == "standstill") | .session] | sort | join(" ")' <<<"$j")" "ping5555"
expect "the standstill is in the journal" "$(find "$tmp" -name journal.jsonl -exec cat {} + 2>/dev/null | jq -s '[.[] | select(.result == "stalled")] | length')" "1"
expect "a standstill only once" "$("$D" control nudge --json | jq '[.nudges[] | select(.action == "standstill")] | length')" "0"

out="$("$D" control send idle1111 "status?")"
case "$out" in *"only once you type there"*) ok "send: a session whose turn ended is said to read it later" ;; *) fail "send: a session whose turn ended is said to read it later" "$out" ;; esac
case "$("$D" control send fine6666 "status?")" in *"at its next step"*) ok "send: a working session reads it at its next step" ;; *) fail "send: a working session reads it at its next step" "" ;; esac
expect "send --json says it" "$("$D" control send idle1111 --json "status?" | jq .waiting)" "true"
expect "list marks the unread message of a waiting one" "$("$D" control list | grep -c 'idle1111.*read only once you type there')" "1"
expect "--idle-min of an old script is still taken" "$("$D" control nudge --idle-min 1 >/dev/null 2>&1; echo $?)" "0"

expect "--loop below 2 is refused" "$("$D" control nudge --loop 1 >/dev/null 2>&1; echo $?)" "2"

# --on-stop: the plugin hook lets a turn that announced its next step go on, once, and only then
B="$PWD/integrations/claude-code/scripts/session-beacon.sh"
stop() { jq -cn --arg tp "$1" --argjson a "${2:-false}" '{session_id: "stop9999", hook_event_name: "Stop", cwd: "/w/x", transcript_path: $tp, stop_hook_active: $a}' | DEPLOYS_SESSION_CONTROL=1 "$B"; }
expect "off by default: the turn ends" "$(stop "$tmp/idle.jsonl")" ""
"$D" control nudge --on-stop on >/dev/null
expect "on: an announced next step goes on" "$(stop "$tmp/idle.jsonl" | jq -r .decision)" "block"
expect "never twice in a row" "$(stop "$tmp/idle.jsonl" true)" ""
expect "a question to the user ends the turn" "$(stop "$tmp/ask.jsonl")" ""
expect "a plain end ends the turn" "$(stop "$tmp/fine.jsonl")" ""
"$D" control nudge --on-stop off >/dev/null
expect "off again" "$(stop "$tmp/idle.jsonl")" ""

# a hung call: only its own process is ended, not a dev server started before it, and nothing when none matches
abort_run() {  # abort_run <heartbeat command>
  CMD="$1" bash -c '. lib/x-control.sh
    control_rows() { jq -nc --arg c "$CMD" "[{session: \"hang\", state: \"working\", stuck: true, alive: true, reason: \"slow\", bashS: 1500,
      bash: {command: \$c, since: 1}, calls: [{pid: 11, ageS: 9000, command: \"npm run dev\"},
      {pid: 12, ageS: 1501, command: \"\u0027npm test < /dev/null | tail -5\u0027 && pwd -P\"},
      {pid: 13, ageS: 900, command: \"sleep 900\"}]}]"; }
    control_end_tree() { echo "end $1" >&2; }
    control_send() { echo "send $3" >&2; }
    CONTROL_DIR="$1"; control_nudge 1 10 4 30 >/dev/null' _ "$tmp/abort-$2" 2>&1; }
o="$(abort_run "npm test | tail -5" a)"
expect "nudge ends only the hung call" "$(grep '^end' <<<"$o")" "end 12"
o="$(abort_run "make release" b)"
expect "no process matches: nothing ended" "$(grep -c '^end' <<<"$o")" "0"
case "$o" in *"ended nothing"*) ok "no process matches: told" ;; *) fail "no process matches: told" "$o" ;; esac

[ "$fails" = 0 ] && echo "control nudge: all passed" || { echo "control nudge: $fails failed"; exit 1; }
