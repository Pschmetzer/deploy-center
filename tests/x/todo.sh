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

# --done-when: a stand-in gh, curl and resolver; a network error changes nothing, the local network is never asked
rm -f "$TODO_FILE"; todo_reviews() { echo '[]'; }; todo_logins() { echo '[]'; }; le_state() { echo '{"issues":[]}'; }
mkdir -p "$tmp/bin"
printf '#!/bin/bash\n[ -f "%s/offline" ] && exit 1\ncat "%s/merged" 2>/dev/null\n' "$tmp" "$tmp" > "$tmp/bin/gh"
printf '#!/bin/bash\necho "$*" >> "%s/curl.log"\n[ -f "%s/offline" ] && exit 7\nprintf "%%s" "$(cat "%s/code")"\n' "$tmp" "$tmp" "$tmp" > "$tmp/bin/curl"
printf '#!/bin/bash\ncase "$1" in intranet.example.com) echo 192.168.1.5 ;; mixed.example.com) printf "93.184.216.34\\n10.0.0.1\\n" ;; *) echo 93.184.216.34 ;; esac\n' > "$tmp/bin/resolve"
chmod +x "$tmp/bin/"*; export PATH="$tmp/bin:$PATH" DEPLOYS_TODO_RESOLVE="$tmp/bin/resolve"
add() { x_todo_main add "$@" >/dev/null 2>&1; }
add "Merge it" --done-when "pr:acme/shop#7"; add "Site up" --done-when "url:https://shop.example.com/health"
add "Intranet" --done-when "url:https://intranet.example.com/"; add "Mixed" --done-when "url:https://mixed.example.com/"
for u in "url:https://localhost/" "url:https://127.0.0.1/" "url:https://10.1.2.3/x" "url:https://[::1]/" "url:https://[fd00::1]/" "url:https://printer.local/" "url:https://router/" "url:http://shop.example.com/" "url:https://user@shop.example.com/" "pr:acme/shop" "file:/etc/passwd"; do
  (x_todo_main add "no $u" --done-when "$u") >/dev/null 2>&1; expect "refused: $u" "$?" "2"
done
: > "$tmp/offline"; echo true > "$tmp/merged"; echo 200 > "$tmp/code"; : > "$tmp/curl.log"
todo_refresh 2>/dev/null; expect "offline: nothing is ticked" "$(n .open)" "4"
rm "$tmp/offline"; echo false > "$tmp/merged"; echo 301 > "$tmp/code"
todo_refresh 2>/dev/null; expect "not merged, a redirect: nothing is ticked" "$(n .open)" "4"
echo true > "$tmp/merged"; echo 200 > "$tmp/code"; : > "$tmp/curl.log"
todo_refresh 2>/dev/null
expect "merged and 200: ticked off with the reason" "$(x_todo_main list --all --json | jq -c '[.items[] | select(.done) | .why] | sort')" '["acme/shop#7 was merged","https://shop.example.com/health answered 200"]'
expect "a name that leads into the local network is never asked" "$(grep -cE 'intranet|mixed' "$tmp/curl.log")" "0"
has "curl goes to the checked address, no proxy" "$(cat "$tmp/curl.log")" "--resolve shop.example.com:443:93.184.216.34"
x_todo_main undo 1 >/dev/null; todo_refresh 2>/dev/null
expect "undo: it stays open" "$(n '[.items[] | select(.id == "1") | .done]')" '[null]'
add "Later" --done-when "pr:acme/shop#8"; todo_tick
expect "tick: not twice within 30 minutes" "$(n '[.items[] | select(.text == "Later")] | length')" "1"
jq '.refreshed = 0' "$TODO_FILE" > "$tmp/t" && mv "$tmp/t" "$TODO_FILE"; todo_tick
expect "tick: a scheduled run refreshes" "$(n '[.items[] | select(.text == "Later")] | length')" "0"

# dns: and env: stand-ins for the lookup and for the host's variable names
rm -f "$TODO_FILE"; ANSWER=""; NAMES='[]'
dnsc_lookup() { printf '%b' "$ANSWER"; }
resolve() { PLAT=vercel; PID=prj_1; }
vercel_env_names() { echo "$NAMES"; }
add "Set the record" --done-when "dns:www.example.com=Target.example.net"; add "Any record" --done-when "dns:api.example.com"
add "Set the variable" --done-when "env:shop:SMTP_HOST"
for u in "dns:nodot" "dns:a.example.com=x y" "env:shop" "env:shop:A=b"; do
  (x_todo_main add "no $u" --done-when "$u") >/dev/null 2>&1; expect "refused: $u" "$?" "2"
done
ANSWER='error\tlookup\n'; NAMES='[{"key":"SMTP_HOST","targets":["preview"]}]'; todo_refresh 2>/dev/null
expect "dns error, variable only in preview: nothing is ticked" "$(n .open)" "3"
ANSWER='cname\tother.example.net\n'; todo_refresh 2>/dev/null
expect "another value: only the point without one is ticked" "$(n '[.items[].text] | sort')" '["Set the record","Set the variable"]'
ANSWER='cname\ttarget.example.net\n'; NAMES='[{"key":"SMTP_HOST","targets":["production"]}]'; todo_refresh 2>/dev/null
expect "record and variable there: ticked off" "$(n .open)" "0"
has "with the reason" "$(x_todo_main list --all)" "SMTP_HOST is set in production"
exit "$fails"
