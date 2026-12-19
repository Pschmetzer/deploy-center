#!/bin/bash
# A database-state failure is for a person; an npm warning names no cause.
. "$(dirname "$0")/lib.sh"
set +e
log=$'npm warn ERESOLVE overriding peer dependency\nPrisma schema loaded\nError: P3009\nmigrate found failed migrations in the target database'
expect "the database, not the lockfile" "$(printf '%s\n' "$log" | cli error-kind --stdin --json | jq -r '"\(.kind) \(.n)"')" "database-state 3"
expect "a warning alone is no kind" "$(echo 'npm warn ERESOLVE x' | cli error-kind --stdin --json | jq -r .kind)" null
expect "needs a person" "$(bash -c '. lib/x-error-kind.sh; error_kind_needs_human' <<<"$log")" "Error: P3009"
expect "a type error does not" "$(echo 'error TS2304: x' | bash -c '. lib/x-error-kind.sh; error_kind_needs_human || echo code')" code
# Task: a database-state failure needs a person. `deploys failing --json` says so (needsHuman, fix) from autofix.json,
# and the commit is remembered so nothing builds it again by itself (lib/shafail.sh).
expect "the usual fix of database-state" "$(bash -c '. lib/x-error-kind.sh; error_kind_fix database-state' | grep -c 'prisma migrate resolve')" "1"
now="$(date +%s)"; at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Vercel","name":"shop","result":"failed","detail":"x"}\n{"at":"%s","platform":"Vercel","name":"blog","result":"failed","detail":"y"}\n' "$at" "$at" > "$DEPLOYS_JOURNAL"
jq -n --argjson t "$now" '{fires:[{deployId:"d1",project:"shop",platform:"vercel",sha:"abcdef1",at:$t,status:"unsupported",needsHuman:true,errorKind:"database-state",reason:"needs a person (database): Error: P3009"},
  {deployId:"d2",project:"blog",platform:"vercel",sha:"1234567",at:$t,status:"fired"}]}' > "$DEPLOYS_CONFIG/autofix.json"
out="$(cli failing --json 2>/dev/null)"
expect "failing --json: needsHuman for the database failure" "$(jq -c '[.projects[] | {name, needsHuman, needsHumanKind}] | sort_by(.name)' <<<"$out")" '[{"name":"blog","needsHuman":false,"needsHumanKind":null},{"name":"shop","needsHuman":true,"needsHumanKind":"database-state"}]'
expect "failing --json: the fix hint goes along" "$(jq -r '.projects[] | select(.name == "shop") | .fix' <<<"$out" | grep -c 'prisma migrate resolve')" "1"
has "failing: the text names it" "$(cli failing 2>/dev/null)" "NEEDS YOU:"
# An older fire written before this change (only the reason): still a person.
jq -n --argjson t "$now" '{fires:[{deployId:"d1",project:"shop",platform:"vercel",at:$t,status:"unsupported",reason:"needs a person (database): P3009"}]}' > "$DEPLOYS_CONFIG/autofix.json"
expect "failing --json: an older needs-a-person fire counts" "$(cli failing --json 2>/dev/null | jq -r '.projects[] | select(.name == "shop") | .needsHuman')" "true"
# Green since: not any more.
jq -n --argjson t "$now" '{fires:[{deployId:"d1",project:"shop",platform:"vercel",at:$t,status:"unsupported",needsHuman:true,green:true}]}' > "$DEPLOYS_CONFIG/autofix.json"
expect "failing --json: a project green since does not need you" "$(cli failing --json 2>/dev/null | jq -r '.projects[] | select(.name == "shop") | .needsHuman')" "false"
# shafail_note: the commit is held back from deploy-changed, deploy and autofix's redeploy.
expect "shafail_note: the commit is remembered" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; shafail_note vercel shop abcdef1234; shafail_hit vercel shop abcdef1')" "abcdef1234"
exit "$fails"
