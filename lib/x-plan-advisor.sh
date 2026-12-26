# shellcheck shell=bash
# lib/x-plan-advisor.sh — `deploys plan-advisor`: does your plan at a host still fit? The build minutes of the last
# three complete months (UTC) from the journal, against the plans you entered for that host.
#
#   deploys plan-advisor [--json]                                  per host: the plan is right, a smaller one is
#                                                                  enough, or a bigger one saves money
#   deploys plan-advisor set <host> <plan> --usd <a month> [--minutes <included>] [--over <usd per extra minute>]
#   deploys plan-advisor current <host> <plan>                     the plan you pay for now
#   deploys plan-advisor remove <host> [<plan>]
#
# Prices change and hosts differ, so none are built in: you enter them (plans.json). A plan without --minutes has no
# limit; one with --minutes and without --over stops there (it cannot carry a month above it). Only months the journal
# covers from their first day count. Only build minutes are compared, and only those Deploy Center saw: seats,
# bandwidth and builds started elsewhere are not. Reads the journal; `set`, `current` and `remove` write plans.json.
# Nothing is changed at a host. Sourced by deploys; uses journal_all_file, CONFIG_DIR, json_keep, atomic_write, die,
# die_usage, json.
# x-command: plan-advisor | does your plan at a host still fit? build minutes of 3 months against the plans you entered | deploys plan-advisor [--json] | set <host> <plan> --usd <n> [--minutes <n>] [--over <usd>] | current <host> <plan> | remove <host> [<plan>]

PLAN_ADVISOR_USAGE="Usage: deploys plan-advisor [--json] | set <host> <plan> --usd <a month> [--minutes <included>] [--over <usd per extra minute>] | current <host> <plan> | remove <host> [<plan>]"

