#!/bin/bash
# deploys questions: made-up sessions and transcripts; nothing sent.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/projects/p"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

say() { jq -nc --arg t "$1" '{type:"assistant",message:{id:"m1",content:[{type:"text",text:$t}]}}'; }
say $'I changed the cart.\n\nShould I also change the checkout?' > "$tmp/projects/p/aaa.jsonl"
jq -nc '{type:"assistant",message:{id:"m2",content:[{type:"tool_use",name:"AskUserQuestion",input:{questions:[{question:"Which one?",options:[{label:"A"},{label:"B"}]}]}}]}}' > "$tmp/projects/p/bbb.jsonl"
say 'Done.' > "$tmp/projects/p/ccc.jsonl"
{ say 'Shall I go on?'; echo '{"type":"user","message":{"content":"yes"}}'; } > "$tmp/projects/p/ddd.jsonl"
expect "a question in text" "$(lib questions_of aaa | jq -r .text)" "Should I also change the checkout?"
expect "a choice" "$(lib questions_of bbb | jq -c '[.kind, .options]')" '["choice",["A","B"]]'
expect "no question" "$(lib questions_of ccc)" ""
expect "answered" "$(lib questions_of ddd)" ""

snapfix='{"accounts":[{"sessions":[{"id":"local_1","title":"Cart","folder":"shop","state":"open","idleMin":6,"pids":[],"cli":["aaa"]},{"id":"local_2","title":"Pick","folder":"shop","state":"waiting","idleMin":60,"pids":[],"cli":["bbb"]},{"id":"local_3","title":"x","folder":"shop","state":"running","idleMin":0,"pids":[],"cli":["aaa"]}]}]}'
out="$( export DEPLOYS_LIB=1; . ./deploys; dsess_snapshot() { echo "$snapfix"; }; x_questions_main --json )"
expect "the stack, longest wait first" "$(jq -c '[[.questions[].id], .waitingHours]' <<<"$out")" '[["local_2","local_1"],1.1]'
out="$( DEPLOYS_LIB=1; . ./deploys; dsess_snapshot() { echo "$snapfix"; }; x_questions_main --answer local_1 "yes" )"
expect "no answer without --yes" "$out" "Nothing is sent without --yes."
# an answer is only kept: it says so, fills the clipboard, opens the session, and shows as unread
mkdir -p "$tmp/bin"
printf '#!/bin/bash\ncat > "%s/clip"\n' "$tmp" > "$tmp/bin/pbcopy"
printf '#!/bin/bash\necho "$*" >> "%s/opened"\n' "$tmp" > "$tmp/bin/open"
chmod +x "$tmp/bin/pbcopy" "$tmp/bin/open"
snapsend='{"accounts":[{"sessions":[{"id":"local_1","title":"Cart","folder":"shop","state":"open","idleMin":6,"pids":[42],"cli":["aaa"],"openUrl":"claude://claude.ai/epitaxy/local_1"}]}]}'
send() { ( PATH="$tmp/bin:$PATH"; export DEPLOYS_LIB=1; . ./deploys; dsess_snapshot() { echo "$snapsend"; }; wsess_beats() { echo '[{"pid":42,"session":"aaa","state":"idle","lastAt":1}]'; }; x_questions_main "$@" ); }
out="$(send --answer local_1 "yes please" --yes)"
case "$out" in *"reads it only once you send something there"*) echo "ok   says it waits" ;; *) echo "FAIL says it waits: $out"; fails=$((fails+1)) ;; esac
expect "the answer is on the clipboard" "$(cat "$tmp/clip" 2>/dev/null)" "yes please"
expect "the session is opened" "$(cat "$tmp/opened" 2>/dev/null)" "claude://claude.ai/epitaxy/local_1"
expect "listed as not read yet" "$(send --json | jq -c '[.questions[].unread]')" '[true]'
exit "$fails"
