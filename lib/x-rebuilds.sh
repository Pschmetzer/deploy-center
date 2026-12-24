# shellcheck shell=bash
# lib/x-rebuilds.sh — `deploys rebuilds`: the same commit built again and again by one project.
#
#   deploys rebuilds [--days 30] [--min 2] [--project <p>] [--json]
#
# From the journal: every start that names a commit. A project with --min or more starts of one commit is listed, the
# most re-runs first, with the first and the last time. Every re-run costs build minutes; many of them are a flaky build
# (`deploys flaky`), a retry by hand, or two triggers for one push. `double-builds` is the other case: one commit on two
# platforms or in two projects. Exit 0 always. Reads only; the journal is not changed. Sourced by deploys; uses
# journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage and json.
# x-command: rebuilds | the commits one project built more than once (re-runs cost build minutes; journal, reads only) | deploys rebuilds [--days 30] [--min 2] [--project <p>] [--json]

# rebuilds_from <now> <days> <min> [<project>]: stdin is the journal.
# {days, min, projects:[{project, commits, extraBuilds, worst:{sha, builds, first, last}, rows:[{sha, builds, first, last}]}]}
rebuilds_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson min "$3" --arg project "${4:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    [ lines($now; $days)[] | select(started and ((.sha // "") | tostring | test("^[0-9a-f]{7,40}$")))
        | select($project == "" or ((.name // "") | tostring) == $project)
        | {project: key, full: (.sha | tostring), at, t} ]
    | group_by([.project, .full])
    | map(select(length >= $min) | sort_by(.t) | {project: .[0].project, sha: (.[0].full[0:7]), builds: length, first: .[0].at, last: .[-1].at})
    | group_by(.project)
    | map(sort_by(-.builds) as $r | {project: $r[0].project, commits: ($r | length), extraBuilds: ($r | map(.builds - 1) | add),
        worst: ($r[0] | {sha, builds, first, last}), rows: ($r | map({sha, builds, first, last}))})
    | sort_by([-.extraBuilds, .project])
    | {days: $days, min: $min, projects: .}'
}

x_rebuilds_main() {
  local days=30 min=2 project="" usage="Usage: deploys rebuilds [--days 30] [--min 2] [--project <p>] [--json]" j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$((10#$2))"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0|1) die_usage "--min takes a number, 2 or more" ;; esac; min="$((10#$2))"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --json) json=1 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(rebuilds_from "$(date +%s)" "$days" "$min" "$project" < "$j")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r '
    if (.projects | length) == 0 then "No commit was built \(.min) times or more by one project in the last \(.days) days."
    else "Commits built again and again in the last \(.days) days (each re-run costs build minutes; flaky build, retry by hand or two triggers?):",
      (.projects[] | "  \(.project): \(.extraBuilds) re-run(s) over \(.commits) commit(s); most: \(.worst.sha) built \(.worst.builds) times, \(.worst.first[0:16]) to \(.worst.last[0:16])")
    end' <<<"$out"
}
