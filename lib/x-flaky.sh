# shellcheck shell=bash
# lib/x-flaky.sh — `deploys flaky`: projects whose build fails and then works again soon after, without a pause that
# looks like a fix. A hint that a retry helped (a flaky test, a slow registry), not a verdict.
#
#   deploys flaky [--days 30] [--within 30m] [--min 2] [--json]
#
# From the journal: a failure followed by a start of the same project within --within (default 30 minutes) counts as one
# quick retry, unless both lines name their commit (`sha`, which the app writes) and the commits differ: then a new
# commit fixed it, which is no retry. A retry at the very same commit is counted as `sameCommit` too (the surest sign).
# A project with at least --min of them in the period is listed, the most first. `recovery` says how long
# failures last; this says which projects keep failing and passing again. Read-only. Sourced by deploys; uses
# journal_file, INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: flaky | projects whose builds fail and pass again within minutes (a retry helped), from the journal | deploys flaky [--days 30] [--within 30m] [--min 2] [--json]

# flaky_from <now> <days> <within seconds> <min>: stdin is the journal.
flaky_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson within "$3" --argjson min "$4" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def sha: (.sha // "" | tostring | ascii_downcase);
    def same($a; $b): ($a | sha) != "" and ($b | sha) != "" and (($a | sha) | startswith($b | sha) or (($b | sha) | startswith($a | sha)));
    def newfix($a; $b): ($a | sha) != "" and ($b | sha) != "" and (same($a; $b) | not);
    lines($now; $days) as $l
    | [ $l | map(select(started or .result == "failed")) | group_by(key)[]
        | (sort_by(.t)) as $e
        | { project: (.[0] | key),
            failures: ($e | map(select(.result == "failed")) | length),
            quick: [ range(0; ($e | length) - 1) as $i | select($e[$i].result == "failed" and ($e[$i + 1] | started)
                       and ($e[$i + 1].t - $e[$i].t) <= $within and (newfix($e[$i]; $e[$i + 1]) | not)) | same($e[$i]; $e[$i + 1]) ] }
        | {project, failures, retries: (.quick | length), sameCommit: (.quick | map(select(.)) | length)} ]
    | map(select(.retries >= $min)) | sort_by([-.retries, .project]) as $rows
    | {days: $days, withinSeconds: $within, min: $min, rows: $rows}'
}

flaky_print() {
  jq -r '
    "Quick retries, the last \(.days) days: a failure and a start of the same project within \(.withinSeconds / 60 | floor) minutes (at least \(.min))",
    (if (.rows | length) == 0 then "  none" else (.rows[] | "  \(.project)  \(.retries) quick retr\(if .retries == 1 then "y" else "ies" end) of \(.failures) failure\(if .failures == 1 then "" else "s" end)\(if .sameCommit > 0 then " (\(.sameCommit) at the same commit)" else "" end)") end),
    "  A hint that a retry helped (a flaky test, a slow registry), not a verdict. A new commit in between is no retry."'
}

x_flaky_main() {
  local days=30 within=1800 min=2 jf now n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--min takes a number, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--min takes a number, 1 or more"; min="$2"; shift ;;
      --within)
        case "${2:-}" in
          *m) n="${2%m}"; [ "${#n}" -le 4 ] || n="" ;;
          *h) n="${2%h}"; case "$n" in ''|*[!0-9]*|?????*) n="" ;; *) n=$((10#$n * 60)) ;; esac ;;
          *) n="" ;;
        esac
        case "$n" in ''|*[!0-9]*|0) die_usage "--within takes minutes or hours: 30m, 2h" ;; esac; [ -n "${n//0/}" ] || die_usage "--within takes minutes or hours: 30m, 2h"
        # 10#: "08" is eight, not a bad octal number.
        within=$((10#$n * 60)); shift ;;
      *) die_usage "Unknown option $1. Usage: deploys flaky [--days 30] [--within 30m] [--min 2] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "$within" -le 86400 ] || die "--within: 24h at most"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  if [ "${json:-0}" = 1 ]; then flaky_from "$now" "$days" "$within" "$min" < "$jf" | jq .
  else flaky_from "$now" "$days" "$within" "$min" < "$jf" | flaky_print; fi
}
