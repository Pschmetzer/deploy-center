# shellcheck shell=bash
# lib/x-subs.sh — `deploys subs`: the services you pay for, what they cost and when they renew.
#
#   deploys subs [add <name> <amount> month|year [--renews YYYY-MM-DD] | remove <name>] [--json]
#
# Typed by hand and kept in $CONFIG_DIR/subscriptions.json on this Mac; nothing is read from any account. Amounts are
# in your own currency. Exit 0. Sourced by deploys; uses json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: subs | the services you pay for, per month and by renewal date (typed by hand) | deploys subs [add <name> <amount> month|year [--renews YYYY-MM-DD]|remove <name>] [--json]

x_subs_main() {
  local usage="Usage: deploys subs [add <name> <amount> month|year [--renews YYYY-MM-DD] | remove <name>] [--json]" renews="" f all new="" out
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --renews) [[ "${2:-}" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die_usage "$usage"; renews="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/subscriptions.json"; json_keep "$f"
  all="{}"; [ ! -s "$f" ] || all="$(cat "$f")"
  case "${args[0]:-list}:${#args[@]}" in
    list:0) ;;
    add:4)
      [[ "${args[2]}" =~ ^[0-9]+(\.[0-9]{1,2})?$ ]] && [[ "${args[3]}" =~ ^(month|year)$ ]] || die_usage "$usage"
      new="$(jq --arg n "${args[1]}" --argjson a "${args[2]}" --arg p "${args[3]}" --arg r "$renews" '.[$n] = {amount: $a, per: $p, renews: $r}' <<<"$all")" ;;
    remove:2)
      jq -e --arg n "${args[1]}" 'has($n)' <<<"$all" >/dev/null || die "No subscription called ${args[1]}"
      new="$(jq --arg n "${args[1]}" 'del(.[$n])' <<<"$all")" ;;
    *) die_usage "$usage" ;;
  esac
  if [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  out="$(jq -c --arg today "$(date +%Y-%m-%d)" '
    def day: . + "T00:00:00Z" | fromdateiso8601;
    # A date gone by rolls forward whole periods, always counted from the date typed in, so that the 31st stays the
    # 31st; a month that does not have the day gets its last one (31 January: 28 February, then 31 March).
    def next($per): (split("-") | map(tonumber)) as [$y,$m,$d] | (if $per == "year" then 12 else 1 end) as $step
      | def at($k): ($y * 12 + $m - 1 + $k * $step) as $t | (($t / 12) | floor) as $ny | ($t - $ny * 12 + 1) as $nm
          | (if $nm == 2 then (if $ny % 4 == 0 and ($ny % 100 != 0 or $ny % 400 == 0) then 29 else 28 end)
             elif $nm == 4 or $nm == 6 or $nm == 9 or $nm == 11 then 30 else 31 end) as $last
          | [$ny, $nm - 1, ([$d, $last] | min), 0, 0, 0, 0, 0] | mktime | strftime("%Y-%m-%d");
        ($today | split("-") | map(tonumber)) as [$ty,$tm,$td]
      | [((($ty * 12 + $tm - $y * 12 - $m) / $step) | floor), 0] | max
      | until(at(.) >= $today; . + 1) | at(.);
    [to_entries[] | {name: .key} + .value
      | if (.renews // "") != "" then .per as $p | .renews |= next($p) | .inDays = (((.renews | day) - ($today | day)) / 86400) else .inDays = null end]
    | {subscriptions: sort_by(.inDays // 1e9, .name),
       perMonth: (([.[] | if .per == "year" then .amount / 12 else .amount end] | add // 0) * 100 | round / 100)}' <<<"$all")" \
    || die "$f could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .subscriptions == [] then "No subscriptions yet: deploys subs add <name> <amount> month|year"
      else (.subscriptions[] | "\(.name | gsub("[\\x00-\\x1f\\x7f]"; " "))  \(.amount)/\(.per)" + (if .inDays != null then "  renews \(.renews) (in \(.inDays) \(if .inDays == 1 then "day" else "days" end))" else "" end)),
        "Per month: \(.perMonth)" end' <<<"$out"
  fi
}
