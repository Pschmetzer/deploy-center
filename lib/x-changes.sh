# shellcheck shell=bash
# lib/x-changes.sh — `deploys changes <project>`: the change history of one project in one list, newest first: deploys,
# rollbacks, approvals, --force, refusals, notes and the iPhone app's entries (`deploys audit list --project`), with the
# rules that apply now and their hash (the `policy` of each journal line, so a line can be matched to the rules it ran
# under), and the escalation chain and SBOM address of deploy-center.json. Reads only.
#
#   deploys changes <project> [--days 90] [--json]
#
# Sourced by deploys; uses SELF, die, die_usage, json, policy_hash (lib/teampolicy.sh), team_effective.
# x-command: changes | the change history of one project: deploys, rollbacks, approvals, --force, refusals, notes and iPhone entries, newest first, with the rules' hash (reads only) | deploys changes <project> [--days 90] [--json]

# changes_from <audit list JSON> <rules hash or "">: {project, policy, entries (newest first), counts per action}.
changes_from() {
  jq -c --arg h "$2" '(if type == "array" then . else [] end) as $e
    | {policy:(if $h == "" then null else $h end), total:($e | length),
       counts:($e | group_by(.action // "other") | map({key:(.[0].action // "other"), value:length}) | from_entries),
       entries:($e | reverse)}' <<<"$1"
}

x_changes_main() {
  local p="" days=90 rows h="" eff r esc="{}" usage="Usage: deploys changes <project> [--days 90] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  rows="$("$SELF" audit list --project "$p" --days "$days" --json </dev/null)" || die "The history of $p could not be read (deploys audit list)"
  if declare -F team_effective >/dev/null && declare -F policy_hash >/dev/null; then
    eff="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || eff='{}'
    h="$(jq -c --arg n "$p" '.projects[$n] // empty | select([.[] | .from] | any(. != "default" and . != "platform")) | with_entries(.value |= .value)' <<<"$eff" 2>/dev/null)"
    [ -z "$h" ] || { esc="$(jq -c '{escalation:(.escalation // null), sbomUrl:(.sbomUrl // null)}' <<<"$h")"; h="$(policy_hash "$h")"; }
  fi
  r="$(changes_from "$rows" "$h" | jq -c --arg p "$p" --argjson d "$days" --argjson x "$esc" '{project:$p, days:$d} + . + ($x | with_entries(select(.value != null)))')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"; return 0; fi
  jq -r '"Changes of \(.project), last \(.days) days: \(.total)\(if .policy then " (rules now: \(.policy), deploys policy explain \(.project))" else "" end)",
    (if .escalation then "  Escalation: \(.escalation | join(" → "))" else empty end),
    (if .sbomUrl then "  SBOM: \(.sbomUrl)" else empty end),
    (.entries[] | "  \(.at // (.t | if type == "number" then todate else null end) // "-")  \(.action // "-")  \(.source // "-")  \(.by // "-")  \((.detail // "") | tostring | gsub("[\\x00-\\x1f]"; " ") | .[0:100])"),
    (if .total == 0 then "  nothing in this period" else empty end)' <<<"$r"
}
