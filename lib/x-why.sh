# shellcheck shell=bash
# lib/x-why.sh — `deploys why <project>`: one answer to "why is this not live?".
#
#   deploys why <project> [--offline] [--json]
#
# Asks everything this Mac already knows, one check each, and says for each that holds the project back how to clear it:
# observer mode, `ignore`, `snooze`, `lock` and `limit`, the deploy window (window.json and the shared window), the newest
# deploy failing (the journal; with the earlier fix when the same error came before, lib/x-recurring.sh), a deploy planned
# with `deploy-at`, a claim on it. Without --offline it also asks the platform and GitHub (as `explain` does) whether
# there is anything new to deploy at all. Reads only: nothing starts, nothing is written. Exit 0 whatever the answer.
# Sourced by deploys; uses the helpers of locks.sh, insights.sh, freeze, x-snooze.sh, x-failing.sh, x-deploy-at.sh,
# x-claim.sh and x-recurring.sh where they are there (each check is skipped without its file), SELF, json, die_usage.
# x-command: why | why a project is not live: ignore, snooze, lock, window, failure, rules, nothing new; with the command that clears each | deploys why <project> [--offline] [--json]

why_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# why_row <check> <holds: true|false> <says> [<clear>]: one check as a JSON line.
why_row() { jq -nc --arg c "$1" --argjson h "$2" --arg s "$3" --arg f "${4:-}" '{check:$c, holds:$h, says:$s, clear:(if $f == "" then null else $f end)}'; }

# why_checks <project>: the offline checks, one JSON line each.
why_checks() {
  local p="$1" bare="${1#*:}" now t w jf f r
  now="$(why_now)"
  t="$(readonly_from 2>/dev/null)" || t=""
  if [ -n "$t" ]; then why_row observer true "this Mac only watches (observer mode: $t)" "deploys readonly off"
  else why_row observer false "this Mac may deploy"; fi
  if declare -F ignored_list >/dev/null; then
    if jq -e --arg p "$p" --arg b "$bare" 'index($p) != null or index($b) != null or (($p | contains(":") | not) and any(.[]; tostring | sub("^[a-z0-9-]+:"; "") == $b))' <<<"$(ignored_list)" >/dev/null 2>&1; then
      # Its end and reason, when `ignore` was given them.
      w="for good (deploys ignore)"
      if declare -F ignore_notes >/dev/null; then
        t="$(ignore_notes | jq -r --arg p "$p" --arg b "$bare" '.[$p] // .[$b] // empty | "\(if .until then "until \(.until | strflocaltime("%Y-%m-%d %H:%M"))" else "for good" end) (deploys ignore)\(if .reason then ": \(.reason)" else "" end)"')"
        [ -z "$t" ] || w="$t"
      fi
      why_row ignore true "left out of changed and deploy-changed $w" "deploys ignore $bare --undo"
    else why_row ignore false "not ignored"; fi
  fi
  if declare -F snooze_live >/dev/null; then
    t="$(snooze_live | jq -r --arg p "$p" --arg b "$bare" '.[$p] // .[$b] // empty')"
    if [ -n "$t" ]; then why_row snooze true "snoozed until $(snooze_when "$t")" "deploys snooze $bare --undo"
    else why_row snooze false "not snoozed"; fi
  fi
  if declare -F lock_denied >/dev/null; then
    t="$(lock_denied "$p")"
    if [ -n "$t" ]; then
      case "$t" in *"deploys unlock"*) f="deploys unlock $bare" ;; *) f="deploys limit (or --force \"why\" once)" ;; esac
      why_row lock true "$t" "$f"
    else why_row lock false "not locked, under its limit"; fi
  fi
  w="$(window_json "$bare" 2>/dev/null)" || w='{"denied":false}'
  if [ "$(jq -r '.denied // false' <<<"$w")" = true ]; then
    why_row window true "the deploy window is closed: $(jq -r '.reason // "no reason"' <<<"$w")" "deploys window next (or --force \"why\" once)"
  else why_row window false "the deploy window is open$(jq -r 'if .configured == false then " (none is set)" else "" end' <<<"$w")"; fi
  if declare -F team_window_denied >/dev/null; then
    t="$(team_window_denied "$bare" 2>/dev/null)" || t=""
    [ -z "$t" ] || why_row team-window true "the shared window of deploy-center.json: $t" "deploys config (or --force \"why\" once)"
  fi
  if declare -F failing_from >/dev/null; then
    jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
    r="$(failing_from "$now" < "$jf" 2>/dev/null | jq -c --arg p "$p" --arg b "$bare" '[.projects[] | select(.name == $b or .project == $p or ((.platform | ascii_downcase) + ":" + .name) == $p)][0] // empty')" || r=""
    if [ -n "$r" ]; then
      why_row failed true "$(jq -r '"the newest deploy failed \(.sinceHours) h ago\(if .detail != "" then " (\(.detail))" else "" end)\(if .ack then "; acknowledged: \(.ack.text)" else "" end)"' <<<"$r")" "deploys logs $bare"
      # Has this error come before, and what fixed it then (lib/x-recurring.sh)? A note, it holds nothing back.
      ! declare -F recur_why >/dev/null || recur_why "$p" 2>/dev/null || true
    else why_row failed false "its newest deploy did not fail"; fi
  fi
  if declare -F deployat_load >/dev/null; then
    t="$(deployat_load | jq -r --arg b "$bare" '[.[]? | select(type == "object" and .name == $b)][0] | select(. != null and .after) | .after | join(", ")' 2>/dev/null)" || t=""
    [ -z "$t" ] || why_row deploy-at false "a deploy is planned once $t merged (deploys deploy-at list)"
    t="$(deployat_load | jq -r --arg b "$bare" '[.[]? | select(type == "object" and .name == $b)][0] | select(. != null and (.after | not)) | .at // empty' 2>/dev/null)" || t=""
    [ -z "$t" ] || why_row deploy-at false "a deploy is planned for $(deployat_fmt "$t") (deploys deploy-at list)"
  fi
  if declare -F claim_live >/dev/null; then
    t="$(claim_live | jq -r --arg p "$p" --arg b "$bare" '(.[$p] // .[$b]) | select(. != null) | .note // ""')"
    [ -z "$t" ] || why_row claim false "someone is on it: $t"
  fi
}

