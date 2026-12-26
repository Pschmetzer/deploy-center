#!/bin/bash
# logins.json is read and written under the config lock: entries asked for at the same time all stay.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_LIB=""
f="$DEPLOYS_CONFIG/logins.json"
for i in 1 2 3 4 5 6; do cli logins account "site$i" "u$i@example.test" --url "https://site$i.example.test" >/dev/null 2>&1 & done
wait
expect "accounts noted at the same time all stay" "$(jq length "$f")" "6"
# the sessions' own path (logins_propose)
for i in 1 2 3 4 5 6; do DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; logins_propose "$1" "https://$1/" s false' _ "p$i.example.test" & done
wait
expect "entries proposed at the same time all stay" "$(jq length "$f")" "12"
DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; logins_propose p1.example.test https://p1.example.test/ s true'
expect "asked twice: one entry, discarded" "$(jq -c '[.[] | select(.id == "p1.example.test") | .discarded]' "$f")" "[true]"
# held by another run: nothing is written, and it says so
echo "$$" > "$f.lock"
out="$(cli logins account busy b@example.test --url https://busy.example.test 2>&1)"; rc=$?
expect "locked: exit 1, nothing written" "$rc:$(jq 'any(.[]; .id == "busy")' "$f")" "1:false"
has "locked: said" "$out" "is busy"
rm -f "$f.lock"
cli logins account nosuch x >/dev/null 2>&1
expect "a refused call leaves no lock" "$([ -e "$f.lock" ] && echo left || echo none)" "none"
exit "$fails"
