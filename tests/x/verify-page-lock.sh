#!/bin/bash
# page-checks.json is rewritten whole: checks that save at the same time must not write over each other.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0
DEPLOYS_LIB=1 . ./deploys; set +e
declare -F verify_page_put >/dev/null || . lib/verify-page.sh
pids=()
for i in $(seq 1 12); do ( verify_page_put "site$i" shape '{"text":1}' ) & pids+=($!); done
wait "${pids[@]}"
expect "12 saves at once: every one is kept" "$(jq 'length' "$(verify_page_file)")" "12"
[ ! -e "$(verify_page_file).lock" ]; expect "the lock is given back" "$?" "0"
[ "$fails" -eq 0 ] && echo "All page-lock tests passed." || { echo "$fails failed"; exit 1; }
