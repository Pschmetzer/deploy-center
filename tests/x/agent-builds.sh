#!/bin/bash
# The digest names the builds that pushes of agent branches started today (agent-builds.json, written by the pre-push
# hook's budget, IDEEN-44-5-12 #4). Local files only.
. "$(dirname "$0")/lib.sh"
set +e
away_from_midnight
expect "nothing counted: not in the digest" "$(cli digest --no-savings --json | jq -r '.agentBuildsToday // "none"')" "none"
printf '{"day":"%s","builds":4}' "$(date +%Y-%m-%d)" > "$DEPLOYS_CONFIG/agent-builds.json"
expect "today's count in the JSON" "$(cli digest --no-savings --json | jq -r .agentBuildsToday)" "4"
has "and in the text" "$(cli digest --no-savings)" "Agent branches today: 4 build(s)"
has "and in Markdown" "$(cli digest --no-savings --format markdown)" "Agent branches today: **4** build(s)"
printf '{"day":"2000-01-01","builds":9}' > "$DEPLOYS_CONFIG/agent-builds.json"
expect "an old day is not today's" "$(cli digest --no-savings --json | jq -r '.agentBuildsToday // "none"')" "none"
printf 'not json' > "$DEPLOYS_CONFIG/agent-builds.json"
expect "a broken file does not break the digest" "$(cli digest --no-savings --json | jq -r '.agentBuildsToday // "none"')" "none"
exit "$fails"
