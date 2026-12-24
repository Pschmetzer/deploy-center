#!/bin/bash
# deploys crons (lib/x-crons.sh), with a stand-in vercel_projects.
. "$(dirname "$0")/lib.sh"
set +e
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  vercel_projects() { echo "[{\"name\":\"shop\",\"crons\":{\"disabledAt\":null,\"definitions\":[{\"host\":\"h\",\"path\":\"/api/a\",\"schedule\":\"0 5 * * *\"}]}},{\"name\":\"old\",\"crons\":{\"disabledAt\":5,\"definitions\":[{\"path\":\"/b\",\"schedule\":\"@daily\"}]}},{\"name\":\"none\"}]"; }
  json="$1"; shift; x_crons_main "$@"' _ "$@" 2>&1; }
expect "json" "$(run 1 | jq -c 'map([.project, .enabled, .crons[0].path])')" '[["old",false,"/b"],["shop",true,"/api/a"]]'
o="$(run 0)"
has "text" "$o" "0 5 * * *  /api/a"
has "switched off is said" "$o" "old (switched off):"
expect "a named project" "$(run 1 shop | jq length)" "1"

# Render: cron job services with the last run of each, from their events (stand-in services and events).
rrun() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  provider_on() { [ "$1" = render ]; }
  render_services() { echo "[{\"id\":\"crn-1\",\"name\":\"nightly\",\"type\":\"cron_job\",\"suspended\":\"not_suspended\",\"serviceDetails\":{\"schedule\":\"0 3 * * *\",\"lastSuccessfulRunAt\":\"2026-01-01T03:00:05Z\"}},{\"id\":\"crn-2\",\"name\":\"sync\",\"type\":\"cron_job\",\"suspended\":\"not_suspended\",\"serviceDetails\":{\"schedule\":\"@hourly\"}},{\"id\":\"crn-3\",\"name\":\"mail\",\"type\":\"cron_job\",\"suspended\":\"not_suspended\",\"serviceDetails\":{\"schedule\":\"@daily\"}},{\"id\":\"srv-1\",\"name\":\"web\",\"type\":\"web_service\"}]"; }
  render_call() { case "$2" in
    */crn-1/events*startTime=*) echo "[{\"event\":{\"type\":\"cron_job_run_ended\",\"timestamp\":\"2026-01-01T03:00:05Z\",\"details\":{\"status\":\"successful\"}}},{\"event\":{\"type\":\"cron_job_run_ended\",\"timestamp\":\"2026-01-02T03:00:09Z\",\"details\":{\"status\":\"unsuccessful\"}}}]" ;;
    */crn-2/events*) echo "[]" ;;
    *) echo "Error: no" >&2; exit 1 ;;
  esac; }
  json="$1"; shift; x_crons_main "$@"' _ "$@" 2>&1; }
o="$(rrun 1)"
expect "render: the newest run, none, and not readable" "$(jq -c 'map([.project, .crons[0].last])' <<<"$o")" '[["mail","unknown"],["nightly",{"at":"2026-01-02T03:00:09Z","status":"unsuccessful"}],["sync",null]]'
o="$(rrun 0)"; expect "render: a failed last run is exit 1" "$?" 1
has "render: the failure and the last success" "$o" "0 3 * * *  FAILED 2026-01-02 03:00 UTC, last success 2026-01-01 03:00 UTC"
has "render: no run" "$o" "@hourly  no run ended in 30 days"
rrun 0 sync >/dev/null; expect "render: exit 0 without a failure" "$?" 0

# A full page listed oldest first: the newest run is not on the first page.
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  render_call() { case "$2" in
    *startTime=2026-01-05T00%3A01%3A39Z) echo "[{\"event\":{\"type\":\"cron_job_run_ended\",\"timestamp\":\"2026-01-06T00:00:00Z\",\"details\":{\"status\":\"unsuccessful\"}}}]" ;;
    *) jq -nc "[range(100) | {event: {type: \"cron_job_run_ended\", timestamp: (1767571200 + . | todate), details: {status: \"successful\"}}}]" ;;
  esac; }
  render_cron_last crn-1 2026-01-01T00:00:00Z' 2>&1)"
expect "render: the newest run also behind a full page" "$(jq -r '"\(.at) \(.status)"' <<<"$o")" "2026-01-06T00:00:00Z unsuccessful"
exit "$fails"
