# shellcheck shell=bash
# lib/x-project-hygiene.sh — `deploys project-hygiene`: the projects that need tidying, from what this Mac already knows
# (the journal, owners.json and the cached team config). No network, nothing is changed.
#
#   deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]
#
# A project is every name the journal saw in the last year. Each one is looked at for:
#   stale      no deploy for --days (a clean-up candidate: costs and attack surface)
#   no-owner   nobody in owners.json looks after it (deploys owners set)
#   unguarded  in the team config, not ignored, and a production deploy needs no approval
#   failing    the newest deploy failed, and that was more than --failing-days ago
# The score is the share of projects without a finding. --min-score: exit 1 below it (a gate for scripts); else exit 0.
# Sourced by deploys; uses journal_file, owners_load and OWNERS_JQ (lib/x-owners.sh), team_effective, die_usage, json.
# x-command: project-hygiene | the projects to tidy up: no deploy for long, no owner, no approval rule, failing for days; a score (offline) | deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]

# project_hygiene_from <now> <days> <failing days> <owners map JSON> <effective team config JSON>: stdin is the journal.
project_hygiene_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson fdays "$3" --argjson o "$4" --argjson eff "$5" "$OWNERS_JQ""$PRMERGE_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def deploy: (.result == "live" or .result == "forced" or .result == "rollback" or .result == "failed"
                 or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    def ago($t): (($now - $t) / 86400 | floor);
    ($eff.projects // {}) as $team
    | [ split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts}
        | select(.t != null and .t <= $now and .t >= ($now - 365 * 86400))
        | select((.platform | IN("cli", "claude", "disk") | not) and ((.name // "") | tostring | length) > 0) ] as $j
    | [ $j | group_by((.platform // "" | tostring | ascii_downcase) + ":" + (.name | tostring))[]
        | (map(select(deploy)) | sort_by(.t)) as $d
        | (.[0] | {platform: (.platform // ""), name: .name}) as $p
        | ($d | last) as $last
        | ($d | map(select(.result == "live" or .result == "forced" or .result == "rollback" or .result == "other")) | last) as $good
        | ($team[$p.name] // null) as $tc
        | $p + {
            lastDeploy: ($last.at // null),
            owner: ($p | owner($o)),
            findings: [
              (if $last == null then {id:"stale", detail:"no deploy in the last year"}
               elif ago($last.t) >= $days then {id:"stale", detail:"no deploy for \(ago($last.t)) days"} else empty end),
              (if ($p | owner($o)) == null then {id:"no-owner", detail:"nobody looks after it (deploys owners set)"} else empty end),
              (if $tc != null and (($tc.ignored.value // false) != true) and ((($tc.approvals.value // 0) | tonumber? // 0) < 1)
               then {id:"unguarded", detail:"a production deploy needs no approval (deploy-center.json \"approvals\")"} else empty end),
              (if $last != null and $last.result == "failed" and ago($last.t) >= $fdays
               then {id:"failing", detail:"the newest deploy failed \(ago($last.t)) days ago\(if $good == null then "" else " (last good: \($good.at))" end)"} else empty end)
            ] } ]
    | sort_by(-(.findings | length), .name) as $ps
    | ($ps | length) as $n | ($ps | map(select((.findings | length) == 0)) | length) as $tidy
    | {days:$days, failingDays:$fdays, projects:$ps, total:$n, tidy:$tidy,
       score:(if $n == 0 then 100 else ($tidy * 100 / $n | floor) end),
       counts:([ $ps[].findings[].id ] | group_by(.) | map({key: .[0], value: length}) | from_entries)}'
}

project_hygiene_text() {   # the JSON above as lines
  jq -r '
    if .total == 0 then "No project in the journal of the last year yet."
    else "Project hygiene: \(.tidy) of \(.total) project(s) tidy (score \(.score))",
      (.projects[] | select((.findings | length) > 0) as $p | $p.findings[]
        | "  \(.id | . + (" " * ([10 - length, 1] | max)))\($p.name)\(if ($p.platform // "") != "" then " (\($p.platform))" else "" end): \(.detail)"),
      (if .tidy == .total then "Nothing to tidy." else "Reads only: nothing was changed." end)
    end'
}

x_project_hygiene_main() {
  local days=90 fdays=7 min="" o eff r
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; shift 2 ;;
      --failing-days) fdays="${2:-}"; shift 2 ;;
      --min-score) min="${2:-}"; shift 2 ;;
      *) die_usage "Usage: deploys project-hygiene [--days 90] [--failing-days 7] [--min-score <n>] [--json]" ;;
    esac
  done
  case "$days" in ''|*[!0-9]*) die_usage "--days takes a whole number of days" ;; esac
  case "$fdays" in ''|*[!0-9]*) die_usage "--failing-days takes a whole number of days" ;; esac
  case "$min" in *[!0-9]*) die_usage "--min-score takes a number from 0 to 100" ;; esac
  o="$(owners_load)"
  eff="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || eff=""
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$eff" || eff='{}'
  local jf; jf="$(journal_all_file)"
  r="$( { [ ! -s "$jf" ] || cat "$jf"; } | project_hygiene_from "$(date +%s)" "$days" "$fdays" "$o" "$eff")" || die "the journal could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"; else project_hygiene_text <<<"$r"; fi
  if [ -n "$min" ] && [ "$(jq -r '.score' <<<"$r")" -lt "$min" ]; then return 1; fi
  return 0
}
