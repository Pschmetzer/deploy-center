#!/bin/bash
# journal_add while another run holds the journal's lock: the entry is kept aside, and added with its link by the next.
. "$(dirname "$0")/lib.sh"
add() { (DEPLOYS_LIB=1; . ./deploys; journal_add cli "$1" note "$2") 2>&1; }
add web one >/dev/null
printf '%s\n' "$$" > "$DEPLOYS_JOURNAL.lock"
out="$(add web two)"
has "it says so" "$out" "kept aside"
expect "nothing is appended without the lock" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "1"
expect "the entry is kept" "$(jq -r .detail "$DEPLOYS_JOURNAL.pending")" "two"
add api three >/dev/null
rm -f "$DEPLOYS_JOURNAL.lock"
add web four >/dev/null
expect "all four, in order" "$(jq -r .detail "$DEPLOYS_JOURNAL" | tr '\n' ' ')" "one two three four "
expect "nothing left aside" "$([ -e "$DEPLOYS_JOURNAL.pending" ] || [ -e "$DEPLOYS_JOURNAL.draining" ] && echo left || echo none)" "none"
o="$(cli journal verify --json)"
expect "the chain holds" "$(jq -c '[.broken, .truncated, .linked]' <<<"$o")" "[[],false,3]"
printf '%s\n' "$$" > "$DEPLOYS_JOURNAL.lock"; add web five >/dev/null; rm -f "$DEPLOYS_JOURNAL.lock"
cli journal verify >/dev/null; expect "verify takes in what waits" "$(wc -l < "$DEPLOYS_JOURNAL" | tr -d ' ')" "5"
exit "$fails"
