#!/bin/bash
# cost-centers set/remove leave a damaged cost-centers.json alone instead of writing it over with one entry.
. "$(dirname "$0")/lib.sh"
set +e
printf '{"centers": {"api": "platform",' > "$DEPLOYS_CONFIG/cost-centers.json"
before="$(cat "$DEPLOYS_CONFIG/cost-centers.json")"
cli cost-centers set blog x >/dev/null 2>&1; expect "set on a damaged file: exit 1" "$?" 1
cli cost-centers remove api >/dev/null 2>&1; expect "remove on a damaged file: exit 1" "$?" 1
expect "the damaged file is unchanged" "$(cat "$DEPLOYS_CONFIG/cost-centers.json")" "$before"
exit "$fails"
