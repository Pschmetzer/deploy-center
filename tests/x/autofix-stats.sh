#!/bin/bash
# `deploys autofix stats`: the balance of Autofix from autofix.json (reads only).
. "$(dirname "$0")/lib.sh"
set +e
now="$(date +%s)"
cat > "$DEPLOYS_CONFIG/autofix.json" <<J
{"fires":[
 {"platform":"vercel","project":"web","status":"fired","at":$((now-7200)),"error":"error TS2322: Type 'x' is not assignable","prState":"merged","mergedSeenAt":$((now-3600))},
 {"platform":"vercel","project":"web","status":"fired","at":$((now-5000)),"error":"Missing environment variable DATABASE_URL","prState":"closed"},
 {"platform":"render","project":"api","status":"fired","at":$((now-90*86400)),"error":null,"prState":"open"},
 {"platform":"render","project":"api","status":"fired","kind":"codex","at":$((now-100)),"prState":"merged","mergedSeenAt":$now},
 {"platform":"render","project":"api","status":"fired","preview":true,"at":$((now-100))}
]}
J
j="$(cli autofix stats --json)"
expect "stats: codex and previews are no hand-overs" "$(jq -r '.total.handovers' <<<"$j")" 3
expect "stats: one merged fix" "$(jq -r '.total.merged' <<<"$j")" 1
expect "stats: median minutes to the merge" "$(jq -r '.projects[] | select(.project=="web") | .medianMinutes' <<<"$j")" 60
expect "stats: the failing kind of web is counted" "$(jq -r '.kinds[] | select(.kind=="code") | .merged' <<<"$j")" 1
expect "stats: --days leaves out the old hand-over" "$(cli autofix stats --days 30 --json | jq -r '.total.handovers')" 2
has "stats: the text names the project" "$(cli autofix stats)" "vercel/web: 2 hand-overs, 1 merged"
rm -f "$DEPLOYS_CONFIG/autofix.json"
has "stats: nothing yet says so" "$(cli autofix stats)" "no hand-overs"
exit "$fails"
