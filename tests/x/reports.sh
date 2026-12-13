#!/bin/bash
# morning's to-do block, digest highlights, sessions --summary, the note of an ended session.
. "$(dirname "$0")/lib.sh"
export LC_ALL=en_US.UTF-8
lib() { DEPLOYS_LIB=1 bash -c 'SELF="$PWD/deploys"; . ./deploys; '"$1"; }

m='{"failed":[{"name":"api"},{"name":"web"}],"autofix":{"projects":["web"]},"sessions":null,"waiting":[{"name":"shop"}]}'
echo '{"items":[{"name":"old","unpushed":2,"idleHours":100},{"name":"new","unpushed":2,"idleHours":1}]}' > "$DEPLOYS_CONFIG/stranded-last.json"
out="$(M="$m" lib 'morning_todo <<<"$M"')"
expect "todo: what autofix has not got, the old local work, what waits" "$(jq -c '[.todo[].command]' <<<"$out")" '["deploys logs api","deploys repos stranded","deploys deploy-changed"]'
expect "only old local work" "$(jq -c .onlyHere <<<"$out")" '["old"]'

printf '{"at":"%s","name":"shop","result":"other","repo":"acme/shop","prs":[{"n":1,"title":"one"},{"n":2,"title":"two"},{"n":3,"title":"three"},{"n":4,"title":"four"}]}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$DEPLOYS_JOURNAL"
out="$(cli digest --no-savings 2>&1)"
has "digest: titles, newest first" "$out" "shop: four; three; two (+1)"

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
r="{\"sessions\":[{\"began\":\"$now\",\"state\":\"merged\",\"pr\":1,\"repo\":\"acme/shop\"},{\"began\":\"$now\",\"state\":\"stuck\",\"pr\":null,\"repo\":\"acme/shop\"},{\"began\":\"2000-01-01T00:00:00Z\",\"state\":\"merged\",\"pr\":2,\"repo\":\"acme/shop\"}]}"
expect "sessions summary" "$(R="$r" lib 'sessions_summary "$R"')" "Cloud sessions started today: 2, with a pull request: 1, merged: 1, live: 1"

snap='{"candidates":[{"id":"s1","title":"fix it","folder":"x","cwd":"/nowhere","prs":[{"state":"MERGED"}]}]}'
S="$snap" lib 'dsess_note "$S" s1'
has "ended session noted" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "Session ended, pull requests: 1 merged, 0 closed"
exit "$fails"
