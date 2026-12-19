#!/bin/bash
# The month-end forecast of `deploys forecast` (lib/forecast.sh) against the cases the iPhone app checks too
# (ios/Tests/fixtures/cost-forecast/cases.json, CostLogic.forecast): day, days in the month, projection, warning and the
# day the budget is reached. Pure: no journal, no network.
. "$(dirname "$0")/lib.sh"
. lib/forecast.sh
cases="ios/Tests/fixtures/cost-forecast/cases.json"
n="$(jq '.cases | length' "$cases")"
for i in $(seq 0 $((n - 1))); do
  c="$(jq -c ".cases[$i]" "$cases")"
  now="$(jq -r '.now | fromdateiso8601' <<<"$c")"
  got="$(forecast_from "$now" "$(jq -c .spent <<<"$c")" "$(jq -c .limit <<<"$c")" 80 </dev/null \
    | jq -c '[.day, .daysInMonth, .projectedUsd, .uncertain, .warning, .budgetReachedOn]')"
  expect "forecast case $((i + 1)) ($(jq -r .now <<<"$c"))" "$got" "$(jq -c '[.day, .daysInMonth, .projected, .uncertain, .warning, .reachedOn]' <<<"$c")"
done
exit "$fails"
