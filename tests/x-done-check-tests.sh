#!/bin/bash
# deploys done-check: made-up sessions, a made-up repository; nothing online, nothing sent.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

g() { git -c user.name=t -c user.email=t@users.noreply.github.com -c init.defaultBranch=main "$@"; }
g init -q --bare "$tmp/origin.git"
g clone -q "$tmp/origin.git" "$tmp/shop" 2>/dev/null
( cd "$tmp/shop" && g commit -qm one --allow-empty && g push -q origin HEAD:main )
expect "clean" "$(lib done_check_git "$tmp/shop")" "0 0 0 main"
( cd "$tmp/shop" && g switch -qc feature && g commit -qm two --allow-empty && touch new.txt )
expect "dirty, unpushed, ahead" "$(lib done_check_git "$tmp/shop")" "1 1 1 feature"
expect "no git folder" "$(lib done_check_git "$tmp")" ""
claims() { lib done_check_claims "$1" && echo yes || echo no; }
expect "claims done" "$(claims 'All done and pushed.')" "yes"
expect "claims done, German" "$(claims 'Fertig, der PR ist offen.')" "yes"
expect "not done yet" "$(claims 'This is not done yet.')" "no"
expect "a word inside a word" "$(claims 'abandoned it')" "no"

snapfix="$(jq -nc --arg c "$tmp/shop" '{accounts:[{sessions:[{id:"local_1", title:"Cart", cwd:$c, folder:"shop", state:"open", idleMin:5, prs:[], pids:[], cli:["abc"]},
  {id:"local_2", title:"busy", cwd:$c, folder:"shop", state:"running", idleMin:0, prs:[], pids:[], cli:[]}]}]}')"
mkdir -p "$tmp/projects/p"; printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}' > "$tmp/projects/p/abc.jsonl"
out="$( DEPLOYS_LIB=1 . ./deploys; dsess_snapshot() { echo "$snapfix"; }; export DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"; rc=0; x_done_check_main --json 2>&1 || rc=$?; echo "rc=$rc" )"
expect "the resting session is listed with its problems" "$(sed -n 1p <<<"$out" | jq -c '[.claimedNotDone, (.sessions | length), .sessions[0].claimsDone, .sessions[0].problems]')" \
  '[1,1,true,["1 file(s) not committed","1 commit(s) not pushed","commits but no pull request"]]'
expect "exit 1" "$(sed -n '$p' <<<"$out")" "rc=1"
# --nudge --json: an object, with and without --yes. control_send is a stand-in: nothing is written for a real session.
nudge() { ( DEPLOYS_LIB=1 . ./deploys; dsess_snapshot() { echo "$snapfix"; }; export DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
  wsess_beats() { echo '[{"pid":7,"session":"s-1","state":"working"}]'; }; control_send() { :; }; control_rests() { [ "$REST" = 1 ]; }
  x_done_check_main --nudge --json "$@" ); }
snapfix="$(jq -c '.accounts[0].sessions[0].pids = [7]' <<<"$snapfix")"
expect "--nudge --json without --yes" "$(nudge | jq -c '[.confirmed, .sent, .waiting, [.wouldSend[].title]]')" '[false,[],[],["Cart"]]'
expect "--nudge --json: sent" "$(REST=0 nudge --yes | jq -c '[.confirmed, [.sent[] | .session], .waiting]')" '[true,["s-1"],[]]'
expect "--nudge --json: waiting" "$(REST=1 nudge --yes | jq -c '[.confirmed, .sent, [.waiting[] | .title]]')" '[true,[],["Cart"]]'
exit "$fails"
