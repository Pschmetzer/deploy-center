#!/bin/bash
# Tests for best-account, waiting-sessions, the git check of cloud-move, start-day and fix-job: made-up accounts,
# sessions and repos in a temporary folder. Nothing real is read. Run: bash tests/sessionflow-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
fn() { bash -c ". lib/$1; shift; \"\$@\"" _ "$@"; }

# best-account: the least used week wins, not the soonest reset; a full or blocked one never
list='[{"name":"a","active":true,"ready":true,"usage":{"week":0.6,"resetsAt":1000}},
       {"name":"b","active":false,"ready":true,"usage":{"week":0.2,"resetsAt":5000}},
       {"name":"c","active":false,"ready":false,"usage":{"week":0.0,"resetsAt":9000}},
       {"name":"d","active":false,"ready":true,"usage":{"week":0.2,"resetsAt":3000}}]'
p="$(printf '%s' "$list" | fn x-best-account.sh bestacct_pick)"
expect "best-account: most room, tie to the sooner reset" "$(jq -r .best <<<"$p")" d
expect "best-account: free percent" "$(jq -c '[.accounts[] | select(.name == "a") | .freePct]' <<<"$p")" '[40]'
expect "best-account: none ready" "$(printf '[{"name":"x","ready":false,"usage":{"week":1}}]' | fn x-best-account.sh bestacct_pick | jq -c .best)" null
expect "best-account: text names it" "$(printf '%s' "$p" | fn x-best-account.sh bestacct_print | grep -c 'Start new sessions with the account d')" 1

# waiting-sessions: archive when every PR is merged/closed, nudge with a heartbeat, else open
snap='{"accounts":[{"label":"Acc 1","id":"acct-1","sessions":[
  {"id":"local_aaa","state":"waiting","title":"Done one","folder":"w","idleMin":90,"pinned":false,"pids":[],"prs":[{"number":5,"state":"MERGED"}]},
  {"id":"local_bbb","state":"waiting","title":"Live one","folder":"w","idleMin":10,"pinned":false,"pids":[42],"prs":[{"number":6,"state":"OPEN"}]},
  {"id":"local_ccc","state":"waiting","title":"Asks","folder":"w","idleMin":10,"pinned":false,"pids":[43],"prs":[]},
  {"id":"local_ddd","state":"done","title":"Not waiting","folder":"w","idleMin":10,"pinned":false,"pids":[],"prs":[]},
  {"id":"local_eee","state":"waiting","title":"Pinned","folder":"w","idleMin":10,"pinned":true,"pids":[],"prs":[{"number":7,"state":"CLOSED"}]},
  {"id":"local_fff","state":"waiting","title":"Turn ended","folder":"w","idleMin":10,"pinned":false,"pids":[44],"prs":[]}]}]}'
beats='[{"session":"s-b","pid":42,"entrypoint":"claude-desktop","state":"working","lastAt":1},
        {"session":"s-f","pid":44,"entrypoint":"claude-desktop","state":"waiting","lastAt":1},
        {"session":"s-c","pid":43,"entrypoint":"claude-desktop","state":"waiting","lastAt":1,"asking":{"kind":"permission"}}]'
r="$(fn x-waiting-sessions.sh wsess_list "$snap" "$beats")"
expect "waiting: six rows minus the done one" "$(jq length <<<"$r")" 5
expect "waiting: suggestions" "$(jq -c '[.[] | {(.id): .suggest}] | add' <<<"$r")" '{"local_aaa":"archive","local_bbb":"nudge","local_ccc":"open","local_eee":"open","local_fff":"open"}'
expect "waiting: accountId kept for the archive queue" "$(jq -r '.[] | select(.id == "local_aaa") | .accountId' <<<"$r")" acct-1
expect "waiting: control id of the nudge" "$(jq -r '.[] | select(.id == "local_bbb") | .control' <<<"$r")" s-b
# all merged, but it asks: never archived, never nudged
ask='{"accounts":[{"label":"Acc 1","id":"acct-1","sessions":[
  {"id":"local_q","state":"waiting","title":"Permission","folder":"w","idleMin":1,"pinned":false,"pids":[43],"prs":[{"number":5,"state":"MERGED"}]},
  {"id":"local_w","state":"waiting","title":"Waits","folder":"w","idleMin":1,"pinned":false,"awaiting":true,"pids":[],"prs":[{"number":5,"state":"MERGED"}]},
  {"id":"local_n","state":"waiting","title":"Open task","folder":"w","idleMin":1,"pinned":false,"needsAction":true,"pids":[42],"prs":[{"number":5,"state":"MERGED"}]}]}]}'
expect "waiting: a session that asks is opened" "$(fn x-waiting-sessions.sh wsess_list "$ask" "$beats" | jq -c '[.[].suggest]')" '["open","open","open"]'

# cloud-move: the git check before a move
git init -q "$tmp/up.git" --bare; git init -q "$tmp/w"; git -C "$tmp/w" -c user.email=a@b.c -c user.name=t commit -q --allow-empty -m one
expect "git check: no upstream" "$(fn x-cloud-move.sh cloudmove_gitstate "$tmp/w" | jq -c '[.noUpstream, .ready]')" '[true,false]'
git -C "$tmp/w" remote add origin "$tmp/up.git"; git -C "$tmp/w" push -q -u origin HEAD 2>/dev/null
expect "git check: pushed and clean" "$(fn x-cloud-move.sh cloudmove_gitstate "$tmp/w" | jq -c '[.dirty, .unpushed, .ready]')" '[0,0,true]'
echo x > "$tmp/w/f"; git -C "$tmp/w" add f; git -C "$tmp/w" -c user.email=a@b.c -c user.name=t commit -q -m two; echo y > "$tmp/w/g"
expect "git check: unpushed and dirty" "$(fn x-cloud-move.sh cloudmove_gitstate "$tmp/w" | jq -c '[.dirty, .unpushed, .ready]')" '[1,1,false]'

# a local upstream is no proof of a push; an empty folder and untracked files
git -C "$tmp/w" checkout -q -b feat; git -C "$tmp/w" branch -q --set-upstream-to=master feat 2>/dev/null || git -C "$tmp/w" branch -q --set-upstream-to=main feat 2>/dev/null
expect "git check: local upstream is not a push" "$(fn x-cloud-move.sh cloudmove_gitstate "$tmp/w" | jq -c .ready)" false
expect "git check: empty folder is unknown" "$(fn x-cloud-move.sh cloudmove_gitstate "" | jq -c .ready)" null
mkdir -p "$tmp/n"; git init -q "$tmp/n/r"; mkdir "$tmp/n/r/d"; echo a > "$tmp/n/r/d/a"; echo b > "$tmp/n/r/d/b"
expect "git check: untracked files counted one by one" "$(fn x-cloud-move.sh cloudmove_gitstate "$tmp/n/r" | jq -c .dirty)" 2

# start-day and fix-job: they only read; no failed build with no platform data
sd="$(bash ./deploys start-day --json 2>/dev/null)"
expect "start-day: json keys" "$(jq -c 'keys' <<<"$sd")" '["bestAccount","failedBuilds","incomplete","signIns"]'
expect "start-day: text says nothing was started" "$(bash ./deploys start-day 2>/dev/null | tail -n 1)" "Nothing was deployed or started."
bash ./deploys fix-job vercel nope >/dev/null 2>&1; rc=$?; if [ "$rc" != 0 ]; then ok "fix-job: nothing failed or unreadable, not 0"; else fail "fix-job: exit" "$rc"; fi
bash ./deploys fix-job >/dev/null 2>&1; expect "fix-job: usage, exit 2" "$?" 2

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
