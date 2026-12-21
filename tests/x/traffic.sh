#!/bin/bash
# deploys traffic (lib/x-traffic.sh), with stand-ins.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1767232800
run() { DEPLOYS_LIB=1 DEPLOYS_VERCEL_TEAM=team_x bash -c '. ./deploys 2>/dev/null; set +e
  vercel_call() { echo "{\"targets\":{\"production\":{\"createdAt\":${AT:-1767225600000}}}}"; }
  vercel_run() { echo "vercel $*"; }
  x_traffic_main "$@"' _ "$@" 2>&1; }
o="$(run shop)"
has "since the deploy" "$o" "vercel metrics vercel.analytics.page_view.count --project shop --environment production --scope team_x --since 2026-01-01T00:00:00Z --until 2026-01-01T02:00:00Z"
has "the same time before" "$o" "--since 2025-12-31T22:00:00Z --until 2026-01-01T00:00:00Z"
o="$(AT=1767232200000 run shop)"
has "a young deploy: the time before is as short" "$o" "--since 2026-01-01T01:40:00Z --until 2026-01-01T01:50:00Z"
has "no live deploy" "$(AT=null run shop)" "no live deploy"
run >/dev/null; expect "a project is needed" "$?" "2"
exit "$fails"
