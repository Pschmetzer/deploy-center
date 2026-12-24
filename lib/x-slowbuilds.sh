# shellcheck shell=bash
# lib/x-slowbuilds.sh — `deploys slowbuilds`: build times that got worse. Per project it compares the median of the
# newest successful builds (--recent, default 3) with the median of the older ones in the window (--days, default 30)
# and reports a project whose recent builds are more than --threshold percent (default 40) slower than usual.
# Reads only the journal (the `seconds` of "live" lines, which the app writes); a project needs at least 4 older
# builds to be compared, so one slow day on a young project is no alarm. Exit 1 when a project is slower (a gate for
# scripts, like `forecast`). Starts nothing and calls no platform. Sourced by deploys; uses journal_file, die, json.
# x-command: slowbuilds | projects whose newest builds are much slower than their usual build time | deploys slowbuilds [--days 30] [--recent 3] [--threshold 40] [--project <p>] [--json]

slowbuilds_from() {  # slowbuilds_from <now> <days> <recent> <threshold> <project>; stdin is the journal
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson recent "$3" --argjson thr "$4" --arg project "$5" '
    def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    [split("\n")[] | select(length > 0) | (try fromjson catch empty) | select(type == "object")
      | select(.result == "live" and (.seconds | type) == "number" and .seconds > 0 and (.at | type) == "string")
      | (.at | tostring | sub("\\.[0-9]+Z$"; "Z") | (try fromdateiso8601 catch null)) as $t | select($t != null and $t >= $now - $days * 86400 and $t <= $now)
      | select($project == "" or .name == $project)
      | {name:(.name // "" | tostring), platform:(.platform // "" | tostring), t:$t, s:.seconds}]
    | group_by([.platform, .name]) | map(sort_by(.t))
    | map(. as $g | ($g | length) as $n | ([$n - $recent, 0] | max) as $k
        | ($g[$k:] | map(.s)) as $r | ($g[0:$k] | map(.s)) as $b
        | {project:$g[0].name, platform:$g[0].platform, recentBuilds:($r | length), baselineBuilds:($b | length),
           recentSeconds:($r | med), usualSeconds:($b | med)}
        | if .baselineBuilds >= 4 and .recentBuilds >= 1 and .usualSeconds > 0
          then . + {percent:(((.recentSeconds / .usualSeconds - 1) * 100) | round), slower:(.recentSeconds * 100 > .usualSeconds * (100 + $thr))}
          else . + {percent:null, slower:false} end)
    | sort_by(-(.percent // -1000), .project) as $rows
    | {days:$days, thresholdPercent:$thr, recent:$recent, slower:($rows | map(select(.slower)) | length), projects:$rows}'
}

slowbuilds_print() {  # stdin is the JSON
  local j; j="$(cat)"
  echo "Build times of the last $(jq -r .days <<<"$j") days: the newest $(jq -r .recent <<<"$j") builds against the usual (median), alarm above +$(jq -r .thresholdPercent <<<"$j")%"
  if [ "$(jq '.projects | length' <<<"$j")" = 0 ]; then echo "  No timed builds in the journal for this time."; return 0; fi
  jq -r '.projects[] | [.project, .platform, (.percent // "-"), (.recentSeconds | round), ((.usualSeconds // 0) | round), .slower, .baselineBuilds] | @tsv' <<<"$j" |
    while IFS=$'\t' read -r name plat pct rs us slow nb; do
      if [ "$pct" = - ]; then echo "  $name ($plat): too few builds to compare ($nb older)"
      elif [ "$slow" = true ]; then echo "  SLOWER  $name ($plat): ${rs}s against usually ${us}s (+${pct}%)"
      else echo "  ok      $name ($plat): ${rs}s against usually ${us}s ($(printf '%+d' "$pct")%)"; fi
    done
  jq -r 'if .slower > 0 then "\(.slower) project(s) build slower than usual: look at new dependencies, a lost cache or a bigger bundle (deploys logs <project>)." else empty end' <<<"$j"
}

# slowbuilds_num <value> <max>: the number without leading zeros, when it is 1 to max (00 is zero, not a number).
slowbuilds_num() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  [ "${#1}" -le 4 ] || return 1
  [ $((10#$1)) -ge 1 ] && [ $((10#$1)) -le "$2" ] || return 1
  echo $((10#$1))
}

x_slowbuilds_main() {
  local days=30 recent=3 thr=40 project="" jf out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(slowbuilds_num "${2:-}" 999)" || die_usage "--days takes a number of days, 1 to 999"; shift ;;
      --recent) recent="$(slowbuilds_num "${2:-}" 99)" || die_usage "--recent takes a number of builds, 1 to 99"; shift ;;
      --threshold) thr="$(slowbuilds_num "${2:-}" 999)" || die_usage "--threshold takes a percent, 1 to 999"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --json) json=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys slowbuilds [--days 30] [--recent 3] [--threshold 40] [--project <p>] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_all_file)"
  if [ -s "$jf" ]; then out="$(slowbuilds_from "$(date +%s)" "$days" "$recent" "$thr" "$project" < "$jf")"; else out="$(slowbuilds_from "$(date +%s)" "$days" "$recent" "$thr" "$project" < /dev/null)"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else slowbuilds_print <<<"$out"; fi
  [ "$(jq .slower <<<"$out")" = 0 ]
}
