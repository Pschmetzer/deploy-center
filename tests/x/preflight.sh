#!/bin/bash
# deploys preflight (lib/x-preflight.sh): the local build command, run only with --yes.
. "$(dirname "$0")/lib.sh"
set +e
p="$tmp/proj"; mkdir -p "$p"
printf '{"buildCommand":"echo built > ran.txt"}\n' > "$p/vercel.json"
o="$(cli preflight "$p")"
has "says what it would run" "$o" "Would run in $p: echo built > ran.txt"
expect "nothing ran without --yes" "$(ls "$p" | grep -c ran.txt)" "0"
o="$(cli preflight "$p" --yes)"; rc=$?
expect "--yes ran it in the folder" "$(cat "$p/ran.txt")" "built"
has "passed" "$o" "Preflight passed"; expect "exit 0" "$rc" "0"
printf '{"buildCommand":"exit 3"}\n' > "$p/vercel.json"
o="$(cli preflight "$p" --yes)"; rc=$?
has "failed" "$o" "Preflight failed (exit 3)"; expect "the exit code is kept" "$rc" "3"
rm "$p/vercel.json"; printf '{"scripts":{"build":"x"}}\n' > "$p/package.json"
has "npm run build from package.json" "$(cli preflight "$p")" "Would run in $p: npm run build"
rm "$p/package.json"; cli preflight "$p" >/dev/null 2>&1; expect "no command: exit 1" "$?" "1"
cli preflight "$tmp/nope" >/dev/null 2>&1; expect "a missing folder: exit 2" "$?" "2"
cli preflight "$p" --timeout 0 >/dev/null 2>&1; expect "a bad timeout: exit 2" "$?" "2"
exit "$fails"
