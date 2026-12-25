# shellcheck shell=bash
# lib/x-slo.sh — `deploys slo`: a goal for how many deploys work, checked against the journal. For cron and CI.
#
#   deploys slo [--days 30] [--goal 95] [--project <p>] [--json]   every project against the goal; exit 1 when one is below
#   deploys slo --by-month [--months 6] [--goal 95] [--project <p>] [--json]   the same per calendar month (UTC), newest last
#   deploys slo set <percent>               the goal, more than 0 and up to 100, e.g. 95 or 99.5 (slo.json in the config folder)
#   deploys slo off                         remove the goal
#
# Success = starts / (starts + failures) of a project in the period, counted as `deploys digest` counts. A project with
# no start and no failure is not rated. `--goal` checks against a number of its own without writing it (a CI step).
# --by-month exits 1 when a project is below the goal in the newest month (the month that is still running).
# --exit-zero: 0 all the same. Without any goal the command prints the rates and says no goal is set (exit 0). `set` and `off` are refused in
# observer mode. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), CONFIG_DIR, atomic_write,
# require_write, die and die_usage.
# x-command: slo | a goal for how many deploys work (say 95%), checked per project against the journal, exit 1 below it | deploys slo [--days 30 | --by-month [--months 6]] [--goal 95] [--project <p>] [--exit-zero] [--json] | set <percent> | off

SLO_USAGE="Usage: deploys slo [--days 30 | --by-month [--months 6]] [--goal 95] [--project <p>] [--exit-zero] [--json] | slo set <percent> | slo off"

# slo_percent <text>: prints the number when it is a goal (more than 0, at most 100, two decimals at most); else fails.
slo_percent() {
  printf '%s' "$1" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,2})?$' || return 1
  jq -n --argjson p "$1" 'if $p > 0 and $p <= 100 then $p else error("out of range") end' 2>/dev/null || return 1
}

# slo_saved_goal: the goal of `deploys slo set`, or nothing (none set, or slo.json holds no goal).
slo_saved_goal() { [ ! -f "$CONFIG_DIR/slo.json" ] || jq -c '.percent | select(type == "number" and . > 0 and . <= 100)' "$CONFIG_DIR/slo.json" 2>/dev/null || true; }

