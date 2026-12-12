#!/bin/bash
# deploys status --watch --interval: a bad value is refused before anything is asked or drawn.
. "$(dirname "$0")/lib.sh"
for v in 0 x ""; do
  out="$(cli status --watch --interval "$v" 2>&1)"; rc=$?
  expect "--interval '$v': refused" "$rc:$(grep -c -- '--interval takes seconds' <<<"$out")" "1:1"
done
has "the usage names --interval" "$(cli status --nope 2>&1)" "--interval <s>"
exit "$fails"
