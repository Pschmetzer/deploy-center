# shellcheck shell=bash
# lib/x-project-budget.sh — `deploys project-budget`: a monthly warning line per project next to the one budget of
# `deploys budget` and the team limits of `deploys team-budget` (IDEEN-13 #8). Each project's share of the spend comes
# from `deploys forecast` (Vercel's billing shared by the project's deploys this month, projected to the end of it).
#
#   deploys project-budget set <project> <usd a month>      group:<name> is one line for a whole `deploys group` (a client)
#   deploys project-budget off <project>
#   deploys project-budget [status] [--warn 80] [--json]     exit 1 when a project's forecast is over its line
#
# The lines live in project-budgets.json ({"projects": {"<name>": {"monthlyUsd": 10}}}). A warning only: nothing is
# stopped or started here (the brake of deploy-changed --yes stays the shared budget). Render and the other platforms
# have no billing API: their projects show "unknown". Sourced by deploys; uses CONFIG_DIR, BUDGET, budget_spent,
# load_savings, forecast_from, journal_file, atomic_write, die, die_usage, json.
# x-command: project-budget | a monthly warning line per project, from the forecast of deploys forecast (exit 1 over it) | deploys project-budget set <project> <usd> | off <project> | [status] [--warn 80] [--json]

pbudget_file() { echo "$CONFIG_DIR/project-budgets.json"; }
pbudget_load() { jq -c 'if (.projects | type) == "object" then . else {projects:{}} end' "$(pbudget_file)" 2>/dev/null || echo '{"projects":{}}'; }

# A damaged project-budgets.json reads as empty: writing over it would drop every other line.
pbudget_check() {
  [ ! -s "$(pbudget_file)" ] || jq -e 'type == "object" and ((.projects // {}) | type) == "object"' "$(pbudget_file)" >/dev/null 2>&1 ||
    die "$(pbudget_file) is damaged: nothing was changed. Fix it first (deploys lint)."
}

# pbudget_rows <limits json> <forecast json> <warn percent>: [{project, monthlyUsd, deploys, projectedUsd, percent,
# warning}], a project with a line that did not deploy this month is there with 0 deploys and $0. A line "group:<name>"
# sums the members of that group of groups.json (the optional fourth argument).
pbudget_rows() {
  local groups="${4:-}"; [ -n "$groups" ] || groups='{}'
  jq -nc --argjson c "$1" --argjson f "$2" --argjson warn "$3" --argjson g "$groups" '
    ($f.projects // []) as $per
    | [ $c.projects | to_entries[] | select((.value.monthlyUsd | type) == "number" and .value.monthlyUsd > 0) | .key as $n | .value.monthlyUsd as $l
        | (if ($n | startswith("group:")) then ($g[$n[6:]] // []) else [$n] end | map(ascii_downcase)) as $want
        | ([ $per[] | select((.name | ascii_downcase) as $a | (((.platform // "") | ascii_downcase) + ":" + $a) as $b | any($want[]; . == $a or . == $b)) ]) as $m
        | ($m | map(.deploys) | add // 0) as $d
        | (if ($m | length) == 0 then (if $f.spentUsd == null then null else 0 end)
           elif ($m | any(.estimateUsd == null)) then null
           else ($m | map(.estimateUsd) | add) end) as $p
        | {project:$n, monthlyUsd:$l, deploys:$d, projectedUsd:$p,
           percent:(if $p == null then null else (($p / $l * 100) | round) end),
           warning:(if $p == null then null elif $p > $l then "over" elif $p >= $l * $warn / 100 then "near" else null end)} ]
    | sort_by([(if .warning == "over" then 0 elif .warning == "near" then 1 else 2 end), .project])'
}

pbudget_print() {  # stdin: the rows
  jq -r '
    if length == 0 then "No project budget (deploys project-budget set <project> 10). The shared budget: deploys budget"
    else "Build spend per project this month, forecast to the end of the month (an estimate from deploys forecast):",
      (.[] | "  \(.project): " +
        (if .projectedUsd == null then "unknown (no billing for its platform, or Vercel billing could not be read), line $\(.monthlyUsd)"
         else "about $\(.projectedUsd) of $\(.monthlyUsd) (\(.percent) %), \(.deploys) deploy\(if .deploys == 1 then "" else "s" end) so far" end) +
        (if .warning == "over" then "  OVER" elif .warning == "near" then "  near the line" else "" end))
    end'
}

pbudget_status() {
  local warn=80 spent limit j f rows
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--warn takes a percent of the line, 1 or more" ;; esac; warn="$2"; shift ;;
      *) die_usage "Usage: deploys project-budget [status] [--warn 80] [--json]" ;;
    esac
    shift
  done
  if [ "$(pbudget_load | jq '.projects | length')" = 0 ]; then
    rows='[]'
  else
    declare -F budget_spent >/dev/null || load_savings
    spent="$(budget_spent 2>/dev/null | jq -c '.spentUsd' 2>/dev/null)" || spent=""; [ -n "$spent" ] || spent=null
    limit=null
    j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
    f="$(forecast_from "$(date +%s)" "$spent" "$limit" "$warn" < "$j")" || die "Could not read the journal"
    rows="$(pbudget_rows "$(pbudget_load)" "$f" "$warn" "$(groups_read)")" || die "Could not read the project budgets"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c '{month:(now | strftime("%Y-%m")), projects:.}' <<<"$rows"; else pbudget_print <<<"$rows"; fi
  [ "$(jq '[.[] | select(.warning == "over")] | length' <<<"$rows")" = 0 ]
}

x_project_budget_main() {
  local sub="${1:-status}" p usd f
  [ "$#" -eq 0 ] || shift
  f="$(pbudget_file)"
  case "$sub" in
    set)
      p="${1:-}"; usd="${2:-}"
      [ "$#" = 2 ] || die_usage "Usage: deploys project-budget set <project> <usd a month>"
      [[ "$p" =~ ^[A-Za-z0-9._:-]+$ ]] && [ "${p:0:1}" != - ] || die_usage "Not a project name: $p"
      [[ "$usd" =~ ^[0-9]+(\.[0-9]{1,2})?$ ]] && [ "$(jq -n --argjson u "$usd" '$u > 0')" = true ] || die_usage "The line is dollars a month, more than 0 (10 or 12.50)"
      pbudget_check
      pbudget_load | jq --arg p "$p" --argjson u "$usd" '.projects[$p] = {monthlyUsd:(($u * 100 | round) / 100)}' | atomic_write "$f" || die "Could not write $f"
      echo "Project budget of $p: \$$usd a month (a warning only; deploys project-budget shows the forecast)." ;;
    off)
      p="${1:-}"; [ "$#" = 1 ] && [ -n "$p" ] || die_usage "Usage: deploys project-budget off <project>"
      pbudget_check
      [ "$(pbudget_load | jq --arg p "$p" '.projects | has($p)')" = true ] || { echo "$p had no project budget."; return 0; }
      pbudget_load | jq --arg p "$p" 'del(.projects[$p])' | atomic_write "$f" || die "Could not write $f"
      echo "Project budget of $p removed." ;;
    status) pbudget_status "$@" ;;
    --warn) pbudget_status "$sub" "$@" ;;
    *) die_usage "Usage: deploys project-budget set <project> <usd> | off <project> | [status] [--warn 80] [--json]" ;;
  esac
}
