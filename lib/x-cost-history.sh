# shellcheck shell=bash
# lib/x-cost-history.sh — `deploys cost-history`: Vercel's charges per month over years, each beside the same month a year
# before, and the sum per year. The billing API does not answer for ever, so a month that is over is kept in
# cost-months.json (per team, never deleted) and not read again.
#
#   deploys cost-history [--months 24] [--json|--csv]
#
# Only Vercel has charges to read. Months are UTC. Reads only, besides its own file.
# Sourced by deploys; uses costc_month_costs (lib/x-cost-centers.sh), vercel_team, is_enabled, CONFIG_DIR, atomic_write,
# json_keep, table, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: cost-history | Vercel's charges per month over years, each beside the same month a year before, and per year | deploys cost-history [--months 24] [--json|--csv]

costhist_file() { echo "$CONFIG_DIR/cost-months.json"; }
costhist_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# costhist_months <now> <n>: the last n months that are over, newest first, one "YYYY-MM <final 0|1>" a line. Final: it ended
# three days ago or more, so Vercel's figures no longer move and it may be kept.
costhist_months() {
  jq -rn --argjson now "$1" --argjson n "$2" '($now | gmtime | .[0] * 12 + .[1]) as $m
    | def start($i): "\($i / 12 | floor)-\($i % 12 + 1 | tostring | if length < 2 then "0" + . else . end)";
    range(1; $n + 1) as $back | ($m - $back) as $i
    | "\(start($i)) \(if (start($i + 1) + "-01T00:00:00Z" | fromdateiso8601) + 2 * 86400 <= $now then 1 else 0 end)"'
}

# costhist_from <months shown, JSON newest first> : stdin is {"YYYY-MM": {total, build, currency}}; the rows with the month a
# year before and the change, and each year's sum beside the same months of the year before (null unless all are known).
costhist_from() {
  jq -c --argjson shown "$1" 'def r2: . * 100 | round / 100;
    def ago: "\((.[0:4] | tonumber) - 1)-\(.[5:7])";
    def pct($a; $b): if $b == null or $b == 0 then null else (($a - $b) * 1000 / $b | round) / 10 end;
    . as $h
    | [ $shown[] | select($h[.] != null) | . as $m | $h[$m] as $c | $h[$m | ago] as $o
        | (if $o != null and $o.currency == $c.currency then $o.total else null end) as $before
        | {month: $m, total: ($c.total | r2), build: ($c.build | r2), currency: $c.currency,
           yearBefore: (if $before == null then null else ($before | r2) end), changePercent: pct($c.total; $before)} ] as $rows
    | {months: $rows,
       missing: [ $shown[] | select($h[.] == null) ],
       years: [ $rows | group_by([.month[0:4], .currency])[] | (map(.total) | add) as $sum
         | (if all(.[]; .yearBefore != null) then map(.yearBefore) | add else null end) as $before
         | {year: .[0].month[0:4], currency: .[0].currency, months: length, total: ($sum | r2),
            sameMonthsBefore: (if $before == null then null else ($before | r2) end), changePercent: pct($sum; $before)} ] | reverse}'
}

costhist_print() {
  jq -r 'def change: if . == null then "-" elif . > 0 then "+\(.) %" else "\(.) %" end;
    (["MONTH", "TOTAL", "BUILDS", "YEAR BEFORE", "CHANGE"] | @tsv),
    (.months[] | [.month, "\(.total) \(.currency)", .build, (.yearBefore // "-"), (.changePercent | change)] | @tsv)' <<<"$1" | table
  jq -r 'def change: if . > 0 then "+\(.) %" else "\(.) %" end;
    "", (.years[] | "\(.year): \(.total) \(.currency) in \(.months) month\(if .months == 1 then "" else "s" end)"
      + (if .sameMonthsBefore == null then "" else ", the same months a year before \(.sameMonthsBefore)" + (if .changePercent == null then "" else " (\(.changePercent | change))" end) end)),
    (if (.missing | length) > 0 then "Not read, and in no sum: \(.missing | reverse | join(", "))" else empty end)' <<<"$1"
}

x_cost_history_main() {
  local n=24 csv=0 usage="Usage: deploys cost-history [--months 24] [--json|--csv]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --months) [[ "${2:-}" =~ ^([1-9]|[1-5][0-9]|60)$ ]] || die_usage "--months takes 1 to 60"; n="$2"; shift ;;
      --csv) csv=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  is_enabled vercel || die "cost-history reads Vercel's charges, and Vercel is off here (deploys providers enable vercel)."
  local f team hist month final c one stop=0 shown="" kept res
  f="$(costhist_file)"
  json_keep "$f"   # damaged: the months in it cannot be read again from Vercel, so it is not written over
  team="$(vercel_team)"; team="${team:-personal}"
  hist="$( { [ ! -s "$f" ] || cat "$f"; } | jq -sc --arg t "$team" '(.[0].teams[$t] // {})')" || die "$f could not be read."
  kept="$hist"
  while read -r month final; do
    shown="$shown $month"
    jq -e --arg m "$month" 'has($m)' <<<"$hist" >/dev/null && continue
    [ "$stop" = 0 ] || continue
    # The first month that cannot be read ends the reading: older ones would fail the same way, day by day.
    if ! c="$(costc_month_costs "$month")" || [ -z "$c" ]; then stop=1; continue; fi
    one="$(jq -c '{total: (([.projects[] | select(.name != "?") | .total] | add // 0) + (.unassigned // 0)),
      build: ([.projects[].build] | add // 0), currency: (.currency // "USD")}' <<<"$c")" || { stop=1; continue; }
    # Nothing charged can also mean that Vercel no longer has the month: it is not shown as 0 and not kept.
    jq -e '.total > 0' <<<"$one" >/dev/null || continue
    hist="$(jq -c --arg m "$month" --argjson o "$one" '.[$m] = $o' <<<"$hist")"
    [ "$final" != 1 ] || kept="$(jq -c --arg m "$month" --argjson o "$one" '.[$m] = $o' <<<"$kept")"
  done < <(costhist_months "$(costhist_now)" "$n")
  { [ ! -s "$f" ] || cat "$f"; } | jq -s --arg t "$team" --argjson k "$kept" '(.[0] // {}) | if $k == {} then . else .teams[$t] = $k end' \
    | ( umask 077; atomic_write "$f" ) || echo "Could not keep the months in $f." >&2
  res="$(jq -cn --arg s "$shown" '$s | split(" ") | map(select(. != ""))')"
  res="$(costhist_from "$res" <<<"$hist")" || die "The charges could not be summed."
  jq -e '.months | length > 0' <<<"$res" >/dev/null || die "No month with charges could be read (deploys costs shows why a day fails)."
  if [ "${json:-0}" = 1 ]; then echo "$res"
  elif [ "$csv" = 1 ]; then
    jq -r '"month,total,build,currency,year_before,change_percent", (.months[] | [.month, .total, .build, .currency, .yearBefore, .changePercent] | map(. // "" | tostring) | join(","))' <<<"$res"
  else costhist_print "$res"; fi
}
