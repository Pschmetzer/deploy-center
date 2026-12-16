#!/bin/bash
# A database-state failure is for a person; an npm warning names no cause.
. "$(dirname "$0")/lib.sh"
set +e
log=$'npm warn ERESOLVE overriding peer dependency\nPrisma schema loaded\nError: P3009\nmigrate found failed migrations in the target database'
expect "the database, not the lockfile" "$(printf '%s\n' "$log" | cli error-kind --stdin --json | jq -r '"\(.kind) \(.n)"')" "database-state 3"
expect "a warning alone is no kind" "$(echo 'npm warn ERESOLVE x' | cli error-kind --stdin --json | jq -r .kind)" null
expect "needs a person" "$(bash -c '. lib/x-error-kind.sh; error_kind_needs_human' <<<"$log")" "Error: P3009"
expect "a type error does not" "$(echo 'error TS2304: x' | bash -c '. lib/x-error-kind.sh; error_kind_needs_human || echo code')" code
exit "$fails"