# slo_from <now> <days> <goal or null> [<project>]: stdin is the journal.
slo_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson goal "$3" --arg project "${4:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    lines($now; $days) as $l
    | [ $l | map(select(started or .result == "failed") | select($project == "" or ((.name // "") | tostring) == $project))
        | group_by(key)[]
        | { project: (.[0] | key), deploys: (map(select(started)) | length), failures: (map(select(.result == "failed")) | length) }
        | . + { successPercent: ((.deploys * 1000 / (.deploys + .failures) | round) / 10),
                exact: (.deploys * 100 / (.deploys + .failures)) }
        | . + { met: (if $goal == null then null else (.exact >= $goal) end) } | del(.exact) ] as $rows
    | { days: $days, goalPercent: $goal, project: (if $project == "" then null else $project end),
        rows: ($rows | sort_by([.successPercent, .project])), below: ($rows | map(select(.met == false)) | length) }'
}

# slo_months_from <now> <months> <goal or null> [<project>]: stdin is the journal. The last <months> calendar months (UTC),
# oldest first, the running one last: {months:["2026-07",…], goalPercent, rows:[{project, cells:[{month, deploys,
# failures, successPercent|null, met|null}]}], belowNow}
slo_months_from() {
  jq -cRs --argjson now "$1" --argjson months "$2" --argjson goal "$3" --arg project "${4:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    def two: tostring | if length < 2 then "0" + . else . end;
    ($now | gmtime) as $g | ($g[0] * 12 + $g[1]) as $k
    | [ range($months - 1; -1; -1) as $i | ($k - $i) | "\(. / 12 | floor)-\((. % 12) + 1 | two)" ] as $ms
    | [ lines($now; $months * 31 + 1)[] | select(started or .result == "failed")
        | select($project == "" or ((.name // "") | tostring) == $project)
        | {p: key, m: (.t | strftime("%Y-%m")), d: started, f: (.result == "failed")} | select(.m as $m | $ms | index($m)) ]
    | group_by(.p)
    | map(. as $e | {project: $e[0].p, cells: [ $ms[] as $m | ($e | map(select(.m == $m))) as $c
          | ($c | map(select(.d)) | length) as $dn | ($c | map(select(.f)) | length) as $fn
          | {month: $m, deploys: $dn, failures: $fn,
             successPercent: (if $dn + $fn == 0 then null else (($dn * 1000 / ($dn + $fn)) | round) / 10 end),
             met: (if $goal == null or $dn + $fn == 0 then null else ($dn * 100 / ($dn + $fn)) >= $goal end)} ]})
    | sort_by(.project) as $rows
    | {months: $ms, goalPercent: $goal, project: (if $project == "" then null else $project end), rows: $rows,
       belowNow: ($rows | map(select(.cells[-1].met == false)) | length)}'
}

slo_months_print() {
  local j; j="$(cat)"
  jq -r '
    "Success of deploys per month (UTC)\(if .goalPercent != null then ", goal \(.goalPercent)%, * = below it" else " (no goal set: deploys slo set 95)" end)",
    (if (.rows | length) == 0 then "  nothing in the journal for these months"
     else (["  project"] + .months | @tsv),
          (.rows[] | ["  " + .project] + [.cells[] | if .successPercent == null then "-" else "\(.successPercent)%\(if .met == false then " *" else "" end)" end] | @tsv) end)' <<<"$j" | table
  jq -r 'if .belowNow > 0 then "\(.belowNow) below the goal this month." else empty end' <<<"$j"
}

slo_print() {
  jq -r '
    "Success of deploys, the last \(.days) days\(if .goalPercent != null then ", goal \(.goalPercent)%" else " (no goal set: deploys slo set 95)" end)",
    (if (.rows | length) == 0 then "  nothing in the journal for this time" else (.rows[] | "  \(if .met == false then "BELOW " elif .met == true then "ok    " else "      " end)\(.project)  \(.successPercent)%  (\(.deploys) deploy\(if .deploys == 1 then "" else "s" end), \(.failures) failure\(if .failures == 1 then "" else "s" end))") end),
    (if .below > 0 then "\(.below) below the goal." else empty end)'
}

x_slo_main() {
  local days=30 jf now goal=null project="" f="$CONFIG_DIR/slo.json" out p months=0 zero=0
  case "${1:-}" in
    set)
      [ "$#" -eq 2 ] || die_usage "Usage: deploys slo set <percent, more than 0 and up to 100>"
      p="$(slo_percent "$2")" || die_usage "Usage: deploys slo set <percent, more than 0 and up to 100, e.g. 95 or 99.5>"
      require_write "slo set"
      jq -nc --argjson p "$p" '{percent:$p}' | atomic_write "$f" || die "Could not write $f"
      echo "Goal set: $p% of the deploys of every project work."; return 0 ;;
    off)
      [ "$#" -eq 1 ] || die_usage "Usage: deploys slo off"
      require_write "slo off"; rm -f "$f" || die "Could not remove $f"; echo "Goal removed."; return 0 ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --goal) goal="$(slo_percent "${2:-}")" || die_usage "--goal takes a percent, more than 0 and up to 100 (95, 99.5)"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --exit-zero) zero=1 ;;
      --by-month) [ "$months" != 0 ] || months=6 ;;
      --months) case "${2:-}" in ''|*[!0-9]*|0|???*) die_usage "--months takes a number of months, 1 to 24" ;; esac
        [ "$2" -le 24 ] || die_usage "--months: 24 at most"; months="$2"; shift ;;
      *) die_usage "Unknown option $1. $SLO_USAGE" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  if [ "$goal" = null ] && [ -f "$f" ]; then
    goal="$(slo_saved_goal)"
    [ -n "$goal" ] || { echo "Warning: $f holds no goal between 0 and 100; set one with deploys slo set 95" >&2; goal=null; }
  fi
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  if [ "$months" != 0 ]; then
    out="$(slo_months_from "$now" "$months" "$goal" "$project" < "$jf")" || die "Could not read the journal"
    if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else printf '%s\n' "$out" | slo_months_print; fi
    [ "$zero" = 1 ] || [ "$(jq -r .belowNow <<<"$out")" = 0 ]; return
  fi
  out="$(slo_from "$now" "$days" "$goal" "$project" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else slo_print <<<"$out"; fi
  [ "$zero" = 1 ] || [ "$(jq -r .below <<<"$out")" = 0 ]
}
