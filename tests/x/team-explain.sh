#!/bin/bash
# deploys team explain (lib/teamexplain.sh): what a key of deploy-center.json means and takes, from the schema.
. "$(dirname "$0")/lib.sh"
out="$(cli team explain)"
has "all keys: the first sentence" "$out" "approvals: Two-person rule"
has "a key of a project only says so" "$out" "branch (per project): The production branch."
expect "the schema key itself is left out" "$(printf '%s\n' "$out" | grep -c '^\$schema')" "0"
out="$(cli team explain approvals)"
has "one key: where it may stand" "$out" "approvals  (at the top and per project)"
has "the shared words and the own ones" "$out" "Default for every project that deploys from this repo."
has "what it takes" "$out" "Takes: a whole number from 0 to 10"
has "a nested key" "$(cli team explain iphone.allowDeploy)" "Takes: true or false"
has "a list says what each entry may be" "$(cli team explain window.days)" "a list (each: one of: mon, tue"
expect "json" "$(cli team explain branch --json | jq -c '[.key, .top, .perProject, .takes]')" '["branch",false,true,"a text"]'
out="$(cli team explain nope 2>&1)"; rc=$?
has "an unknown key is named" "$out" 'no key "nope"'
expect "an unknown key: exit 1" "$rc" "1"
cli team explain iphone.nope >/dev/null 2>&1; expect "an unknown nested key: exit 1" "$?" "1"
