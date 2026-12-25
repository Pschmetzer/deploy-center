#!/bin/bash
# deploys render-cost (lib/x-render-cost.sh), with made-up services and no network.
. "$(dirname "$0")/lib.sh"
set +e
# 2026-11-16T00:00:00Z: half of a 30-day month is over.
now=1794787200
svc='[{"name":"shop-web","type":"web_service","createdAt":"2026-01-02T10:00:00.123456Z","suspended":"not_suspended","serviceDetails":{"plan":"standard","numInstances":2}},
 {"name":"shop-worker","type":"background_worker","createdAt":"2026-11-16T00:00:00Z","suspended":"not_suspended","serviceDetails":{"plan":"starter","numInstances":1}},
 {"name":"shop-auto","type":"web_service","createdAt":"2026-01-02T10:00:00Z","serviceDetails":{"plan":"pro","numInstances":5,"autoscaling":{"enabled":true,"min":1,"max":8}}},
 {"name":"shop-old","type":"private_service","createdAt":"2026-01-02T10:00:00Z","suspended":"suspended","serviceDetails":{"plan":"pro","numInstances":1}},
 {"name":"shop-new-plan","type":"web_service","createdAt":"2026-01-02T10:00:00Z","serviceDetails":{"plan":"mystery"}},
 {"name":"shop-docs","type":"static_site","serviceDetails":{}},
 {"name":"shop-cron","type":"cron_job","serviceDetails":{"plan":"starter"}}]'
run() { DEPLOYS_LIB=1 SVC="$svc" DEPLOYS_TESTING=1 DEPLOYS_NOW=$now bash -c '. ./deploys 2>/dev/null; set +e
  render_services() { echo "$SVC"; }
  json=${J:-0}; x_render_cost_main "$@"' _ "$@" 2>&1; }
j="$(J=1 run)"
expect "sum a month: instances count, suspended is 0" "$(jq -r .usdPerMonth <<<"$j")" "142"
expect "so far: half the month" "$(jq -r '.services[] | select(.name == "shop-web") | .usdSoFar' <<<"$j")" "25"
expect "so far: created today" "$(jq -r '.services[] | select(.name == "shop-worker") | .usdSoFar' <<<"$j")" "0"
expect "autoscaling: the minimum" "$(jq -r '.services[] | select(.name == "shop-auto") | .instances' <<<"$j")" "1"
expect "unknown plan: named, not priced" "$(jq -c .unpriced <<<"$j")" '["shop-new-plan"]'
expect "static sites are not listed, crons are counted apart" "$(jq -r '"\(.services | length) \(.cronJobsNotCounted)"' <<<"$j")" "5 1"
t="$(run)"
has "text: the estimate and the price date" "$t" 'Estimate: $142 a month'
has "text: the date" "$t" "Prices of 2026-"
has "text: what is left out" "$t" "Cron jobs not counted: 1"
printf '{"mystery":10,"starter":0}' > "$tmp/prices.json"
expect "own prices replace and add" "$(DEPLOYS_RENDER_PRICES="$tmp/prices.json" J=1 run | jq -r .usdPerMonth)" "145"
printf '{"starter":"x"}' > "$tmp/prices.json"
DEPLOYS_RENDER_PRICES="$tmp/prices.json" run >/dev/null; expect "broken price file: refused" "$?" "1"
run --bad >/dev/null; expect "unknown option: exit 2" "$?" "2"
exit "$fails"
