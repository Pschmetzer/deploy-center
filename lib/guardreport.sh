# shellcheck shell=bash
# lib/guardreport.sh — the guard's history and `deploys guard report`. Sourced by deploys; uses GUARD_HISTORY, GUARD_ACTIONS, GUARD_NOW, enabled_providers, meta_flag, meta_str, provider_on, ad_list_any, CONFIG_DIR, atomic_write.

# guard_every: the minutes between two runs of the installed job; 30 when there is none or its file says something else.
guard_every() {
  local s
  s="$(sed -n 's|.*<key>StartInterval</key><integer>\([0-9]*\)</integer>.*|\1|p' "$(job_plist "$GUARD_LABEL")" 2>/dev/null | head -n 1)"
  case "$s" in 600|900|3600) echo $(( s / 60 )) ;; *) echo 30 ;; esac
}

# guard_every_arg [--every <minutes>]: into GUARD_EVERY (without the option: what the job has now). Longer than an hour is
# not offered: auto-deploy could then build for hours before the guard looks.
guard_every_arg() {
  local use="Usage: deploys guard schedule on [--every 10|15|30|60]"
  case "$#:${1:-}" in
    0:) GUARD_EVERY="$(guard_every)" ;;
    1:--every=*) GUARD_EVERY="${1#*=}" ;;
    2:--every) GUARD_EVERY="$2" ;;
    *) die_usage "$use" ;;
  esac
  case "$GUARD_EVERY" in 10|15|30|60) ;; *) die_usage "$use" ;; esac
}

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

# guard_events: what this run switched off, one timeline entry each.
guard_events() {
  local pl p why
  declare -F event_add >/dev/null || return 0
  while IFS=$'\t' read -r pl p why; do
    [ -z "$pl" ] || event_add "$pl" "$p" guard "Auto-deploy switched off: $why"
  done < <(jq -r '.[] | select(.action == "off") | [.platform, (.project // ""), (.reason // "no reason recorded")] | @tsv' <<<"$GUARD_ACTIONS" 2>/dev/null)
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
  ! declare -F event_add >/dev/null || event_add "$plat" "$name" revoke "Allowance withdrawn"
  # Only what nothing else allows any more (guard_run checks every allowance).
  guard_run "" "$plat" "$name" || rc=1
  return "$rc"
}
# The guard command: one run, its result kept for `guard status`, a notification when it acted.
guard_main() {
  local dry="$1" first=false rc=0 names
  log_rotate DeployCenter-guard
  if [ -z "$dry" ] && [ "$(guard_state | jq '.firstRunPending == true')" = true ]; then dry=1; first=true; fi
  guard_run "$dry" || rc=1
  # What failed last time: the same failures again (Netlify waiting for its netlify.toml line)
  # are not notified every 30 minutes, only a change is.
  local before; before="$(guard_state | jq -r '[(.lastActions // [])[] | select(.action == "failed" or .action == "error") | "\(.platform)\(if .project then " " + .project else "" end)"] | sort | join(", ")')"
  guard_state | jq --argjson t "$(date +%s)" --argjson a "$GUARD_ACTIONS" --argjson d "$([ -n "$dry" ] && echo true || echo false)" \
    --argjson no "$GUARD_NOT_OFFABLE" '. + {lastRun:$t, lastDry:$d, lastActions:$a, notOffable:$no} | del(.firstRunPending)' | guard_save
  [ -n "$dry" ] || guard_history_add
  [ -n "$dry" ] || guard_events
  names="$(echo "$GUARD_ACTIONS" | jq -r '[.[] | select(.action == "off" or .action == "wouldOff") | "\(.platform) \(.project)\(if .reason then " (" + .reason + ")" else "" end)"] | join(", ")')"
  if [ "$first" = true ]; then
    af_notify "Auto-deploy guard is on. First run, nothing changed. ${names:+From the next run it turns off: $names}"
  elif [ -n "$dry" ]; then [ -n "$names" ] || echo "guard (dry run): nothing to turn off."
  elif [ -n "$names" ]; then af_notify "Auto-deploy guard: turned auto-deploy off for $names."
  fi
  names="$(echo "$GUARD_ACTIONS" | jq -r '[.[] | select(.action == "failed" or .action == "error") | "\(.platform)\(if .project then " " + .project else "" end)"] | sort | join(", ")')"
  local why; why="$(echo "$GUARD_ACTIONS" | jq -r '[.[] | select(.action == "failed" or .action == "error") | .error // empty][0] // ""' | af_mask 2>/dev/null | cut -c1-80)"
  [ -z "$names" ] || [ "$names" = "$before" ] || af_notify "Auto-deploy guard: could not check or switch $names${why:+ ($why)}. See: deploys guard status"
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
