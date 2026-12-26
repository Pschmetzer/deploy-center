#!/bin/bash
# The commands without a machine answer refuse --json instead of printing text a script cannot parse.
. "$(dirname "$0")/lib.sh"
for c in purge commit-status comments vercel-budget render-job; do
  out="$(cli "$c" shop --json 2>/dev/null)"; expect "$c --json is refused" "$?" "2"
  expect "$c says why, as a JSON error" "$(jq -r '.error.message' <<<"$out")" "$c has no --json output: run it without --json."
done
exit "$fails"
