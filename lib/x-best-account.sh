# shellcheck shell=bash
# lib/x-best-account.sh — `deploys best-account`: the Claude account with the most room in its 7-day limit, so new
# sessions start there. Read only: it reads the saved accounts and the last limit figures (claude-usage.json, from the
# limit probe); it asks nobody and switches nothing (`deploys prs claude use <name>` does that).
#
# "Most room" = the signed-in account whose week is least used (not blocked, below 99.5 %); a tie goes to the sooner
# reset. This differs from `deploys prs claude plan`, which names the account whose week resets soonest (so unused
# quota runs out last): that one keeps a quota from being wasted, this one answers "where is the most left".
# Sourced by deploys; uses cp_list_json, cp_rank (lib/claudeprofiles.sh), die_usage, json.
# x-command: best-account | the Claude account with the most free 7-day limit: start new sessions there | deploys best-account [--json]

# bestacct_pick: stdin = cp_rank list; {best, accounts:[{name, active, freePct, resetsAt, ready}]}, best null when none has room.
bestacct_pick() {
  jq -c '
    [.[] | {name, active: (.active == true), ready,
            freePct: (if .usage.week == null then null else ((1 - .usage.week) * 100 | floor | if . < 0 then 0 else . end) end),
            freeRaw: (if .usage.week == null then null else ((1 - .usage.week) * 100 | if . < 0 then 0 else . end) end),
            resetsAt: (.usage.resetsAt // null)}] as $a
    | ([$a[] | select(.ready)] | sort_by([-(.freeRaw // -1), (.resetsAt // 1e12)])) as $r
    | {best: ($r[0].name // null), accounts: ($a | sort_by([(.ready | not), -(.freePct // -1)]))}'
}

bestacct_print() {  # stdin: bestacct_pick
  LC_ALL=C jq -r '
    def when: if . == null then "reset unknown" else "resets \(strflocaltime("%a %d %b %H:%M"))" end;
    .best as $b
    | (.accounts[] | "\(if .name == $b then "best" else "    " end)  \(.name)\(if .active then " (in use)" else "" end): "
        + (if .freePct == null then "use unknown" else "\(.freePct) % free" end) + ", " + (.resetsAt | when)
        + (if .ready then "" else " - full, blocked or signed out" end)),
    (if $b == null then "No account has room right now."
     elif ([.accounts[] | select(.name == $b) | .freePct] | first) == null then "Use of \($b) is not measured yet (no limit probe so far): its room is unknown. Probe first: deploys prs claude plan --probe"
     else "Start new sessions with the account \($b) (most room left). Switch Deploy Center: deploys prs claude use \($b)" end)'
}

x_best_account_main() {
  while [ $# -gt 0 ]; do
    case "$1" in --json) json=1 ;; *) die_usage "Usage: deploys best-account [--json]" ;; esac
    shift
  done
  declare -F cp_list_json >/dev/null || die "best-account needs lib/claudeprofiles.sh"
  local p; p="$(cp_list_json | cp_rank | bestacct_pick)" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$p"; else bestacct_print <<<"$p"; fi
}
