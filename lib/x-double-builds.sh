# shellcheck shell=bash
# lib/x-double-builds.sh — `deploys double-builds`: the same commit of the same repository built on two platforms (or
# twice on one) in the journal (IDEEN-9 #42). A site that moved from Render to Vercel and still builds on both pays twice.
#
#   deploys double-builds [--days 30] [--json]
#
# From the journal: every start that names a repository and a commit; a pair (repo, commit) with starts on more than one
# platform, or more than one project of a platform, is listed with where it was built. Exit 1 when there is one (a hint
# for cron). Reads only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: double-builds | the same commit of a repo built on two platforms or by two projects (journal; exit 1 when found) | deploys double-builds [--days 30] [--json]

# double_builds_from <now> <days>: stdin is the journal.
# {days, groups:[{repo, sha, builds:[{platform, name, at}], platforms:[…]}]}
double_builds_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" "$INSIGHTS_JQ"'
    [ lines($now; $days)[] | select(started and ((.repo // "") | tostring | test("^[^/ ]+/[^/ ]+$")) and ((.sha // "") | tostring | test("^[0-9a-f]{7,40}$")))
      | {repo: (.repo | ascii_downcase), sha: (.sha[0:7]), platform: ((.platform // "?") | tostring), name: ((.name // "?") | tostring), at} ]
    | group_by([.repo, .sha])
    | map(select((map([.platform, .name]) | unique | length) > 1)
        | {repo: .[0].repo, sha: .[0].sha, builds: (map({platform, name, at}) | sort_by(.at)), platforms: (map(.platform) | unique)})
    | sort_by(.builds[-1].at) | reverse
    | {days: $days, groups: .}'
}

x_double_builds_main() {
  local days=30 j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      *) die_usage "Usage: deploys double-builds [--days 30] [--json]" ;;
    esac
    shift
  done
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(double_builds_from "$(date +%s)" "$days" < "$j")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r '
    if (.groups | length) == 0 then "No commit was built twice in the last \(.days) days."
    else "Commits built more than once in the last \(.days) days (each build costs; is an old project still on?):",
      (.groups[] | "  \(.repo) \(.sha): " + (.builds | map("\(.platform)/\(.name)") | unique | join(", ")))
    end' <<<"$out"; fi
  [ "$(jq '.groups | length' <<<"$out")" = 0 ]
}
