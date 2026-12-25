# shellcheck shell=bash
# lib/x-rhythm.sh — `deploys rhythm`: what deploying daily, every second day, twice a week or weekly would have cost with the
# pushes of the last days, and how long a change would have waited.
#
#   deploys rhythm [--days 30] [--at 18] [--project <p>] [--json]
#
# Uses the facts of `deploys simulate` (lib/savings.sh): each push to the deploy branch, the average build, its price. A push goes
# out with the next deploy time (--at, local hour) on a day of that rhythm: twice a week is Monday and Thursday, weekly is Monday.
# A deploy without a push costs nothing. Dollars are scaled to 30 days and are an estimate; a project without a price counts its
# builds only. Reads only. Sourced by deploys; uses load_savings, sv_facts, SV_JQ_LIB, table, die, die_usage, json.
# x-command: rhythm | what deploying daily, every 2 days, twice a week or weekly would have cost, and how long changes would have waited | deploys rhythm [--days 30] [--at 18] [--project <p>] [--json]

# rhythm_from <hour>: stdin is the JSON of sv_facts. Pure.
rhythm_from() {
  jq -c --argjson h "$1" "$SV_JQ_LIB"'
    . as $f | teamrate($f) as $team | ($f.now - $f.days * 86400) as $from | (30 / $f.days) as $k
    # The wall clock as seconds, so that days and hours are the local ones; day 0 was a Thursday.
    | def wall: . as $t | ($t | localtime | mktime);
      def rides($days): wall as $w | first(range(($w / 86400 | floor); ($w / 86400 | floor) + 9) | select(((. + 4) % 7) as $wd | . as $d
          | if $days == "even" then $d % 2 == 0 else ($days | index($wd)) != null end) | . * 86400 + $h * 3600 | select(. >= $w)) | {slot:., wait:(. - $w)};
    [ $f.projects[] | select(.selected != false) | . as $p | price($f; $p; $team).usd as $usd
      | {name, platform, problem:problem($p), usd:$usd, at:[($p.pushes.list // [])[].at | select(. >= $from)]} ] as $ps
    | {days:$f.days, at:$h, estimate:true, projects:($ps | map(select((.at | length) > 0)) | length),
       unread:($ps | map(select(.problem != null and (.at | length) == 0) | {name, problem})),
       noPrice:($ps | map(select((.at | length) > 0 and .usd == null) | .name)),
       options:[ (["push", null], ["daily", [0,1,2,3,4,5,6]], ["every2", "even"], ["twiceWeekly", [1,4]], ["weekly", [1]]) as [$key, $on]
         | [ $ps[] | . as $p | (if $on == null then (.at | map({slot:., wait:0})) else [.at[] | rides($on)] end) as $r
             | {n:(if $on == null then $r | length else $r | map(.slot) | unique | length end), waits:($r | map(.wait)), usd:$p.usd} ]
         | {rhythm:$key, builds:((map(.n) | add // 0) * $k | r1), usd:(map(select(.usd != null) | .n * .usd) | add // 0 | . * $k | r2),
            waitHours:((map(.waits) | add // []) | avg | if . then . / 3600 | r1 else null end), longestHours:((map(.waits) | add // []) | max | if . then . / 3600 | r1 else null end)} ]}
    # The step that saves most per hour of waiting it adds: the rhythm to start with.
    | .options as $o | .suggest = ($o[1:] | map(select(.builds < $o[0].builds)) | if length == 0 then null else max_by((if $o[0].usd > 0 then $o[0].usd - .usd else $o[0].builds - .builds end) / ((.waitHours // 0) + 12)) | .rhythm end)'
}

rhythm_print() {
  jq -r 'def nm: {push:"every push", daily:"once a day", every2:"every 2 days", twiceWeekly:"Mon and Thu", weekly:"Mondays"}[.];
    if (.options[0].builds) == 0 then "No push in the last \(.days) days."
    else (["Rhythm", "Builds/month", "≈ $/month", "waits", "longest"] | @tsv),
      (.options[] | [(.rhythm | nm), .builds, .usd, "\(.waitHours // 0) h", "\(.longestHours // 0) h"] | @tsv) end' <<<"$1" | table
  jq -r 'def nm: {daily:"once a day", every2:"every 2 days", twiceWeekly:"Monday and Thursday", weekly:"Mondays"}[.];
    (if .suggest then "\nMost saved for the wait: \(.suggest | nm), at \(.at):00. An estimate from \(.projects) project(s) and \(.days) days." else empty end),
    (if (.noPrice | length) > 0 then "Without a price (builds counted, dollars not): \(.noPrice | join(", "))" else empty end),
    (.unread[] | "Not read: \(.name): \(.problem)")' <<<"$1"
}

x_rhythm_main() {
  local days=30 at=18 out facts SV_ONLY_PROJECT="" usage="Usage: deploys rhythm [--days 1 to 90] [--at 0 to 23] [--project <p>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]{1,2}$ ]] && days=$((10#$days)) && [ "$days" -ge 1 ] && [ "$days" -le 90 ] || die_usage "$usage"; shift ;;
      --at) at="${2:-}"; [[ "$at" =~ ^[0-9]{1,2}$ ]] && at=$((10#$at)) && [ "$at" -le 23 ] || die_usage "$usage"; shift ;;
      --project) SV_ONLY_PROJECT="${2:-}"; [ -n "$SV_ONLY_PROJECT" ] || die_usage "$usage"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  load_savings
  facts="$(sv_facts simulate "$days")" || return 1
  [ -z "$SV_ONLY_PROJECT" ] || jq -e 'any(.projects[]; .selected != false)' <<<"$facts" >/dev/null || die "No project matches --project $SV_ONLY_PROJECT"
  out="$(rhythm_from "$at" <<<"$facts")" || die "The rhythm could not be worked out."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else rhythm_print "$out"; fi
}
