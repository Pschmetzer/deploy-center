#!/bin/bash
# The daily reports count local days and say the zone: a deploy at 0:30 in Berlin belongs to that day, not the one before.
. "$(dirname "$0")/lib.sh"
export TZ=Europe/Berlin
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now="$(jq -n '"2026-07-15T12:00:00Z" | fromdateiso8601')"
# 2026-07-13T22:30Z is 0:30 on the 14th in Berlin.
j="$(for i in 0 1 2 3 4 5; do printf '{"at":"2026-07-13T22:3%s:00Z","platform":"vercel","name":"web","result":"live","seconds":60}\n' "$i"; done
  for d in 08 09 10; do printf '{"at":"2026-07-%sT10:00:00Z","platform":"vercel","name":"web","result":"live","seconds":60}\n' "$d"; done)"
expect "trend: 0:30 counts for the new day" "$(trend_from "$now" 3 "" <<<"$j" | jq -c '.rows[0].perDay')" "[0,6,0]"
has "trend: the header names the zone" "$(trend_from "$now" 3 "" <<<"$j" | trend_print)" "(UTC+2)"
h="$(heatmap_from "$now" 1 "" <<<"$j")"
expect "heatmap: the local day" "$(jq -c '[.grid[][] | select(. != null and .deploys > 0) | .day]' <<<"$h")" '["2026-07-14"]'
has "heatmap: the zone" "$(heatmap_print <<<"$h")" "(UTC+2)"
b="$(bursts_from "$now" 30 3 5 <<<"$j")"
expect "bursts: the local day" "$(jq -c '[.bursts[].day]' <<<"$b")" '["2026-07-14"]'
has "bursts: the zone" "$(bursts_print <<<"$b")" "(UTC+2)"
expect "spikes: the local day" "$(spikes_from "$now" 30 3 4 <<<"$j" | jq -c '[.spikes[].day]')" '["2026-07-14"]'
w="$(why_exp_from "$now" 14 <<<"$j")"
expect "why-expensive: the local day" "$(jq -r '.causes[] | select(.kind == "busyDay") | .day' <<<"$w")" "2026-07-14"
has "why-expensive: the zone" "$(why_exp_print <<<"$w")" "(UTC+2)"
e="$(evening_from "$now" "$((now - 7200))" '{}' '{"fires":[]}' null null </dev/null | evening_text)"
has "evening: local times and the zone" "$e" "2026-07-15 12:00 to 2026-07-15 14:00 UTC+2"
printf '{"at":"2026-07-13T22:30:00Z","platform":"vercel","name":"web","result":"failed"}\n' > "$(journal_file)"
has "notify: the failure in local time" "$(DEPLOYS_NOTIFY_FIXTURE="$(mktemp -d)" notify_findings 87600 | jq -r '.[].text')" "failed at 2026-07-14 00:30 UTC+2"
exit "$fails"