# plan_advisor_from <now> <plans json> [<{host id: the host's name in lower case}>]: stdin is the journal (it names a
# host by its id or by its name, "Cloudflare Pages").
# {months:[..], hosts:[{host, current, months:[{month, minutes}], status, best, savesUsdPerMonth, costs:{plan: usd|null}}]}
# status: fits | smaller | bigger | too-small (the plan stops below your usage) | no-current | no-data | no-plan-fits
plan_advisor_from() {
  local names="${3:-}"; [ -n "$names" ] || names="{}"
  jq -cRs --argjson now "$1" --argjson plans "$2" --argjson names "$names" '
    def r2: (. * 100 | round) / 100;
    def pad: if . < 10 then "0\(.)" else "\(.)" end;
    # the three complete months before the current one, oldest first
    ($now | gmtime | (.[0] * 12 + .[1])) as $m
    | [range(3; 0; -1) | ($m - .) as $i | "\($i / 12 | floor)-\($i % 12 + 1 | pad)"] as $want
    | [ split("\n")[] | fromjson? | select(type == "object")
        | .at = ((.at // "") | tostring) | select(.at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")) ] as $l
    | ($l | map(.at) | min) as $first
    | [ $want[] | select($first != null and $first[0:10] <= "\(.)-01") ] as $months
    | ([ $l[] | select((.result == "live" or .result == "failed") and (.seconds | type) == "number" and .seconds > 0) ]) as $b
    | {months: $months, hosts: ($plans | to_entries | sort_by(.key) | map(
        .key as $host | (.value.current // null) as $cur | (.value.plans // {}) as $p
        | [ $months[] as $mo | {month: $mo, minutes: ([ $b[]
              | select(((.platform // "") | tostring | ascii_downcase) as $pl | ($pl == $host or $pl == $names[$host]) and .at[0:7] == $mo)
              | .seconds ] | (add // 0) / 60 | . * 10 | round / 10)} ] as $use
        # average cost a month of each plan; null when a month is above a hard limit
        | ($p | with_entries(.value as $t | .value = (
              if ($use | length) == 0 then null
              elif $t.minutes != null and $t.over == null and any($use[]; .minutes > $t.minutes) then null
              else ([ $use[] | $t.usd + (if $t.minutes == null then 0 else ([.minutes - $t.minutes, 0] | max) * ($t.over // 0) end) ]
                    | add / length | r2) end))) as $costs
        | ([ $costs | to_entries[] | select(.value != null) ] | sort_by(.value, $p[.key].usd, .key)) as $ok
        | ($ok[0] // null) as $min
        # the plan you have wins a tie
        | (if $cur != null and $min != null and $costs[$cur] == $min.value then {key: $cur, value: $min.value} else $min end) as $best
        | (if ($use | length) == 0 or all($use[]; .minutes == 0) then "no-data"
           elif $cur == null or ($p[$cur] == null) then "no-current"
           elif $best == null then "no-plan-fits"
           elif $best.key == $cur then "fits"
           elif $costs[$cur] == null then "too-small"
           elif $p[$best.key].usd < $p[$cur].usd then "smaller"
           else "bigger" end) as $status
        | {host: $host, current: $cur, months: $use, status: $status, costs: $costs,
           best: (if $status == "no-data" then null else $best.key end),
           savesUsdPerMonth: (if $status == "smaller" or $status == "bigger" then ($costs[$cur] - $best.value | r2) else null end)}
      ))}'
}

plan_advisor_print() {  # stdin: plan_advisor_from
  LC_ALL=C jq -r '
    def use: .months | map("\(.month) \(.minutes) min") | join(", ");
    def say:
      if .status == "no-data" then "no build minutes in the journal for these months: nothing to compare."
      elif .status == "no-current" then "say which plan you pay for: deploys plan-advisor current \(.host) <plan>" + (if .best then " (cheapest for this use: \(.best))" else "" end)
      elif .status == "no-plan-fits" then "none of the plans you entered carries this use."
      elif .status == "fits" then "\(.current) fits."
      elif .status == "too-small" then "\(.current) stops below your use: \(.best) carries it (about $\(.costs[.best]) a month)."
      elif .status == "smaller" then "\(.best) is enough: saves about $\(.savesUsdPerMonth) a month against \(.current)."
      else "the bigger plan \(.best) saves about $\(.savesUsdPerMonth) a month against \(.current) with its overage." end;
    if (.hosts | length) == 0 then "No plans entered. Start with: deploys plan-advisor set vercel pro --usd 20 --minutes 1000 --over 0.01 (your host'\''s real prices)."
    elif (.months | length) == 0 then "The journal does not cover a complete month of the last three yet."
    else (.hosts[] | "\(.host): \(say)", "    \(use)"),
      "",
      "Build minutes Deploy Center saw, against your prices. Seats, bandwidth and terms of use are not compared."
    end'
}

x_plan_advisor_main() {
  local f all sub="" usd="" minutes="" over="" new now j out id label names='{}'
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --usd|--minutes|--over)
        [[ "${2:-}" =~ ^(0|[1-9][0-9]{0,6})(\.[0-9]{1,6})?$ ]] || die_usage "$1 takes a number. $PLAN_ADVISOR_USAGE"
        case "$1" in --usd) usd="$2" ;; --minutes) minutes="$2" ;; *) over="$2" ;; esac
        shift ;;
      -h|--help) echo "$PLAN_ADVISOR_USAGE"; return 0 ;;
      -*) die_usage "Unknown option $1. $PLAN_ADVISOR_USAGE" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  sub="${args[0]:-list}"
  if [ "${#args[@]}" -gt 1 ]; then [[ "${args[1]}" =~ ^[a-z][a-z0-9-]{0,39}$ ]] || die_usage "A host is a provider id such as vercel or render. $PLAN_ADVISOR_USAGE"; fi
  if [ "${#args[@]}" -gt 2 ]; then [[ "${args[2]}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$ ]] || die_usage "A plan name has letters, digits, dot, dash and underscore. $PLAN_ADVISOR_USAGE"; fi
  [ "$sub" = set ] || [ -z "$usd$minutes$over" ] || die_usage "$PLAN_ADVISOR_USAGE"

  f="$CONFIG_DIR/plans.json"; json_keep "$f" 'type == "object"'
  all='{}'; [ ! -s "$f" ] || all="$(cat "$f")"
  case "$sub:${#args[@]}" in
    list:0|list:1) ;;
    set:3)
      [ -n "$usd" ] || die_usage "set needs --usd (the price a month). $PLAN_ADVISOR_USAGE"
      [ -z "$over" ] || [ -n "$minutes" ] || die_usage "--over goes with --minutes. $PLAN_ADVISOR_USAGE"
      new="$(jq --arg h "${args[1]}" --arg p "${args[2]}" --argjson u "$usd" --argjson m "${minutes:-null}" --argjson o "${over:-null}" \
        '.[$h].plans[$p] = {usd: $u, minutes: $m, over: $o}' <<<"$all")" ;;
    current:3)
      jq -e --arg h "${args[1]}" --arg p "${args[2]}" '.[$h].plans[$p] != null' <<<"$all" >/dev/null \
        || die "No plan ${args[2]} for ${args[1]} yet: deploys plan-advisor set ${args[1]} ${args[2]} --usd <a month>"
      new="$(jq --arg h "${args[1]}" --arg p "${args[2]}" '.[$h].current = $p' <<<"$all")" ;;
    remove:2)
      new="$(jq --arg h "${args[1]}" 'del(.[$h])' <<<"$all")" ;;
    remove:3)
      new="$(jq --arg h "${args[1]}" --arg p "${args[2]}" 'if .[$h] then del(.[$h].plans[$p]) | (if .[$h].current == $p then del(.[$h].current) else . end) else . end' <<<"$all")" ;;
    *) die_usage "$PLAN_ADVISOR_USAGE" ;;
  esac
  if [ "$sub" != list ]; then
    printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"
    if [ "${json:-0}" = 1 ]; then jq -c . <<<"$new"; else echo "Saved in $f."; fi
    return 0
  fi

  now="$(if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  for id in $(jq -r 'keys[]' <<<"$all"); do
    declare -F "${id//-/_}_meta" >/dev/null || continue
    label="$("${id//-/_}_meta" 2>/dev/null | jq -r '.label // ""' 2>/dev/null)" || label=""
    [ -z "$label" ] || names="$(jq -c --arg i "$id" --arg l "$label" '.[$i] = ($l | ascii_downcase)' <<<"$names")"
  done
  out="$(plan_advisor_from "$now" "$all" "$names" < "$j")" || die "Could not compare the plans (is $f as the command writes it?)."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else plan_advisor_print <<<"$out"; fi
}
