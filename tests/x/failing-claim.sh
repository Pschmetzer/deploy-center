#!/bin/bash
# deploys failing names an open claim next to the failure (lib/x-failing.sh failing_people, IDEEN-23-cli-b #10).
. "$(dirname "$0")/lib.sh"
unset DEPLOYS_NOW
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
now="$(date +%s)"
{ printf '{"at":"%s","platform":"vercel","name":"web","result":"failed","detail":"build error"}\n' "$(iso $((now - 3600)))"
  printf '{"at":"%s","platform":"render","name":"api","result":"failed","detail":"crash"}\n' "$(iso $((now - 1800)))"; } > "$DEPLOYS_JOURNAL"
expect "no claim: null" "$(cli failing --json | jq -c '[.projects[].claim] | unique')" '[null]'
cli claim web "rolling back the config" >/dev/null 2>&1
cli claim render:api "checking the logs" >/dev/null 2>&1
t="$(cli failing)"
has "a claim by name" "$t" "claimed: rolling back the config (until "
has "a claim by platform:name" "$t" "claimed: checking the logs (until "
expect "--json" "$(cli failing --json | jq -r '.projects[] | select(.name == "web") | .claim.note')" "rolling back the config"
expect "--json: until is a number" "$(cli failing --json | jq -r '.projects[] | select(.name == "api") | .claim.until | type')" "number"
cli claim --done web >/dev/null 2>&1
expect "done: gone" "$(cli failing --json | jq -c '.projects[] | select(.name == "web") | .claim')" "null"
exit "$fails"
