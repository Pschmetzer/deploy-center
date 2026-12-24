# shellcheck shell=bash
# lib/x-asof.sh — `deploys asof`: what was live a while ago, and what went live since (IDEEN-4 #108, "as a week ago").
# For "it worked last Tuesday, what changed?".
#
#   deploys asof <7d|36h|YYYY-MM-DD> [--project <p>] [--json]
#
# From the journal: for each project its last deploy at or before that moment (the commit, when) and the deploys after
# it up to now. A project with no deploy before then shows only what came after. A rollback counts as what changed, too.
# Reads only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: asof | what was live a while ago (7d, 36h or a date) and what went live since, per project (journal) | deploys asof <7d|36h|YYYY-MM-DD> [--project <p>] [--json]

# asof_from <now> <then epoch> <project or ""> : stdin is the journal.
# {then, projects:[{project, platform, name, then:{at, sha}|null, since:[{at, kind, sha}], changed}]}
asof_from() {
  jq -cRs --argjson now "$1" --argjson "then" "$2" --arg p "$3" "$INSIGHTS_JQ"'
    [ lines($now; 36500)[] | select(started or .result == "rollback" or .result == "failed")
      | select($p == "" or .name == $p)
      | {t, at, platform: ((.platform // "?") | tostring), name: ((.name // "?") | tostring),
         kind: (if started then "deploy" else .result end), sha: (((.sha // "") | tostring | .[0:7]) | if . == "" then null else . end)} ]
    | group_by([.platform, .name])
    | map(sort_by(.t) as $e
        | ([ $e[] | select(.t <= $then and .kind == "deploy") ] | last) as $was
        | ([ $e[] | select(.t > $then) ]) as $after
        | {project: "\($e[0].platform)/\($e[0].name)", platform: $e[0].platform, name: $e[0].name,
           then: (if $was == null then null else {at: $was.at, sha: $was.sha} end),
           since: ($after | map({at, kind, sha})),
           changed: ($after | any(.kind == "deploy" or .kind == "rollback"))})
    | sort_by([(if .changed then 0 else 1 end), .project])
    | {then: ($then | todate), projects: .}'
}

# asof_when <spec> <now>: the epoch a spec names (7d, 36h, 2026-12-01), or nothing.
asof_when() {
  case "$1" in
    [0-9]*d) [[ "$1" =~ ^[0-9]{1,4}d$ ]] && echo $(( $2 - 10#${1%d} * 86400 )) ;;
    [0-9]*h) [[ "$1" =~ ^[0-9]{1,5}h$ ]] && echo $(( $2 - 10#${1%h} * 3600 )) ;;
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) jq -nr --arg d "$1" '($d + "T23:59:59Z") | fromdateiso8601 | if . > $n and . - 86399 <= $n then $n else . end' --argjson n "$2" 2>/dev/null ;;  # today: up to now
  esac
}

x_asof_main() {
  local spec="" p="" now t j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; p="$2"; shift ;;
      -*) die_usage "Usage: deploys asof <7d|36h|YYYY-MM-DD> [--project <p>] [--json]" ;;
      *) [ -z "$spec" ] || die_usage "Usage: deploys asof <7d|36h|YYYY-MM-DD> [--project <p>] [--json]"; spec="$1" ;;
    esac
    shift
  done
  [ -n "$spec" ] || die_usage "Usage: deploys asof <7d|36h|YYYY-MM-DD> [--project <p>] [--json]"
  now="$(date +%s)"
  t="$(asof_when "$spec" "$now")" || t=""   # 99999d or 2026-13-45: no moment, said below (set -e would end it silently)
  [ -n "$t" ] || die_usage "\"$spec\" is no moment: use 7d, 36h or a date (YYYY-MM-DD, the end of that day, UTC)"
  [ "$t" -le "$now" ] || die_usage "$spec is in the future"
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(asof_from "$now" "$t" "$p" < "$j")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r '
    if (.projects | length) == 0 then "The journal has no deploy to compare with."
    else "Live at \(.then) (UTC), and what came after:",
      (.projects[] |
        "  \(.project): " + (if .then == null then "nothing deployed before then" else "\(.then.sha // "?") since \(.then.at)" end)
        + (if .changed then "" else "  (unchanged)" end),
        (.since[] | "      \(.at)  \(.kind)\(if .sha then " \(.sha)" else "" end)"))
    end' <<<"$out"
}
