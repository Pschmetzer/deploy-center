# shellcheck shell=bash
# Vercel's charges per day, behind `costs`, plan, budget and the cost centers. Sourced by deploys; uses par_fn,
# xargs_par, days_ago, utc_today, cache_name, cost_day_kept, cost_day_keep and vercel_cli / vercel_rest.

# cost_sum <day> <outfile>: that day's charges (FOCUS JSONL on stdin), summed: total, builds, and builds per project.
cost_sum() {
  jq -sc --arg d "$1" '{day:$d, currency:([.[].BillingCurrency | strings] | unique | if length == 1 then .[0] else "USD" end),
        total:(map(.BilledCost) | add // 0),
        services:(group_by(.ServiceName // .ChargeDescription // "?")
          | map({name:(.[0].ServiceName // .[0].ChargeDescription // "?"), cost:(map(.BilledCost) | add // 0)})),
        build:(map(select(.ServiceCategory=="Build & Deploy" or ((.ServiceName // "")|test("Build")))) | map(.BilledCost) | add // 0),
        projects:(map(select((.ServiceName // "")|test("Build"))) | group_by(.Tags.ProjectName // "?")
          | map({name:(.[0].Tags.ProjectName // "?"), build:(map(.BilledCost)|add)})),
        items:(group_by([.ServiceName // .ChargeDescription // "?", .Tags.ProjectName])
          | map({service:(.[0].ServiceName // .[0].ChargeDescription // "?"), project:.[0].Tags.ProjectName, cost:(map(.BilledCost) | add // 0)})
          | map(select(.cost > 0)))}' > "$2" 2>/dev/null || rm -f "$2"
}
# cost_charges <from> <to, exclusive> <team>: the charges of those UTC dates, as Vercel answers them.
cost_charges() {
  local p="/v1/billing/charges?from=${1}T00:00:00.000Z&to=${2}T00:00:00.000Z${3:+&teamId=$3}"
  if declare -F vercel_use_rest >/dev/null && vercel_use_rest; then vercel_rest "$p" 2>/dev/null; else vercel_cli api "$p" 2>/dev/null; fi
}
# cost_keep_file <from> <to> <team>: a day of a team that ended three days ago or more is kept for a day (plan,
# budget and costs read the same days). Prints its cache file, or nothing when the day is not kept.
cost_keep_file() {
  local cd="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"
  [ -n "$3" ] && [ -d "$cd" ] && ! [[ "$2" > "$(days_ago 2)" ]] || return 0
  printf '%s' "$cd/cost-days/$(cache_name "$3")-$1.json"
}

# One day, one request. A day that could not be read writes no file: it is missing (costs: missingDays), not $0.
cost_day() {
  local from="$1" to="$2" team="$3" out="$4" raw keep
  keep="$(cost_keep_file "$from" "$to" "$team")"
  [ -z "$keep" ] || ! cost_day_kept "$keep" || { cp "$keep" "$out/$from.json" && return 0; }
  raw="$(cost_charges "$from" "$to" "$team")" || return 0
  printf '%s' "$raw" | cost_sum "$from" "$out/$from.json"
  [ -z "$keep" ] || [ -z "$raw" ] || cost_day_keep "$out/$from.json" "$keep"
}
par_fn cost_day cost_sum cost_charges cost_keep_file days_ago test_today cost_day_kept cost_day_keep

# cost_days <team> <outdir>: stdin holds "<day> <next day>" lines without a gap, oldest first; each day gets
# <outdir>/<day>.json. Kept days are taken as they are. One request for the range of the others (the billing API takes
# up to a year); day by day, four at a time, only when that fails or a row does not say its day (ChargePeriodStart).
cost_days() {
  local team="$1" out="$2" pairs="" from to raw d n keep
  while read -r d n; do
    [ -n "$d" ] || continue
    keep="$(cost_keep_file "$d" "$n" "$team")"
    if [ -n "$keep" ] && cost_day_kept "$keep" && cp "$keep" "$out/$d.json"; then continue; fi
    pairs="$pairs${pairs:+
}$d $n"
  done
  [ -n "$pairs" ] || return 0
  from="${pairs%% *}"; to="${pairs##* }"
  if raw="$(cost_charges "$from" "$to" "$team")" \
    && printf '%s' "$raw" | jq -es 'all(.[]; (.ChargePeriodStart | type) == "string")' >/dev/null 2>&1; then
    while read -r d n; do
      printf '%s' "$raw" | jq -c --arg d "$d" 'select(.ChargePeriodStart[0:10] == $d)' | cost_sum "$d" "$out/$d.json"
      keep="$(cost_keep_file "$d" "$n" "$team")"
      [ -z "$keep" ] || [ -z "$raw" ] || cost_day_keep "$out/$d.json" "$keep"
    done <<<"$pairs"
    return 0
  fi
  xargs_par -r -P 4 -n 2 bash -c 'cost_day "$2" "$3" "$0" "$1"' "$team" "$out" <<<"$pairs"
}
# cost_day_pairs <days>: the last <days> complete days as cost_days reads them (one jq, no date fork per day).
cost_day_pairs() {
  jq -rn --arg t "$(utc_today)" --argjson n "$1" '($t + "T00:00:00Z" | fromdateiso8601) as $t
    | range($n; 0; -1) | "\($t - . * 86400 | strftime("%Y-%m-%d")) \($t - (. - 1) * 86400 | strftime("%Y-%m-%d"))"'
}
