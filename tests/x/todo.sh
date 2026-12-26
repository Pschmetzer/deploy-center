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
x_todo_main add "Set the DNS record" --step "Open the DNS page" --step "Add a CNAME" --copy "Domain=www.example.com" --copy "Variable=SMTP_PASS" >/dev/null
expect "add: steps and values to copy" "$(n '.items[] | select(.text == "Set the DNS record") | [.steps, [.copy[] | .value]]')" '[["Open the DNS page","Add a CNAME"],["www.example.com","SMTP_PASS"]]'
has "list: the steps and the values" "$(x_todo_main list)" "2. Add a CNAME"
has "list: the value with its label" "$(x_todo_main list)" "Domain: www.example.com"
expect "copy: a key is refused" "$( (x_todo_main add y --copy "Value=sk-ant-api03-abcdefghijklmnop1234") >/dev/null 2>&1; echo $?)" "2"
expect "copy: under a password label only a name" "$( (x_todo_main add y --copy "Password=hunter2") >/dev/null 2>&1; echo $?)" "2"
expect "copy: nothing of the refused points is kept" "$(n '[.items[] | select(.text == "y")] | length')" "0"
x_todo_main tick 3 >/dev/null
x_todo_main add "Approve the migration" --blocks checkout >/dev/null
x_todo_main add "Approve the migration" --blocks search --blocks checkout >/dev/null
x_todo_main add "Newer, holds nothing" >/dev/null
expect "blocks: the same point from another task adds to it" "$(n '.items[0] | [.text, .blocks]')" '["Approve the migration",["checkout","search"]]'
has "list: says what it holds up" "$(x_todo_main list)" "holds up 2 tasks: checkout, search"
x_todo_main tick 4 >/dev/null; x_todo_main tick 5 >/dev/null
x_todo_main tick 2 >/dev/null; x_todo_main tick 1 >/dev/null
expect "tick: off the list, kept under --all" "$(n .open):$(x_todo_main list --all --json | jq '.items | length')" "0:5"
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

# Auto Claude: a stand-in session that solves the first point it gets, leaves the second and names one it never got.
job_on() { echo "$*" >> "$CONFIG_DIR/job-on"; }; job_off() { echo off >> "$CONFIG_DIR/job-off"; }; lg_snapshot() { echo '{"level":"yellow"}'; }; cp_auto_on() { false; }
todo_logins() { echo '[{"id":"login-x","kind":"login","text":"Render","project":null,"url":null,"note":null}]'; }
SAYS=1
todo_auto_claude() {
  local in; in="$(cat)"; echo x >> "$CONFIG_DIR/sessions"
  [ "$SAYS" = 1 ] || { echo '{"is_error":true,"result":"limit reached"}'; return 1; }
  printf '%s\n' "$in" | sed '1,/^The points:$/d' | jq -c '{structured_output:{points:([{id:.[0].id, status:"solved", note:"done"}] + [.[1:][] | {id, status:"needs_you", note:"your turn"}] + [{id:"99", status:"solved", note:"made up"}])}}'
}
rm -f "$TODO_FILE"; echo '{"next":1,"projects":{},"issues":[]}' > "$LE_FILE"; REV='[]'
x_todo_main add "First" --project ads >/dev/null; x_todo_main add "Second" --project ads >/dev/null; x_todo_main add "Third" --project shop >/dev/null
x_todo_main auto run --yes >/dev/null
expect "auto: off, a run starts no session" "$(cat "$CONFIG_DIR/sessions" 2>/dev/null)" ""
expect "auto: a run needs --yes" "$( (x_todo_main auto run) >/dev/null 2>&1; echo $?)" "2"
x_todo_main auto on >/dev/null
expect "auto on: said in the list, the job is installed" "$(n .auto.on):$(grep -c 'todo auto run --yes' "$CONFIG_DIR/job-on")" "true:1"
x_todo_main auto run --yes >/dev/null
expect "auto: one session per project" "$(wc -l < "$CONFIG_DIR/sessions" | tr -d ' ')" "2"
expect "auto: solved is ticked off, the rest says what is missing, sign-ins are left alone" "$(n '[.items[] | [.kind, .claude.status, .claude.note]] | sort')" '[["login",null,null],["own","needs_you","your turn"]]'
x_todo_main auto run --yes >/dev/null
expect "auto: what needs you is not tried again" "$(wc -l < "$CONFIG_DIR/sessions" | tr -d ' ')" "2"
SAYS=0; x_todo_main auto on >/dev/null; x_todo_main auto run --yes >/dev/null; x_todo_main auto run --yes >/dev/null
expect "auto: on anew tries again; a failed session waits an hour" "$(wc -l < "$CONFIG_DIR/sessions" | tr -d ' '):$(n '[.items[] | select(.kind == "own") | .claude.status]')" '3:["failed"]'
x_todo_main auto off >/dev/null
expect "auto off: the job is gone" "$(n .auto.on):$(tail -n 1 "$CONFIG_DIR/job-off")" "false:off"
exit "$fails"
