# shellcheck shell=bash
# lib/x-render-failures.sh — `deploys render-failures`: what crashed at Render in the last days, and why a service is
# suspended or out of build minutes. Reads only.
#
#   deploys render-failures [<service>...] [--days <n>] [--json]
#
# GET /v1/services, then GET /v1/services/{id}/events of each (https://api-docs.render.com/reference/list-events). Its
# `type` filter takes one type a request, so the events are read without it and picked here: server_failed,
# server_hardware_failure, image_pull_failed, pipeline_minutes_exhausted, service_suspended, suspender_added. Without
# startTime the request looks back one hour only. The service says whether it is suspended and by what (suspenders).
# Render has no event or suspender for "free hours used up" (https://render.com/docs/free): the cause is then what
# Render names, or not known. Exit 0 nothing found, 1 something found, 2 not all could be read.
# Sourced by deploys; uses die_usage, render_services, render_list (lib/x-render-expiry.sh).
# x-command: render-failures | what crashed at Render in the last days, and why a service is suspended (reads only; exit 1 if anything is) | deploys render-failures [<service>...] [--days <n>] [--json]

x_render_failures_main() {
  local usage="Usage: deploys render-failures [<service>...] [--days <n>] [--json]" days=7 names=() want svcs since row id ev out='[]' entry
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --json) json=1 ;;
      --days) [ "$#" -gt 1 ] || die_usage "$usage"; shift; days="$1" ;;
      -*) die_usage "$usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*|0|????*) die_usage "$usage" ;; esac
  want="$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')"
  svcs="$( (render_services) )" || return 2
  jq -e 'all(.[]; (.id? | type) == "string")' <<<"$svcs" >/dev/null 2>&1 || { echo "Render: the list of services could not be read" >&2; return 2; }
  local missing; missing="$(jq -r --argjson n "$want" '($n - [.[].name]) | join(", ")' <<<"$svcs")"
  [ -z "$missing" ] || { echo "Error: no Render service named $missing" >&2; return 2; }
  since="$(date -u -v-"${days}"d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$days days ago" +%Y-%m-%dT%H:%M:%SZ)"
  local read_n=0 total=0
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    id="$(jq -r .id <<<"$row")"; total=$((total + 1))
    if ev="$(render_list "/services/$id/events?limit=100&startTime=$(jq -rn --arg t "$since" '$t | @uri')" event)"; then read_n=$((read_n + 1)); else ev=null; fi
    entry="$(printf '%s\n%s\n' "$row" "$ev" | jq -cs '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      def why: (objects | [(.oomKilled | objects | "out of memory\(if .memoryLimit then " (limit \(.memoryLimit))" else "" end)"),
          (if .evicted == true then "evicted\(if .evictionReason then ": \(.evictionReason)" else "" end)" else empty end),
          (if .nonZeroExit then "exit status \(.nonZeroExit)" else empty end),
          (if .earlyExit == true then "exited early" else empty end),
          (if .timedOutSeconds or .timedOutReason then "timed out\(if .timedOutReason then ": \(.timedOutReason)" else "" end)" else empty end),
          (.unhealthy | strings | select(. != "") | "unhealthy: \(.)")] | join(", ")) // "";
      def what: (.details | objects) // {} | . as $d
        | {server_failed: "server failed: \(($d.reason | why) | if . == "" then "reason not given by Render" else . end)",
           server_hardware_failure: "hardware failure at Render",
           image_pull_failed: "image could not be pulled: \($d.message // "reason not given by Render")",
           pipeline_minutes_exhausted: "build minutes used up: Render builds nothing until there are minutes again",
           service_suspended: "service suspended", suspender_added: "a suspension was added"};
      .[0] as $s | .[1] as $ev
      | {service: ($s.name // $s.id | clean), id: ($s.id | clean),
         suspended: (if $s.suspended == "suspended" then true elif $s.suspended == "not_suspended" then false else null end),
         suspenders: [$s.suspenders | arrays | .[] | clean],
         read: ($ev != null),
         events: [($ev // [])[] | . as $e | (what[$e.type | strings]? // empty) as $w
                  | {at: ($e.timestamp // null), type: $e.type, what: ($w | clean)}] | sort_by(.at // "") | reverse}
      | select(.suspended != false or (.events | length) > 0 or (.read | not))')"
    [ -z "$entry" ] || out="$(printf '%s\n%s\n' "$out" "$entry" | jq -cs '.[0] + [.[1]]')"
  done < <(jq -c --argjson n "$want" '[.[] | select(($n | length) == 0 or (.name as $x | $n | index($x)))] | sort_by(.name) | .[]' <<<"$svcs")
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r --argjson days "$days" --argjson n "$read_n" --argjson total "$total" '
      def d: if . == null then "time not given" else .[0:16] | sub("T"; " ") + " UTC" end;
      def cause: {billing: "billing (Render does not say whether it is a payment, a usage limit or free hours)",
        user: "switched off by a user", admin: "suspended by an admin", parent_service: "its parent service is suspended",
        stuck_crashlooping: "it kept crashing", hipaa_enablement: "HIPAA setup"};
      (.[] | "\(.service):",
        (if .suspended == true then "  SUSPENDED: \([.suspenders[] | select(. != "unknown") | cause[.] // .] | if length == 0 then "cause not known (Render does not give it)" else join(", ") end)"
         elif .suspended == null then "  whether it is suspended is not known (Render did not say)" else empty end),
        (.events[] | "  \(.at | d)  \(.what)"),
        (if .read then empty else "  its events could not be read: what happened is not known" end)),
      if $n < $total then "\($total - $n) of \($total) service(s) could not be read."
      elif length == 0 then "No crash, suspension or used-up build minutes in the events of the last \($days) day(s) (\($total) service(s) read)."
      else empty end' <<<"$out"
  fi
  [ "$read_n" = "$total" ] || return 2
  jq -e 'length == 0' <<<"$out" >/dev/null
}