# why_online <project>: is there anything new to deploy (the answer of `explain`), and the rules' word, as JSON lines.
why_online() {
  local p="$1" e r
  e="$("$SELF" explain "$p" 2>&1 | tail -n 1)" || e=""
  case "$e" in
    yes:*) why_row changed false "there is something new to deploy (${e#yes: })" ;;
    # Live is current: nothing to do, so it holds nothing back. Every other "no:" (building, paused, behind, …) does.
    "no: live commit "*" is the branch head" | "no: the waiting commits change nothing under its folder "*)
      why_row changed false "nothing new to deploy: ${e#no: }" | jq -c '. + {upToDate: true}' ;;
    no:*) why_row changed true "nothing to deploy: ${e#no: }" ;;
    unknown:*) why_row changed true "not known whether there is anything new: ${e#unknown: }" "deploys doctor" ;;
    *) why_row changed true "the platform could not be asked: ${e:-no answer}" "deploys doctor" ;;
  esac
  # A deploy that built but crashed at start: say why, not only "update failed".
  r="$("$SELF" error-kind "$p" --json 2>/dev/null)" || r=""
  [ -n "$r" ] || r='{}'
  case "$(jq -r '.kind // ""' <<<"$r" 2>/dev/null)" in
    runtime-oom) why_row runtime false "start crash: out of memory ($(jq -r '.line' <<<"$r"))" "deploys logs $p" ;;
    runtime-crash) why_row runtime false "start crash: $(jq -r '.line | sub("^runtime failure: crash "; "")' <<<"$r")" "deploys logs $p" ;;
    health-check) why_row runtime false "start failed: health check" "deploys logs $p" ;;
  esac
  if [ -s "$CONFIG_DIR/rules.json" ]; then
    r="$("$SELF" rules check --json 2>/dev/null | jq -c --arg b "${p#*:}" '[.[]? | select((.name == $b or .project == $b) and .matched == true and .action == "hold")][0] // empty' 2>/dev/null)" || r=""
    [ -z "$r" ] || why_row rule true "a hold rule matches: $(jq -r '.rule // "rule \(.index)"' <<<"$r")" "deploys rules check"
  fi
}

x_why_main() {
  local p="" offline=0 rows held up
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --offline) offline=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys why <project> [--offline] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys why <project> [--offline] [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys why <project> [--offline] [--json]"
  case "$p" in *[!A-Za-z0-9._:/@-]*) die "A project name has letters, digits and . _ : / @ - only" ;; esac
  rows="$(why_checks "$p"; [ "$offline" = 1 ] || why_online "$p")"
  rows="$(printf '%s\n' "$rows" | jq -sc '.')"
  held="$(jq '[.[] | select(.holds)] | length' <<<"$rows")"
  up="$(jq 'any(.[]; .upToDate == true)' <<<"$rows")"
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg p "$p" --argjson off "$offline" --argjson up "$up" '{project:$p, offline:($off == 1), upToDate:$up, held:([.[] | select(.holds)] | length), checks:.}' <<<"$rows"
    return 0
  fi
  if [ "$up" = true ]; then echo "$p is up to date: nothing new to deploy."; else echo "Why $p is not live:"; fi
  jq -r '.[] | if .check == "recurring" then "  ↺ \(.says)  → \(.clear)" else (if .holds then "  ✗ " else "  ✓ " end) + .says + (if .holds and .clear then "  → \(.clear)" else "" end) end' <<<"$rows"
  if [ "$up" = true ]; then
    [ "$held" = 0 ] || echo "$held thing(s) would hold back the next deploy."
  elif [ "$held" = 0 ]; then
    if [ "$offline" = 1 ]; then echo "Nothing on this Mac holds it back. Is there anything new? deploys why $p (without --offline)"
    else echo "Nothing holds it back: deploy it with deploys deploy $p (or tick it in the app)."; fi
  else echo "$held thing(s) hold it back."; fi
}
