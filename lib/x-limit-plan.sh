# shellcheck shell=bash
# lib/x-limit-plan.sh — `deploys limit-plan`: where the 7-day limit of each saved Claude account is heading, and which
# model to use on it.
#
#   deploys limit-plan [--json]
#
# From the last limit figures (claude-usage.json, from the limit probe) of each account: the share used, the share of the
# week gone, the use at the reset when it goes on like this, and when it would be full. The suggestion per account, by the
# thresholds of `deploys opus-saver` (more than 10 points ahead of the week, or over 70 %):
#   full     no room until the reset (or the block ends): use another account
#   sonnet   ahead of the week, or full before the reset at this pace: use Sonnet instead of Opus
#   spend    under half used with less than a day to the reset: the rest expires, Opus is fine
#   ok       on schedule: stay with what you use
#   unknown  not measured yet (deploys prs claude plan --probe)
# Read only: it asks nobody and switches neither account nor model. Sourced by deploys; uses cp_list_json
# (lib/claudeprofiles.sh), die, die_usage, json.
# x-command: limit-plan | where each Claude account's 7-day limit is heading (use at the reset, full when) and which model to use | deploys limit-plan [--json]

# limitplan_from <now> <accounts: cp_list_json>: {accounts, next, freePct}. Pure.
limitplan_from() {
  jq -c --argjson now "$1" '
    [.[] | . as $a | (.usage.week) as $w | (.usage.resetsAt) as $r | (.usage.blockedUntil // 0) as $b
      # the share of the week gone; a reset further than a week away says nothing about it
      | (if ($r | type) == "number" and $r > $now and $r - $now <= 604800 then 1 - ($r - $now) / 604800 else null end) as $el
      # a projection from the first hours of a week would swing widely: after 5 % of it
      | (if $w != null and $el != null and $el >= 0.05 then $w / $el else null end) as $proj
      | (if $proj != null and $proj > 1 and $w < 1 then ($now + (1 - $w) * ($el * 604800) / $w | floor) else null end) as $full
      | {name, email: (.email // ""), active: (.active == true), loggedIn: (.loggedIn == true),
         usedPct: (if $w == null then null else ($w * 100 | floor) end), elapsedPct: (if $el == null then null else ($el * 100 | floor) end),
         projectedPct: (if $proj == null then null else ($proj * 100 | round) end), fullAt: $full, resetsAt: ($r // null),
         measuredAt: (.usage.at // null),
         suggest: (if .loggedIn != true then "signed-out"
                   elif $b > $now or ($w != null and $w >= 0.995) then "full"
                   elif $w == null then "unknown"
                   elif $w > 0.7 and ($el == null or $w > $el) or ($el != null and $w > $el + 0.1) or $full != null then "sonnet"
                   elif $el != null and $el > 6/7 and $w < 0.5 then "spend"
                   else "ok" end)}]
    # one account saved twice (the same address) counts once, the one in use first
    | group_by(if .email == "" then .name else .email end) | map(sort_by(.active | not)[0])
    | sort_by([(.active | not), .name])
    | . as $all
    # where to go: room to expire first, then the most room left
    | (([$all[] | select(.suggest == "spend")] | sort_by(.resetsAt // 1e12) | .[0])
      // ([$all[] | select(.suggest == "ok")] | sort_by(.usedPct) | .[0])
      // ([$all[] | select(.suggest == "sonnet")] | sort_by(.usedPct) | .[0])) as $next
    | {accounts: $all, next: ($next.name // null),
       freePct: ([$all[] | select(.usedPct != null and .loggedIn) | 100 - ([.usedPct, 100] | min)] | if length == 0 then null else add end)}' <<<"$2"
}

limitplan_print() {  # stdin: limitplan_from
  LC_ALL=C jq -r --argjson now "$1" '
    def day: strflocaltime("%a %d %b %H:%M");
    def say: {full: "full: use another account until the reset", sonnet: "use Sonnet instead of Opus",
      spend: "the rest expires soon: Opus is fine", ok: "on schedule", unknown: "not measured yet: deploys prs claude plan --probe",
      "signed-out": "signed out"}[.];
    (.accounts[] | "\(.name)\(if .active then " (in use)" else "" end): \(.suggest | say)",
      (if .usedPct == null then empty else "    \(.usedPct) % used"
         + (if .elapsedPct == null then "" else ", \(.elapsedPct) % of the week gone" end)
         + (if .projectedPct == null then "" else ", about \(.projectedPct) % at the reset" end)
         + (if .fullAt == null then "" else ", full \(.fullAt | day)" end)
         + (if .resetsAt == null then "" else ", resets \(.resetsAt | day)" end)
         + (if .measuredAt != null and .measuredAt < $now - 86400 then " (measured \(($now - .measuredAt) / 86400 | floor) d ago)" else "" end) end)),
    "",
    (if .next == null then "No account has room right now." else "Start new sessions with: \(.next) (switch Deploy Center: deploys prs claude use \(.next))" end),
    (if .freePct == null then empty else "Left this week over all accounts: \(.freePct) points of \(([.accounts[] | select(.usedPct != null and .loggedIn)] | length) * 100)." end),
    "Only a display: no account and no model is switched."'
}

x_limit_plan_main() {
  local now list out
  while [ "$#" -gt 0 ]; do
    case "$1" in --json) json=1 ;; -h|--help) echo "Usage: deploys limit-plan [--json]"; return 0 ;; *) die_usage "Usage: deploys limit-plan [--json]" ;; esac
    shift
  done
  declare -F cp_list_json >/dev/null || die "limit-plan needs lib/claudeprofiles.sh"
  now="$(if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${CP_NOW:-}" ]; then echo "$CP_NOW"; else date +%s; fi)"
  list="$(cp_list_json)" || die "Could not read the Claude accounts."
  out="$(limitplan_from "$now" "$list")" || die "Could not work out the limits."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else limitplan_print "$now" <<<"$out"; fi
}
