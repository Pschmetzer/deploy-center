# shellcheck shell=bash
# lib/x-team-budget.sh — `deploys team-budget`: a monthly limit per Vercel team next to the one budget of `deploys budget`,
# for whoever builds for several teams (an agency, a side project): each team's spend is read on its own, projected to the
# end of the month like `deploys forecast`, and warned about near and over its limit.
#
#   deploys team-budget set <team id> <usd a month> [--name "Shop team"]
#   deploys team-budget off <team id>
#   deploys team-budget [status] [--warn 80] [--json]     exit 1 when a team's forecast is over its limit (for cron and CI)
#
# The limits live in team-budgets.json ({"teams": {"<team id>": {"monthlyUsd": 20, "name": "..."}}}). The spend comes from
# `deploys costs` with DEPLOYS_VERCEL_TEAM set to each team in turn. A warning only: nothing is stopped or started here
# (the brake of deploy-changed --yes stays the shared budget). Sourced by deploys; uses CONFIG_DIR, budget_vercel_spent,
# atomic_write, die, die_usage, json.
# x-command: team-budget | a monthly limit per Vercel team next to the shared budget, with a forecast and a warning | deploys team-budget set <team id> <usd> [--name <n>] | off <team id> | [status] [--warn 80] [--json]

tbudget_file() { echo "$CONFIG_DIR/team-budgets.json"; }
tbudget_load() { jq -c 'if (.teams | type) == "object" then . else {teams:{}} end' "$(tbudget_file)" 2>/dev/null || echo '{"teams":{}}'; }

# tbudget_spent <team id>: this month's Vercel build spend of that team, as budget_spent says it ({spentUsd, why}).
tbudget_spent() { DEPLOYS_VERCEL_TEAM="$1" budget_vercel_spent; }

# tbudget_rows <now epoch> <warn percent>: stdin is [{team, name, monthlyUsd, spentUsd, why}]; out the same with
# projectedUsd, percent and warning (near, over or null), the way forecast_from projects.
tbudget_rows() {
  jq -c --argjson now "$1" --argjson warn "$2" '
    ($now | strftime("%d") | tonumber) as $day
    | ($now | gmtime) as $g
    | (([$g[0], $g[1], 1, 0, 0, 0, 0, 0] | mktime) as $first
       | ((if $g[1] == 11 then [$g[0] + 1, 0, 1, 0, 0, 0, 0, 0] else [$g[0], $g[1] + 1, 1, 0, 0, 0, 0, 0] end) | mktime) as $next
       | (($next - $first) / 86400 | round)) as $dim
    | map(. + (if .spentUsd == null or $day == 1 then {projectedUsd:null, percent:null, warning:null}
               else ((((.spentUsd / ($day - 1) * $dim) * 100) | round) / 100) as $p
                 | {projectedUsd:$p, percent:(($p / .monthlyUsd * 100) | round),
                    warning:(if $p > .monthlyUsd then "over" elif $p >= .monthlyUsd * $warn / 100 then "near" else null end)} end))'
}

# A damaged team-budgets.json reads as empty: writing over it would drop every other team.
tbudget_check() {
  [ ! -s "$(tbudget_file)" ] || jq -e 'type == "object" and ((.teams // {}) | type) == "object"' "$(tbudget_file)" >/dev/null 2>&1 ||
    die "$(tbudget_file) is damaged: nothing was changed. Fix it first (deploys lint)."
}

