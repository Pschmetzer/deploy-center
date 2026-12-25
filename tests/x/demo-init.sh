#!/bin/bash
# deploys demo (lib/x-demo.sh) and deploys init (lib/x-init.sh). No host, no GitHub.
. "$(dirname "$0")/lib.sh"
out="$(cli demo 2>&1)"
has "demo: says it is made up" "$out" "made-up projects"
has "demo: the list" "$out" "example-blog"
has "demo: why" "$out" "deploys logs example-api"
expect "demo changed --json: what waits only" "$(cli demo changed --json | jq -c 'map(.name)')" '["example-shop","example-api","example-worker"]'
cli demo deploy >/dev/null 2>&1; expect "demo: nothing else" "$?" "2"

r="$tmp/web"; mkdir -p "$r"; git -C "$r" init -q; git -C "$r" remote add origin git@github.com:example-org/web.git
item() { cli init "$r" --json 2>/dev/null | jq -r --arg f "$1" '.items[] | select(.file == $f) | .state'; }
expect "init: the repo of the remote" "$(cli init "$r" --json 2>/dev/null | jq -r .repo)" "example-org/web"
expect "init: both are missing" "$(item deploy-center.json):$(item AGENTS.md)" "missing:missing"
expect "init: nothing was written" "$(ls "$r" | wc -l | tr -d ' ')" "0"
cli init agents >> "$r/AGENTS.md"; expect "init: the rule is seen" "$(item AGENTS.md)" "there"
echo '{"version":1,"projects":{}}' > "$r/deploy-center.json"; expect "init: a config that is there" "$(item deploy-center.json)" "there"
echo '{"version":1,"projects":[]}' > "$r/deploy-center.json"; expect "init: a config with mistakes" "$(item deploy-center.json)" "look"
echo '{}' > "$r/vercel.json"; expect "init: vercel.json is only named" "$(item vercel.json)" "look"
cli init "$tmp" >/dev/null 2>&1; expect "init: no git repo" "$?" "1"
expect "init: the block is the one of docs/AGENT-RULES.md" "$(cli init agents)" "$(awk '/^## Codex/ { s = 1 } s && /^```/ { if (on) exit; on = 1; next } on' docs/AGENT-RULES.md)"
exit "$fails"
