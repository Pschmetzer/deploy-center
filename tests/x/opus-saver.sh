#!/bin/bash
# deploys opus-saver with made-up sessions: who is asked to use Sonnet, what counts as switched, and the way back.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOTIFY=0
fx="$tmp/fx"; base="$tmp/desktop"; live="$tmp/live"; beats="$DEPLOYS_CONFIG/control/sessions"
mkdir -p "$fx" "$base/acc/org" "$live" "$beats"
export DEPLOYS_DESKTOP_SESSIONS_FIXTURE="$fx" DEPLOYS_DESKTOP_SESSIONS_BASE="$base" DEPLOYS_LOCAL_SESSIONS_DIR="$live"
export DEPLOYS_DESKTOP_SESSIONS_NOW=2000000
echo '{"lastKnownAccountUuid":"aaaaaaaa-0000"}' > "$fx/app_config.json"
echo '{"oauthAccount":{"accountUuid":"aaaaaaaa-0000","emailAddress":"a@example.com"}}' > "$fx/claude.json"
# half of the week is over
usage() { jq -nc --argjson w "$1" '{"a@example.com":{week:$w, resetsAt:2302400, at:1999000}}' > "$DEPLOYS_CONFIG/claude-usage.json"; }
desk() {  # desk <id> <title> <model> [starred]
  jq -nc --arg t "$2" --arg m "$3" --argjson s "${4:-false}" '{title:$t, model:$m, isStarred:$s}' > "$base/acc/org/local_$1.json"; }
session() {  # session <id> <pid> <title> <model> <status> [starred]
  desk "$1" "$3" "$4" "${6:-false}"
  jq -nc --argjson p "$2" --arg h "local_$1" --arg s "$5" '{pid:$p, hostSessionId:$h, status:$s}' > "$live/$2.json"
  echo "$2" >> "$fx/alive"
  jq -nc --arg s "$1" --argjson p "$2" --arg t "$tmp/$1.jsonl" '{session:$s, pid:$p, entrypoint:"claude-desktop", state:"waiting", lastAt:1, transcript:$t}' > "$beats/$1.json"
}
red() {  # red <file> <error> <timestamp>
  jq -nc --arg t "$3" '{timestamp:$t, message:{content:[{type:"tool_use", id:"x", name:"Bash", input:{command:"npx vitest run a.test.ts"}}]}}' >> "$1"
  jq -nc --arg t "$3" --arg e "$2" '{timestamp:$t, message:{content:[{type:"tool_result", tool_use_id:"x", is_error:true, content:$e}]}}' >> "$1"
}
opus=claude-opus-5-5
session ok 101 "Footer links" "$opus" idle
session busy 102 "Header" "$opus" busy
session star 103 "Pricing page" "$opus" idle true
session arch 104 "Architektur der Warteschlange" "$opus" idle
session mig 105 "Database migration for orders" "$opus" idle
session hunt 106 "Login page" "$opus" idle
session son 107 "Docs" claude-sonnet-5-5 idle
red "$tmp/hunt.jsonl" "boom" 1970-01-20T00:00:00.000Z; red "$tmp/hunt.jsonl" "boom" 1970-01-20T00:01:00.000Z
run() { cli opus-saver "$@"; }
inbox() { ls "$DEPLOYS_CONFIG/control/inbox" 2>/dev/null | tr '\n' ' '; }

usage 0.55
expect "within 10 points: nothing to ask" "$(run --json | jq -r '.level + " " + (.would|length|tostring)')" "between 0"
usage 0.65
expect "ahead of schedule: only the plain idle one" "$(run --json | jq -r '.would|join(",")')" "Footer links"
expect "a list sends nothing" "$(inbox)" ""
run --yes >/dev/null 2>&1
expect "asked" "$(inbox)" "ok.jsonl "
has "the note keeps the advisor" "$(cat "$DEPLOYS_CONFIG/control/inbox/ok.jsonl")" "team:entscheidung"
expect "not switched by asking" "$(run status --json | jq -r '"\(.asked) \(.switched) \(.since)"')" "1 0 2000000"
has "journaled" "$(cat "$DEPLOYS_JOURNAL")" "Asked to switch to Sonnet"
run --yes >/dev/null 2>&1
expect "asked once" "$(grep -c . "$DEPLOYS_CONFIG/control/inbox/ok.jsonl")" 1
desk ok "Footer links" claude-sonnet-5-5
expect "switched once the desktop file says so" "$(run status --json | jq .switched)" 1

# two red checks after the switch
red "$tmp/ok.jsonl" "one" 1970-01-25T00:00:00.000Z; red "$tmp/ok.jsonl" "two" 1970-01-25T00:01:00.000Z
run --yes >/dev/null 2>&1
has "asked back after red checks" "$(tail -n 1 "$DEPLOYS_CONFIG/control/inbox/ok.jsonl")" "back to $opus"
desk ok "Footer links" "$opus"; : > "$tmp/ok.jsonl"
run --yes >/dev/null 2>&1
expect "not sent to Sonnet again" "$(grep -c . "$DEPLOYS_CONFIG/control/inbox/ok.jsonl")" 2

# back to Opus under schedule
session two 108 "Cart" "$opus" idle
run --yes >/dev/null 2>&1; desk two "Cart" claude-sonnet-5-5
usage 0.40
run --yes >/dev/null 2>&1
has "asked back under schedule" "$(tail -n 1 "$DEPLOYS_CONFIG/control/inbox/two.jsonl")" "under schedule"
expect "no longer saving" "$(run status --json | jq -r .since)" null
usage 0.72
expect "over 70 percent" "$(run status --json | jq -r .level)" over
expect "on by default" "$(run status --json | jq -r .on)" true
run off >/dev/null
expect "switch" "$(run status --json | jq -r .on)" false
has "off asks nobody" "$(run --yes)" "is off"
# The text to a session is honest about who switched it on: the default is not "the user".
dd="$(lib_text() { DEPLOYS_LIB=1 bash -c 'SELF="$PWD/deploys"; . ./deploys; '"$1"; }; lib_text 'opussaver_text_down')"
expect "default: not 'turned on by the user'" "$(grep -c "turned on by the user" <<<"$dd") $(grep -c "default setting, switch off with deploys opus-saver off" <<<"$dd")" "0 1"
echo '{"opusSaver":true}' > "$tmp/ds.json"
expect "explicit true: says the user" "$(DSESS_CONF="$tmp/ds.json" DEPLOYS_LIB=1 bash -c 'SELF="$PWD/deploys"; . ./deploys; DSESS_CONF="'"$tmp"'/ds.json"; opussaver_text_down' | grep -c "turned on by the user")" 1
# --json only lists: with --yes it is refused, not silently ignored
rc=0; run --yes --json >/dev/null 2>&1 || rc=$?; expect "--yes with --json is refused" "$rc" 2
exit "$fails"
