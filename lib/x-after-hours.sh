# shellcheck shell=bash
# lib/x-after-hours.sh — `deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]`: deploys outside working
# hours (before --hours begins, from its end on, and all of Saturday and Sunday) in local time, per project, and how
# often deploys failed inside working hours against outside them.
#
# From the journal: a "deploy" is a line with the result live or a journaled start, as `deploys digest` counts; a failure
# counts in the hour it happened. The clock is this machine's (TZ), or --tz. `deploys when` counts failures per hour in
# UTC without working hours; this answers "how much happens after hours, and does it go worse then?". Read-only.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: after-hours | deploys outside working hours and at weekends (local time), per project, and the failure rate inside against outside | deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]

# after_hours_from <now> <days> <from hour> <to hour>: stdin is the journal; local time is the TZ of the process.
after_hours_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson from "$3" --argjson to "$4" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def rate(f; n): if n == 0 then null else ((f * 1000 / n) | round) / 10 end;
    [ lines($now; $days)[] | select(started or .result == "failed")
      | (.t | localtime) as $lt
      | {project: key, d: started, f: (.result == "failed"),
         after: ($lt[6] == 0 or $lt[6] == 6 or $lt[3] < $from or $lt[3] >= $to), weekend: ($lt[6] == 0 or $lt[6] == 6)} ] as $ev
    | ($ev | map(select(.after | not))) as $in | ($ev | map(select(.after))) as $out
    | {days: $days, hours: {from: $from, to: $to},
       inside: {deploys: ($in | map(select(.d)) | length), failures: ($in | map(select(.f)) | length)},
       outside: {deploys: ($out | map(select(.d)) | length), failures: ($out | map(select(.f)) | length),
                 weekend: ($out | map(select(.d and .weekend)) | length)},
       projects: ($out | map(select(.d)) | group_by(.project) | map({project: .[0].project, deploys: length, weekend: (map(select(.weekend)) | length)})
                  | sort_by([-.deploys, .project]))}
    | .inside.failureRate = rate(.inside.failures; .inside.deploys + .inside.failures)
    | .outside.failureRate = rate(.outside.failures; .outside.deploys + .outside.failures)'
}

after_hours_print() {
  jq -r '
    def two: tostring | if length < 2 then "0" + . else . end;
    def pct: if . == null then "-" else "\(.)%" end;
    "Deploys of the last \(.days) days, working hours \(.hours.from | two):00-\(.hours.to | two):00 on weekdays (local time)",
    "  inside:  \(.inside.deploys) deploy\(if .inside.deploys == 1 then "" else "s" end), \(.inside.failures) failure\(if .inside.failures == 1 then "" else "s" end) (\(.inside.failureRate | pct) failed)",
    "  outside: \(.outside.deploys) deploy\(if .outside.deploys == 1 then "" else "s" end) (\(.outside.weekend) at weekends), \(.outside.failures) failure\(if .outside.failures == 1 then "" else "s" end) (\(.outside.failureRate | pct) failed)",
    (if (.projects | length) > 0 then "  After hours, per project:", (.projects[0:20][] | "    \(.project)  \(.deploys)\(if .weekend > 0 then " (\(.weekend) at weekends)" else "" end)") else empty end),
    (if .inside.failureRate != null and .outside.failureRate != null and .outside.failureRate > .inside.failureRate and .outside.failures >= 2
     then "  Deploys after hours fail more often here: the window (deploys freeze add) can close those hours." else empty end)'
}

x_after_hours_main() {
  local days=30 from=8 to=18 tz="" jf now out h1 h2 project=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --hours)
        case "${2:-}" in [0-9][0-9]-[0-9][0-9]|[0-9]-[0-9][0-9]|[0-9]-[0-9]|[0-9][0-9]-[0-9]) ;; *) die_usage "--hours takes two hours, from-to: 08-18" ;; esac
        h1="${2%-*}"; h2="${2#*-}"; from=$((10#$h1)); to=$((10#$h2))
        [ "$from" -lt "$to" ] && [ "$to" -le 24 ] || die "--hours: the first hour must come before the second, 24 at most (08-18)"
        shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --tz)
        case "${2:-}" in ''|/*|*..*|*[!A-Za-z0-9_+/-]*) die_usage "--tz takes a time zone like Europe/Berlin" ;; esac
        if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$2" ]; then die_usage "--tz: the time zone \"$2\" is not known on this machine"; fi
        tz="$2"; shift ;;
      -h|--help) echo "Usage: deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]"; return 0 ;;
      *) die_usage "Unknown option $1. Usage: deploys after-hours [--days 30] [--hours 08-18] [--tz <zone>] [--project <p>] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  if [ -n "$project" ]; then
    local one; one="$(mktemp)" || die "Could not make a temporary file"
    trap_fn exit_rm "$one"   # the filtered copy of the journal goes on any exit, a die included
    jq -cR --arg p "$project" 'fromjson? | select(type == "object" and ((.name // "") | tostring) == $p)' < "$jf" > "$one" || true
    jf="$one"
  fi
  if [ -n "$tz" ]; then out="$(TZ="$tz" after_hours_from "$now" "$days" "$from" "$to" < "$jf")" || die "Could not read the journal"
  else out="$(after_hours_from "$now" "$days" "$from" "$to" < "$jf")" || die "Could not read the journal"; fi
  [ -z "$project" ] || rm -f "$jf"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else after_hours_print <<<"$out"; fi
}
