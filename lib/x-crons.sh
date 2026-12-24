# shellcheck shell=bash
# lib/x-crons.sh — `deploys crons`: the Vercel cron jobs and Render's cron job services. Reads only.
#
#   deploys crons [<project>...] [--json]      exit 1 when the last run of a Render cron job that is on failed
#
# Vercel: `crons` of each project (GET /v9/projects, https://vercel.com/docs/rest-api/projects/update-an-existing-project,
# response): definitions (path, schedule), and disabledAt when they are off. Switching them off is in the project's
# settings at Vercel: no documented request does it from here. When a job last ran is not read for Vercel.
# Render: services of type cron_job (schedule, lastSuccessfulRunAt) and the newest cron_job_run_ended event of each in
# the last 30 days (GET /services/{id}/events, https://api-docs.render.com/reference/list-events; status successful,
# unsuccessful, canceled or pending). Without startTime that request looks back one hour only.
# Sourced by deploys; uses die_usage, json, provider_on, vercel_projects, render_services, render_call.
# x-command: crons | your Vercel and Render cron jobs: schedule, on/off and, on Render, the last run (reads only) | deploys crons [<project>...] [--json]

# cron_from <projects> <names JSON>: [{project, provider, enabled, crons:[{path, schedule}]}] of the projects that have any. Pure.
cron_from() {
  jq -c --argjson n "$2" '[.[] | select(($n | length) == 0 or (.name as $x | $n | index($x)))
    | select((.crons.definitions // []) | length > 0)
    | {project:.name, provider:"vercel", enabled:(.crons.disabledAt == null), crons:[.crons.definitions[] | {path, schedule}]}] | sort_by(.project)' <<<"$1"
}

# render_cron_last <service id> <since>: {at, status} of the newest run that ended since then, null when none did,
# "unknown" when the events could not be read.
render_cron_last() {
  local ev last=null start="$2"
  while :; do
    if ! ev="$( (render_call GET "/services/$1/events?type=cron_job_run_ended&limit=100&startTime=$(jq -rn --arg t "$start" '$t | @uri')") 2>/dev/null )" \
      || ! last="$(jq -c --argjson l "$last" 'if type != "array" then error("not a list") else
             [$l // empty] + [.[].event | select(.type == "cron_job_run_ended") | {at: .timestamp, status: .details.status}] | max_by(.at) end' <<<"$ev" 2>/dev/null)" \
      || [ -z "$last" ]; then echo '"unknown"'; return 0; fi
    # Render does not say in which order it lists: a full page may miss the newest run, so ask again from the newest seen.
    [ "$(jq length <<<"$ev")" -ge 100 ] && [ "$last" != null ] && [ "$(jq -r .at <<<"$last")" != "$start" ] || break
    start="$(jq -r .at <<<"$last")"
  done
  printf '%s\n' "$last"
}

# render_crons <services> <names JSON>: Render's cron jobs as entries of the same list, each with its last run.
render_crons() {
  local row out='[]' since
  since="$(date -u -v-30d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ)"
  while IFS= read -r row; do
    out="$(jq -c --argjson r "$row" --argjson l "$(render_cron_last "$(jq -r .id <<<"$row")" "$since")" \
      '. + [{project: $r.name, provider: "render", enabled: ($r.suspended != "suspended"),
             crons: [{schedule: $r.serviceDetails.schedule, last: $l, lastSuccess: $r.serviceDetails.lastSuccessfulRunAt}]}]' <<<"$out")"
  done < <(jq -c --argjson n "$2" '[.[] | select(.type == "cron_job") | select(($n | length) == 0 or (.name as $x | $n | index($x)))] | sort_by(.name) | .[]' <<<"$1")
  printf '%s\n' "$out"
}

x_crons_main() {
  local names=() want all svcs out='[]' render=0 usage="Usage: deploys crons [<project>...] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  want="$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')"
  ! provider_on render || render=1
  # Without Render, Vercel is asked in any case: with no key it says what is missing.
  if [ "$render" = 0 ] || provider_on vercel; then
    all="$(vercel_projects)" || return 1
    out="$(cron_from "$all" "$want")"
  fi
  if [ "$render" = 1 ]; then
    svcs="$(render_services)" || return 1
    out="$(jq -c --argjson r "$(render_crons "$svcs" "$want")" '. + $r' <<<"$out")"
  fi
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else
    jq -r 'def t: .[0:16] | sub("T"; " ") + " UTC";
      def ok: if .lastSuccess then ", last success \(.lastSuccess | t)" else "" end;
      def run: if .last == "unknown" then "last run unknown"
        elif .last == null then "no run ended in 30 days" + ok
        elif .last.status == "successful" then "ok \(.last.at | t)"
        else "\(if .last.status == "unsuccessful" then "FAILED" else .last.status end) \(.last.at | t)" + ok end;
      if length == 0 then "No cron jobs found."
      else (.[] | "\(.project)\(if .provider == "render" then " (Render)" else "" end)\(if .enabled then "" else " (switched off)" end):",
             (.crons[] | "  \(.schedule)  \(.path // run)")),
        (if any(.[]; .provider == "vercel") then "When a Vercel cron job last ran is not read here: see the project on Vercel." else empty end)
      end' <<<"$out"
  fi
  # Exit 1: the last run of a job that is on failed.
  jq -e 'all(.[] | select(.enabled) | .crons[]; (.last | objects | .status) != "unsuccessful")' <<<"$out" >/dev/null
}
