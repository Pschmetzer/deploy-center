# shellcheck shell=bash
# lib/x-why-expensive.sh — `deploys why-expensive [--days 7] [--json]`: why were the last days costly? The three biggest
# causes from the journal, one sentence each (IDEEN-NEU #190): the project that used most build minutes, the minutes
# lost on builds that failed, and the busiest day against the usual one. It compares with the same number of days before.
# `deploys why` explains one deploy; this one explains a period. Build minutes are the `seconds` of "live" and "failed"
# lines; the dollars come from your prices where `deploys prices` has one, else only minutes are named. Read-only.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ, die_usage.
# x-command: why-expensive | why the last days cost what they did: the three biggest causes in one sentence each (busiest project, failed builds, a busy day), from the journal | deploys why-expensive [--days 7] [--json]

# why_exp_from <now> <days>: stdin is the journal.
why_exp_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def timed: select((.result == "live" or .result == "failed") and (.seconds | type) == "number" and .seconds > 0);
    def mins: (map(.seconds) | add // 0) / 60;
    def r1: . * 10 | round / 10;
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now) | timed ] as $all
    | ($now - $days * 86400) as $since
    | ($all | map(select(.t >= $since))) as $cur
    | ($all | map(select(.t >= $since - $days * 86400 and .t < $since))) as $prev
    | ($cur | mins) as $total | ($prev | mins) as $before
    | ($cur | group_by(key) | map({project: .[0] | key, minutes: (mins | r1), builds: length}) | sort_by(-.minutes)) as $proj
    | ($cur | map(select(.result == "failed")) | {minutes: (mins | r1), builds: length}) as $failed
    | ($cur | group_by(.t | strflocaltime("%Y-%m-%d")) | map({day: (.[0].t | strflocaltime("%Y-%m-%d")), builds: length, minutes: (mins | r1)})) as $perday
    | ($perday | map(.builds) | sort) as $b
    | (if ($b | length) == 0 then 0 else $b[(($b | length) / 2 | floor)] end) as $median
    | ($perday | sort_by(-.builds) | first) as $busy
    | {days: $days, zone: ($now | zone), minutes: ($total | r1), before: ($before | r1),
       causes: ([
         (if ($proj | length) > 0 and $total > 0 then {kind: "project", project: $proj[0].project, minutes: $proj[0].minutes, builds: $proj[0].builds,
            share: ($proj[0].minutes * 100 / $total | round)} else empty end),
         (if $failed.builds > 0 and $total > 0 then {kind: "failed", builds: $failed.builds, minutes: $failed.minutes, share: ($failed.minutes * 100 / $total | round)} else empty end),
         (if $busy != null and $median > 0 and $busy.builds >= 2 * $median and ($perday | length) >= 3 then {kind: "busyDay", day: $busy.day, builds: $busy.builds, usual: $median} else empty end)
       ])}'
}

why_exp_print() {
  jq -r '
    if .minutes == 0 then "No timed builds in the journal for the last \(.days) days (\(.zone))."
    else "The last \(.days) days (\(.zone)) took \(.minutes) build minutes\(if .before > 0 then " (\(.before) in the \(.days) days before)" else "" end). The biggest causes:",
      (.causes[] | "  - " + (if .kind == "project" then "\(.project) used \(.minutes) minutes in \(.builds) builds, \(.share)% of all."
        elif .kind == "failed" then "\(.builds) failed builds burned \(.minutes) minutes, \(.share)% of all."
        else "\(.day) was a busy day: \(.builds) builds against \(.usual) on a usual day." end)),
      (if (.causes | length) == 0 then "  - nothing stands out." else empty end) end'
}

x_why_expensive_main() {
  local days=7 jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--days takes a number of days, 1 to 9999"; days="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys why-expensive [--days 7] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(set -o pipefail; why_exp_from "$now" "$days" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else why_exp_print <<<"$out"; fi
}
