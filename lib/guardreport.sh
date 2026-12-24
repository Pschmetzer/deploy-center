# shellcheck shell=bash
# lib/guardreport.sh — the guard's history and `deploys guard report`. Sourced by deploys; uses GUARD_HISTORY, GUARD_ACTIONS, GUARD_NOW, enabled_providers, meta_flag, meta_str, provider_on, ad_list_any, CONFIG_DIR, atomic_write.

# guard_history_add: the "off" actions of this run (GUARD_ACTIONS) into the history, which keeps 90 days. Never stops the guard.
guard_history_add() {
  local cur='[]' new
  [ ! -s "$GUARD_HISTORY" ] || cur="$(jq -c 'if type == "array" then . else error("not an array") end' "$GUARD_HISTORY" 2>/dev/null)" \
    || { echo "guard: $GUARD_HISTORY cannot be read; the history was not extended." >&2; return 0; }
  new="$(jq -nc --argjson c "$cur" --argjson a "$GUARD_ACTIONS" --argjson t "$(date +%s)" \
    '($c + [$a[] | select(.action == "off") | {at, platform, project, reason}]) | map(select(.at > ($t - 7776000)))')" || return 0
  mkdir -p "$CONFIG_DIR"; echo "$new" | atomic_write "$GUARD_HISTORY" || echo "guard: could not write $GUARD_HISTORY" >&2
  return 0
}

# guard_report_json <days> [now]: what the guard did in the last <days> days, from its history.
# Counts only (the history knows when auto-deploy was found on, not how many builds it started before): no cost is said.
guard_report_json() {
  local days="$1" now="${2:-$(date +%s)}" h='[]'
  [ ! -s "$GUARD_HISTORY" ] || h="$(jq -c 'if type == "array" then . else [] end' "$GUARD_HISTORY" 2>/dev/null)" || h='[]'
  jq -nc --argjson h "$h" --argjson d "$days" --argjson t "$now" '
    ($h | map(select(.at > ($t - $d * 86400)))) as $w
    | {days:$d, since:($t - $d * 86400), interventions:($w | length),
       projects:($w | group_by(.platform + "/" + (.project // "")) | map({platform:.[0].platform, project:.[0].project, count:length, last:(map(.at) | max),
                  reasons:(group_by(.reason // "") | map({reason:(.[0].reason // null), count:length}))}) | sort_by(-.count, .platform, .project)),
       byReason:($w | group_by(.reason // "") | map({reason:(.[0].reason // null), count:length}) | sort_by(-.count))}'
}

guard_report_print() {  # stdin: guard_report_json
  jq -r 'if .interventions == 0 then "The guard did not have to step in during the last \(.days) days."
    else ("The guard stepped in \(.interventions) time\(if .interventions == 1 then "" else "s" end) in the last \(.days) days: auto-deploy was on again without an allowance.",
      (.projects[] | "  \(.platform)  \(.project // "-")  \(.count)x  (\(.reasons | map("\(.reason // "no reason recorded")\(if .count > 1 then " x\(.count)" else "" end)") | join("; ")))"),
      "Each of those can have started builds (and cost) before the guard looked; that cost is not counted here: deploys ledger and deploys costs.") end'
}

guard_report_main() {  # guard_report_main [--days N] [--json]
  local gdays=7
  case "${1:-}" in "") ;; --days) gdays="${2:-}" ;; --json) ;; *) die_usage "Usage: deploys guard report [--days N] [--json]" ;; esac
  case "$gdays" in ''|*[!0-9]*) die_usage "deploys guard report --days takes a number from 1 to 90" ;; esac
  { [ "$gdays" -ge 1 ] && [ "$gdays" -le 90 ]; } || die_usage "deploys guard report --days takes a number from 1 to 90"
  if [ "${json:-0}" = 1 ]; then guard_report_json "$gdays"; else guard_report_json "$gdays" | guard_report_print; fi
}

# revoke_main <vercel|render|all> <project>|--all: the allowance goes, and what it alone kept on goes off.
revoke_main() {
  local scope key plat name rc=0
  scope="$(ad_scope "$1" "${2:-}")" || exit 1
  IFS=$'\t' read -r key plat name <<< "$scope"
  ad_lock || die "Could not take the auto-deploy lock; nothing changed"
  # "disallow all" starts the file anew, a damaged one too.
  if [ "$key" = "*" ]; then echo '{}' | atomic_write "$ALLOW_FILE"
  elif [ "$name" = "*" ]; then allow_read | jq --arg p "$plat:" 'with_entries(select(.key | startswith($p) | not))' | allow_write || { ad_unlock; exit 1; }
  else allow_read | jq --arg k "$key" 'del(.[$k])' | allow_write || { ad_unlock; exit 1; }; fi
  if [ "$key" = "*" ] && [ "$plat" = all ]; then echo '{}' | atomic_write "$ONCE_FILE"
  else once_read | jq --arg k "$key" --arg p "$plat:" 'with_entries(select((.key == $k or (($k | endswith(":*")) and (.key | startswith($p)))) | not))' | atomic_write "$ONCE_FILE" || true; fi
  ad_unlock
  echo "Allowance withdrawn: $( [ "$key" = "*" ] && echo everything || echo "$key")."
  # Only what nothing else allows any more (guard_run checks every allowance).
  guard_run "" "$plat" "$name" || rc=1
  return "$rc"
}

# Switched-on hosts without caps.off (Railway, Heroku ...): the guard cannot turn them off, so it says how many projects still build on push.
GUARD_NOT_OFFABLE='[]'
guard_not_offable() {
  local p n label out='[]'
  for p in $(enabled_providers); do
    meta_flag "$p" off && continue
    provider_on "$p" || continue
    n="$(ad_list_any "$p" 2>/dev/null | jq -r '[.[] | select(.auto)] | length' 2>/dev/null)" || n=""
    case "$n" in ''|*[!0-9]*) n=null ;; esac
    label="$(meta_str "$p" label 2>/dev/null)"; [ -n "$label" ] || label="$p"
    out="$(jq -c --arg p "$p" --arg l "$label" --argjson n "$n" '. + [{platform:$p, label:$l, building:$n}]' <<<"$out")"
  done
  GUARD_NOT_OFFABLE="$out"; : "$GUARD_NOT_OFFABLE"   # read by deploys
}

# One line of GUARD_ACTIONS, at the time guard_run started (GUARD_NOW).
guard_act() {  # guard_act <platform> <project> <action> [<error>] [<reason>]
  GUARD_ACTIONS="$(echo "$GUARD_ACTIONS" | jq -c --argjson t "${GUARD_NOW:-0}" --arg pl "$1" --arg p "$2" --arg a "$3" --arg e "${4:-}" --arg r "${5:-}" \
    '. + [{at:$t, platform:$pl, project:(if $p == "" then null else $p end), action:$a, error:(if $e == "" then null else $e end), reason:(if $r == "" then null else $r end)}]')"
}
