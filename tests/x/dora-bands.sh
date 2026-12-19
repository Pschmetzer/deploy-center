#!/bin/bash
# The DORA bands of `deploys dora` (DORA_BANDS in lib/x-dora.sh) against the cases the iPhone app checks too
# (ios/Tests/fixtures/dora-bands/cases.json, WeeklyReport.bands). Pure.
. "$(dirname "$0")/lib.sh"
. lib/x-dora.sh
cases="ios/Tests/fixtures/dora-bands/cases.json"
n="$(jq '.cases | length' "$cases")"
for i in $(seq 0 $((n - 1))); do
  got="$(jq -c ".cases[$i].in" "$cases" | jq -cS "$DORA_BANDS dora_bands")"
  expect "dora bands case $((i + 1))" "$got" "$(jq -cS ".cases[$i].bands" "$cases")"
done
exit "$fails"
