# shellcheck shell=bash
# lib/x-wrapped.sh — `deploys wrapped`: the year in deploys, from the journal.
#
#   deploys wrapped [--year 2026] [--compare] [--markdown] [--json]
#
# How many deploys went live (live and forced), were started from a terminal without an outcome in the journal, failed
# and were rolled back; how many projects; the project shipped
# most; the busiest day, month and weekday; the fastest and slowest build; the build time in all; the longest run of
# deploys that went live without a failure in between; the first and the last deploy of the year. Dates are this
# Mac's local dates. Reads only. The Mac app copies the same review from the journal's Markdown menu. Sourced by
# deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die_usage, json, DEPLOYS_NOW (tests).
# x-command: wrapped | the year in deploys: how many, the busiest day, the fastest build, the longest run without a failure | deploys wrapped [--year 2026] [--compare] [--markdown] [--json]

# wrapped_from <year>: stdin is the journal; one JSON object. Pure.
wrapped_from() {
  jq -cRs --argjson y "$1" "$INSIGHTS_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def top(f): group_by(f) | map({key: (.[0] | f), n: length}) | sort_by([-.n, .key]) | .[0] // null;
    [split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts} | select(.t != null)
      | . + {day: (.t | strflocaltime("%Y-%m-%d")), month: (.t | strflocaltime("%Y-%m")), wd: (.t | strflocaltime("%A")),
             year: (.t | strflocaltime("%Y") | tonumber)}
      | select(.year == $y and (.platform | IN("cli", "claude", "disk") | not))] | sort_by(.t) as $all
    | [$all[] | select(.result == "live" or .result == "forced")] as $live
    | ($all | open_starts) as $started
    | ($live + $started | sort_by(.t)) as $out
    | [$live[] | select((.seconds | type) == "number" and .seconds > 0)] as $timed
    | ($out + [$all[] | select(.result == "failed")] | sort_by(.t)
       | reduce .[] as $e ({cur: 0, best: 0}; if $e.result == "failed" then .cur = 0 else .cur += 1 | .best = ([.best, .cur] | max) end) | .best) as $run
    | {year: $y,
       live: ($live | length),
       started: ($started | length),
       failed: ([$all[] | select(.result == "failed")] | length),
       rollbacks: ([$all[] | select(.result == "rollback")] | length),
       projects: ([$out[] | .name] | unique | length),
       topProject: ($out | top(.name) | if . then {name: .key, deploys: .n} else null end),
       busiestDay: ($out | top(.day) | if . then {day: .key, deploys: .n} else null end),
       busiestMonth: ($out | top(.month) | if . then {month: .key, deploys: .n} else null end),
       busiestWeekday: ($out | top(.wd) | if . then {weekday: .key, deploys: .n} else null end),
       fastest: ($timed | min_by(.seconds) | if . then {name, seconds: (.seconds | round), day} else null end),
       slowest: ($timed | max_by(.seconds) | if . then {name, seconds: (.seconds | round), day} else null end),
       buildHours: (([$timed[] | .seconds] | add // 0) / 3600 * 10 | round / 10),
       longestRun: $run,
       first: ($out | first | if . then {name, day} else null end),
       last: ($out | last | if . then {name, day} else null end)}'
}

# wrapped_dur <seconds>: "42s", "3m 05s". Pure.
wrapped_dur() { if [ "$1" -lt 60 ]; then echo "${1}s"; else printf '%dm %02ds\n' $(( $1 / 60 )) $(( $1 % 60 )); fi; }

# wrapped_print <JSON> <markdown 0|1>
wrapped_print() {
  local w="$1" md="$2" y live b
  y="$(jq -r .year <<<"$w")"; live="$(jq -r '.live + .started' <<<"$w")"
  if [ "$live" = 0 ]; then echo "No deploy went live in $y (as far as the journal knows)."; return 0; fi
  b="  "; [ "$md" = 1 ] && b="- "
  if [ "$md" = 1 ]; then echo "## $y in deploys"; echo; else echo "$y in deploys"; fi
  jq -r --arg b "$b" '
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    "\($b)\(if .started == 0 then "\(plural(.live; "deploy")) went live" elif .live == 0 then "\(plural(.started; "deploy")) started"
      else "\(plural(.live; "deploy")) went live, \(.started) more started" end) across \(plural(.projects; "project")); \(.failed) failed, \(plural(.rollbacks; "rollback"))",
    (if .topProject then "\($b)shipped most: \(.topProject.name) (\(.topProject.deploys))" else empty end),
    (if .busiestDay then "\($b)busiest day: \(.busiestDay.day) (\(.busiestDay.deploys))" else empty end),
    (if .busiestMonth then "\($b)busiest month: \(.busiestMonth.month) (\(.busiestMonth.deploys))" else empty end),
    (if .busiestWeekday then "\($b)busiest weekday: \(.busiestWeekday.weekday)" else empty end),
    "\($b)longest run without a failure: \(plural(.longestRun; "deploy"))",
    (if .buildHours > 0 then "\($b)build time in all: \(.buildHours) h" else empty end),
    (if .first then "\($b)first: \(.first.name) on \(.first.day), last: \(.last.name) on \(.last.day)" else empty end)' <<<"$w"
  local k sec nm dy
  for k in fastest slowest; do
    # Tab-separated, so "my app" stays one name; without a timed build there is nothing to read.
    IFS=$'\t' read -r sec nm dy < <(jq -r --arg k "$k" '.[$k] // empty | "\(.seconds)\t\(.name)\t\(.day)"' <<<"$w") || true
    [ -z "${sec:-}" ] || echo "${b}$k build: $(wrapped_dur "$sec") ($nm, $dy)"
    sec=""
  done
}