tbudget_status() {
  local warn=80 conf rows t n l s
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--warn takes a percent of the limit, 1 to 100" ;; esac; warn="$2"; shift ;;
      *) die_usage "Usage: deploys team-budget [status] [--warn 80] [--json]" ;;
    esac
    shift
  done
  conf="$(tbudget_load)"
  rows="$(jq -r '.teams | to_entries[] | select((.value.monthlyUsd | type) == "number" and (.key | test("^[A-Za-z0-9_-]+$"))) | [.key, (.value.monthlyUsd | tostring), (.value.name // "")] | @tsv' <<<"$conf" |
    while IFS=$'\t' read -r t l n; do  # the name last: an empty field between two tabs would collapse
      s="$(tbudget_spent "$t" 2>/dev/null)" || s=""
      [ -n "$s" ] || s='{"spentUsd":null,"why":"Vercel billing could not be read"}'
      jq -nc --arg t "$t" --arg n "$n" --argjson l "$l" --argjson s "$s" '{team:$t, name:(if $n == "" then null else $n end), monthlyUsd:$l} + $s'
    done | jq -sc '.' | tbudget_rows "$(date +%s)" "$warn")" || die "Could not read the team budgets"
  if [ "${json:-0}" = 1 ]; then jq -c '{month:(now | strftime("%Y-%m")), teams:.}' <<<"$rows"
  elif [ "$(jq length <<<"$rows")" = 0 ]; then echo "No team budget (deploys team-budget set <team id> 20). The shared budget: deploys budget"
  else
    echo "Vercel build spend per team this month (forecast to the end of the month, an estimate):"
    jq -r '.[] | "  \(.name // .team)\(if .name then " (\(.team))" else "" end): " +
      (if .spentUsd == null then "spend unknown (\(.why // "no answer")), limit $\(.monthlyUsd)"
       else "$\(.spentUsd) so far, about $\(.projectedUsd) by the end of the month, \(.percent) % of $\(.monthlyUsd)" end) +
      (if .warning == "over" then "  OVER" elif .warning == "near" then "  near the limit" else "" end)' <<<"$rows"
  fi
  [ "$(jq '[.[] | select(.warning == "over")] | length' <<<"$rows")" = 0 ]
}

x_team_budget_main() {
  local sub="${1:-status}" t="" usd="" name="" f
  [ "$#" -eq 0 ] || shift
  f="$(tbudget_file)"
  case "$sub" in
    set)
      t="${1:-}"; usd="${2:-}"; [ "$#" -lt 2 ] || shift 2
      while [ "$#" -gt 0 ]; do
        case "$1" in --name) [ -n "${2:-}" ] || die_usage "--name takes a text"; name="$2"; shift ;; *) die_usage "Usage: deploys team-budget set <team id> <usd a month> [--name <n>]" ;; esac
        shift
      done
      [[ "$t" =~ ^[A-Za-z0-9_-]+$ ]] || die_usage "Usage: deploys team-budget set <team id> <usd a month> [--name <n>] (the team id: letters, digits, _ and -; deploys vercel team shows it)"
      [[ "$usd" =~ ^[0-9]+(\.[0-9]+)?$ ]] && [[ "$usd" =~ [1-9] ]] || die_usage "The limit is dollars a month, more than 0 (to remove it: deploys team-budget off $t)"
      [ "${#name}" -le 60 ] || die_usage "--name: 60 characters at most"
      tbudget_check
      tbudget_load | jq --arg t "$t" --argjson v "$usd" --arg n "$name" '.teams[$t] = ({monthlyUsd:$v} + (if $n == "" then {} else {name:$n} end))' | atomic_write "$f" || die "Could not write $f"
      echo "Team budget: \$$usd a month for ${name:-$t}. See it: deploys team-budget" ;;
    off)
      t="${1:-}"; [ -n "$t" ] || die_usage "Usage: deploys team-budget off <team id>"
      tbudget_check
      tbudget_load | jq -e --arg t "$t" '.teams | has($t)' >/dev/null || die "No team budget for \"$t\" (deploys team-budget)"
      tbudget_load | jq --arg t "$t" 'del(.teams[$t])' | atomic_write "$f" || die "Could not write $f"
      echo "No team budget for $t any more." ;;
    status|--warn) [ "$sub" = status ] || set -- --warn "$@"; tbudget_status "$@" ;;
    *) die_usage "Usage: deploys team-budget set <team id> <usd> [--name <n>] | off <team id> | [status] [--warn 80] [--json]" ;;
  esac
}
