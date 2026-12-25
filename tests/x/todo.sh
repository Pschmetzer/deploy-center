#!/bin/bash
# deploys todo (lib/x-todo.sh): own points, what the list finds by itself, ticking off, and what an unreadable source leaves.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 DEPLOYS_LIB=1
# shellcheck source=/dev/null
. ./deploys
set +e
n() { x_todo_main list --json | jq -c "$1"; }
x_todo_main add "Enter SMTP_PASS" --project ads --url https://example.com/env >/dev/null
x_todo_main add "Enter SMTP_PASS" --project ads >/dev/null
expect "add: the same open point twice is one" "$(n '[.open, .items[0].id, .items[0].url]')" '[1,"1","https://example.com/env"]'
expect "add: a key never gets into the list" "$(x_todo_main add "use sk-ant-api03-abcdefghijklmnop1234" >/dev/null; n '[.items[] | select(.text | test("abcdefgh"))] | length')" "0"
expect "add: only https addresses" "$( (x_todo_main add x --url javascript:1) >/dev/null 2>&1; echo $?)" "2"
x_todo_main tick 2 >/dev/null; x_todo_main tick 1 >/dev/null
expect "tick: off the list, kept under --all" "$(n .open):$(x_todo_main list --all --json | jq '.items | length')" "0:2"
x_todo_main undo 1 >/dev/null
expect "undo: back again" "$(n .open)" "1"
expect "tick: an unknown id is said" "$( (x_todo_main tick 99) >/dev/null 2>&1; echo $?)" "1"

jq -nc '{next:3, projects:{}, issues:[{id:1, project:"render:api", title:"Redis is gone", status:"open", fixStatus:"clean", tries:1, advice:"- set REDIS_URL"}, {id:2, project:"render:api", title:"being fixed", status:"open", fixStatus:"pr", tries:1}]}' > "$LE_FILE"
REV='[{"id":"pr-a-b-4","kind":"review","text":"Fix","project":"a/b","url":"https://example.com/4","note":null}]'
todo_reviews() { [ -n "$REV" ] && echo "$REV"; }; todo_logins() { echo '[]'; }
todo_refresh
expect "refresh: errors only a person can settle, with what to do, and reviews" "$(n '[.items[] | select(.kind != "own") | [.id, .note]] | sort')" '[["live-1","- set REDIS_URL"],["pr-a-b-4",null]]'
x_todo_main tick live-1 >/dev/null; x_todo_main tick pr-a-b-4 >/dev/null
expect "tick: a live error is resolved with it" "$(jq -c '[.issues[] | .status]' "$LE_FILE")" '["resolved","open"]'
todo_refresh; expect "tick: a review ticked off stays away" "$(n '[.items[] | select(.kind == "review")] | length')" "0"
REV="[]"; todo_refresh; REV='[{"id":"pr-a-b-4","kind":"review","text":"Fix","project":"a/b","url":"https://example.com/4","note":null}]'; todo_refresh
expect "settled and back: it is on the list again" "$(n '[.items[] | select(.kind == "review")] | length')" "1"
REV=""; todo_refresh 2>/dev/null
expect "a source that cannot be read settles nothing" "$(n '[.items[] | select(.kind == "review")] | length')" "1"
exit "$fails"