# wrapped_before <now> <year>: stdin is the journal; when the year after <year> is still running, only what happened up to the
# same day and hour a year ago, so that January is not held against a whole year. Pure.
wrapped_before() {
  jq -cR --argjson now "$1" --argjson y "$2" '($now | strflocaltime("%Y") | tonumber) as $this | ($now | strflocaltime("%m-%dT%H:%M:%S")) as $upto
    | . as $l | fromjson? | select(type == "object") | (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) as $t
    | select($t != null and ($this != $y + 1 or ($t | strflocaltime("%m-%dT%H:%M:%S")) <= $upto)) | $l | fromjson'
}

# wrapped_against <JSON with .before> <markdown 0|1>: this year beside the one before, each figure with its change.
wrapped_against() {
  jq -r --arg b "$([ "$2" = 1 ] && echo "- " || echo "  ")" '. as $w | .before as $o
    | def row($n; $x; $y): "\($b)\($n): \($x) (\($y)\(if $y > 0 then ", \((($x - $y) * 100 / $y | round) as $p | if $p > 0 then "+\($p)" else "\($p)" end) %" else "" end))";
    if ($o.live + $o.started + $o.failed) == 0 then "\($b)no year before to compare with: the journal has nothing from \($o.year)"
    else "\(if $b == "- " then "\n### " else "" end)Beside \($o.year)\(if $b == "- " then "\n" else ", up to the same day while the year runs:" end)",
      row("deploys"; $w.live + $w.started; $o.live + $o.started), row("failed"; $w.failed; $o.failed), row("rollbacks"; $w.rollbacks; $o.rollbacks),
      row("projects"; $w.projects; $o.projects), row("build hours"; $w.buildHours; $o.buildHours) end' <<<"$1"
}

x_wrapped_main() {
  local year="" md=0 jf w now cmp=0 b usage="Usage: deploys wrapped [--year 2026] [--compare] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --year) year="${2:-}"; [[ "$year" =~ ^[0-9]{4}$ ]] || die_usage "--year takes a year like 2026"; shift ;;
      --markdown|--md) md=1 ;;
      --compare) cmp=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  if [ -z "$year" ]; then
    now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
    year="$(jq -nr --argjson t "$now" '$t | strflocaltime("%Y")')"
  fi
  jf="$(journal_all_file)"
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | wrapped_from "$year")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  if [ "$cmp" = 1 ]; then
    now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
    b="$( { [ ! -s "$jf" ] || cat "$jf"; } | wrapped_before "$now" "$((10#$year - 1))" | wrapped_from "$((10#$year - 1))")" || b=""
    [ -n "$b" ] || die "Could not read the journal $jf."
    w="$(jq -c --argjson b "$b" '.before = ($b | {year, live, started, failed, rollbacks, projects, buildHours})' <<<"$w")"
  fi
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  wrapped_print "$w" "$md"
  [ "$cmp" = 0 ] || wrapped_against "$w" "$md"
}
