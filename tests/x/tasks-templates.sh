#!/bin/bash
# deploys tasks templates / template add (lib/tasktemplates.sh): ready-made prompt blocks copied into tasks.json; nothing is sent.
. "$(dirname "$0")/lib.sh"
set +e
export LANG=C LC_ALL= DEPLOYS_TASKS_LOGINS='{}'
f="$DEPLOYS_CONFIG/tasks.json"
l="$(cli tasks templates --json)"
expect "ten templates" "$(jq length <<<"$l")" "10"
expect "each has an id, a name and a text" "$(jq '[.[] | select((.id | test("^[a-z0-9-]+$")) and (.name | length) > 0 and (.text | length) > 40)] | length' <<<"$l")" "10"
expect "the ids are unique" "$(jq '[.[].id] | unique | length' <<<"$l")" "10"
expect "German texts with a German system" "$(LANG=de_DE.UTF-8 bash ./deploys tasks templates --json | jq -r '.[] | select(.id == "deps") | .name')" "Abhängigkeiten aktualisieren"
expect "--lang de" "$(cli tasks templates --lang de --json | jq -r '.[0].name')" "Abhängigkeiten aktualisieren"
expect "--lang en beats a German system" "$(LANG=de_DE.UTF-8 bash ./deploys tasks templates --lang en --json | jq -r '.[0].name')" "Update dependencies"
cli tasks templates --lang fr >/dev/null 2>&1; expect "--lang fr is refused" "$?" "1"
o="$(cli tasks templates)"; case "$o" in *deps*"Update dependencies"*"template add"*) ok "templates: the list in text" ;; *) fail "templates: text" "$o" ;; esac
o="$(cli tasks template add deps flaky)"
case "$o" in *"Added as blocks: deps, flaky"*) ok "add two" ;; *) fail "add two" "$o" ;; esac
expect "tasks.json: the four default blocks and the two templates" "$(jq -c '[.blocks[].id]' "$f")" '["ideas","bugs","ui","tests","deps","flaky"]'
expect "no task was made" "$(jq '.tasks | length' "$f")" "0"
case "$(cli tasks template add deps)" in *"Already there: deps"*) ok "the same template twice is left out" ;; *) fail "twice" "no skip" ;; esac
expect "still six blocks" "$(jq '.blocks | length' "$f")" "6"
# an id another block has: the template gets -2
jq '.blocks += [{id:"ci", name:"My own CI", text:"mine"}]' "$f" | cli tasks save >/dev/null
expect "add --json: a taken id gets -2" "$(cli tasks template add ci --json | jq -c .added)" '["ci-2"]'
expect "the own block is untouched" "$(jq -r '.blocks[] | select(.id == "ci") | .name' "$f")" "My own CI"
expect "--all adds the rest" "$(cli tasks template add --all --json | jq -c '[(.added | length), (.skipped | length)]')" "[7,3]"
cli tasks template add nosuch >/dev/null 2>&1; expect "an unknown template is refused" "$?" "1"
expect "and nothing changed" "$(jq '.blocks | length' "$f")" "15"
cli tasks template add >/dev/null 2>&1; expect "no id: usage" "$?" "2"
cli tasks template >/dev/null 2>&1; expect "template without add: usage" "$?" "2"
DEPLOYS_READONLY=1 bash ./deploys tasks template add deps >/dev/null 2>&1; expect "observer mode refuses adding" "$?" "1"
expect "a template block can be used in a task" "$(cli tasks add me/app --blocks deps,flaky --at 03:00 >/dev/null 2>&1; jq -c '.tasks[0].blocks' "$f")" '["deps","flaky"]'
exit "$fails"
