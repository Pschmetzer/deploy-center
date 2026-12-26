# shellcheck shell=bash
# lib/x-handover.sh — `deploys handover [--hours 24] [--json]`: what the next person on duty needs to know, from the
# journal and the deploy window.
#
# Four things: projects whose newest start or failure is a failure (so, not fixed yet; an ack from `deploys ack` is
# shown with it), the notes written with
# `deploys note` in the period, the counts of the period, and the deploy window: closed now or not, and when it next
# closes (or opens again), within the next 8 days. It asks no platform, and GitHub only about failing pull requests
# (as `deploys failing` does); the window is read from
# window.json (not the shared window of deploy-center.json, not `deploys lock`). Read-only. Journal times are UTC, the
# window's times are its own local times, as `deploys window` reads them.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), WINDOW, WINDOW_RULE, window_json, now_parts,
# die and die_usage.
# With a budget (deploys budget set 50) it also says when the month's forecast is near or over it, as `deploys forecast`
# does (IDEEN-16 #27): that one read asks Vercel's billing; --no-budget leaves it out.
# Projects held back now are named too (IDEEN-21-cli-b #1): locked (`deploys lock`), snoozed (`deploys snooze`, left out of
# changed until a time) and closed by their own `deploys limit`; JSON `held: [{project, kind, why, until}]`.
# Who is on call now and next, and the open claims (IDEEN-23-cli-b #2); JSON `onCall: {now, next: {name, from}}`, `claims`.
# x-command: handover | for the next person on duty: what still fails, the notes, the counts, when deploys close next, a budget near its end | deploys handover [--hours 24] [--no-budget] [--json] | --issue <owner/repo> [--yes]

# handover_next <window.json> <now parts "fri 08:49 2026-12-11">: the next change of the window after now, as
# {at:"fri 15:00 2026-12-11", closes:true|false, reason} or null. Only the times where a rule starts or ends are asked,
# so the answer is exact to the minute. Read in wall-clock time (a change of summer time is not counted).
handover_next() {
  jq -c --arg n "$2" 'def at($day; $time; $date): '"$WINDOW_RULE"';
    def hm: split(":") | (.[0] | tonumber) * 60 + ((.[1] // "0") | tonumber);
    def parts($t): {day: ($t | strftime("%a") | ascii_downcase), time: ($t | strftime("%H:%M")), date: ($t | strftime("%Y-%m-%d"))};
    . as $w | ($n | split(" ")) as $p
    | (($p[2] + "T" + $p[1] + ":00Z") | fromdateiso8601) as $now
    | ($w | at($p[0]; $p[1]; $p[2]) | .denied) as $closed
    | ($now - ($now % 86400)) as $d0
    | [ range(0; 9) as $k | ($w.deny // [])[] | (.from // "00:00"), (.to // "24:00")
        | select(type == "string" and test("^[0-9]{1,2}:[0-9]{2}$")) | ($d0 + $k * 86400 + (hm * 60)) | select(. > $now) ]
    | unique
    | map(. as $t | parts($t) as $q | ($w | at($q.day; $q.time; $q.date)) as $r
          | select($r.denied != $closed) | {at: "\($q.day) \($q.time) \($q.date)", closes: ($closed | not), reason: ($r.reason // null)})
    | .[0] // null' "$1" 2>/dev/null || echo null
}

# window_next_main [--json]: `deploys window next`, when the window closes or opens next (window.json only, as
# `handover` reads it), within 8 days. Exit 0; 2 when window.json could not be read.
window_next_main() {
  local w nx=null
  [ "$#" = 0 ] || die_usage "Usage: deploys window next [--json]"
  w="$(window_json)" || return 2
  if [ "$(jq -r .configured <<<"$w")" = true ]; then
    nx="$(handover_next "$WINDOW" "$(now_parts "$(jq -r '.tz // empty' "$WINDOW")")")"
  fi
  w="$(jq -c --argjson nx "$nx" '{configured: (.configured != false), closed: .denied, reason: (.reason // null), next: $nx}' <<<"$w")"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$w"; return 0; fi
  jq -r 'if (.configured | not) then "No deploy window set: deploys are allowed at any time."
    else (if .closed then "Closed now\(if .reason then " (\(.reason))" else "" end)" else "Open now" end)
      + (if .next == null then "; no change within the next 8 days."
         elif .next.closes then "; closes \(.next.at)\(if .next.reason then " (\(.next.reason))" else "" end)."
         else "; opens \(.next.at)." end) end' <<<"$w"
}

# handover_from <now> <hours> <window json>: stdin is the journal. What fails now is what `deploys failing` shows.
handover_from() {
  local j open
  j="$(cat)"
  open="$(failing_from "$1" <<<"$j")" || return 1
  open="$(failing_open_prs "$(failing_unignored "$open")")" || return 1
  jq -cRs --argjson now "$1" --argjson hours "$2" --argjson win "$3" --argjson fail "$open" "$INSIGHTS_JQ"'
    ($now - $hours * 3600) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts} | select(.t != null and .t <= $now) ] as $all
    | ($fail.projects | map({project, failedAt, detail, ack})) as $open
    | ($all | map(select(.t >= $since)) | sort_by(-.t)) as $l
    | { hours: $hours,
        open: $open,
        notes: ($l | map(select(.result == "note") | {at: .at, project: ((.name // "") | clean), text: ((.detail // "") | clean)})),
        deploys: ($l | map(select(started)) | length),
        failures: ($l | map(select(.result == "failed")) | length),
        window: {configured: ($win.configured // false), closed: ($win.denied // false), reason: ($win.reason // null), next: ($win.next // null)} }' <<<"$j"
}

# handover_owners: stdin is the handover JSON; each project still failing gets its owner (owners.json) and, when the owner
# is away today, the stand-in (deputies.json): who the next person on duty asks (IDEEN-44-5-12 #3). Unchanged without
# lib/x-owners.sh or an owners.json.
handover_owners() {
  local in o='{}' d='{}' t=""; in="$(cat)"
  if declare -F owners_load >/dev/null && [ -n "${OWNERS_JQ:-}" ] && [ -s "$CONFIG_DIR/owners.json" ]; then o="$(owners_load)"; fi
  if declare -F deputies_load >/dev/null && [ -n "${DEPUTIES_JQ:-}" ]; then d="$(deputies_load)"; t="$(deputies_today)"; fi
  [ "$o" != '{}' ] || { printf '%s\n' "$in"; return 0; }
  jq -c --argjson o "$o" --argjson d "$d" --arg t "$t" "$OWNERS_JQ${DEPUTIES_JQ:-def dstate(\$t): \"none\";}"'
    .open |= map(. + ((.project | split("/")) as $k | {platform: ($k[0] | ascii_downcase), name: ($k[1:] | join("/"))} | owner($o)) as $w
      | {owner: $w, deputy: (if $w and ($d[$w] | type) == "object" and ($d[$w] | dstate($t)) == "now" then $d[$w].deputy else null end)})' <<<"$in" 2>/dev/null \
    || printf '%s\n' "$in"
}

handover_print() {
  jq -r "${CLAIM_UNTIL_JQ:-def claim_until: strflocaltime(\"%H:%M\");}"'
    "Handover, the last \(.hours) hours (UTC)",
    (if (.open | length) == 0 then "  Failing now: nothing" else "  Failing now:", (.open[] | "    \(.project)  since \(.failedAt)\(if .detail != "" then "  (\(.detail))" else "" end)\(if .ack != null then "  acknowledged: \(.ack.text)" else "" end)\(if .owner then "  owner: \(.owner)\(if .deputy then " (away: ask \(.deputy))" else "" end)" else "" end)") end),
    (if (.notes | length) == 0 then "  Notes: none" else "  Notes:", (.notes[] | "    \(.at)  \(.project): \(.text)") end),
    "  Counts: \(.deploys) deploy\(if .deploys == 1 then "" else "s" end), \(.failures) failure\(if .failures == 1 then "" else "s" end)",
    (if (.window.configured | not) then "  Deploy window: none set (window.json)"
     else (if .window.closed then "  Deploy window: CLOSED now\(if .window.reason then " (\(.window.reason))" else "" end)" else "  Deploy window: open" end)
       + (if .window.next == null then ""
          elif .window.next.closes then "; closes \(.window.next.at)\(if .window.next.reason then " (\(.window.next.reason))" else "" end)"
          else "; opens \(.window.next.at)" end) end),
    (if .onCall == null then empty
     else "  On call: \(.onCall.now // "nobody")\(if .onCall.next then "; next: \(.onCall.next.name) from \(.onCall.next.from)" else "" end)" end),
    (if (.claims // []) == [] then empty else "  Claimed:", (.claims[] | "    \(.name): \(.note) (until \(.until | claim_until))") end),
    (if (.held // []) == [] then empty else "  Held back:", (.held[] | "    \(.project)  \(.kind)\(if .why then ": \(.why)" else "" end)\(if .until then " (until \(.until))" else "" end)") end),
    (if .budget == null or .budget.warning == null then empty
     else "  Budget: \(if .budget.warning == "over" then "OVER" else "near the end" end): the month ends at about $\(.budget.projectedUsd) of the $\(.budget.limitUsd) budget, $\(.budget.spentUsd) spent (deploys forecast)" end)'
}

# handover_people: who is on call now and who next from which day (a swap counted: `deploys oncall`), and the open
# claims (`deploys claim`) (IDEEN-23-cli-b #2): {onCall: {now, next: {name, from} | null} | null, claims: [{name, note, until}]}.
handover_people() {
  local oc="null" c="" t
  if declare -F oncall_load >/dev/null && [ -s "$(oncall_file)" ]; then
    t="$(oncall_today)"
    oc="$(oncall_load | jq -c --arg t "$t" --argjson s "$(oncall_swaps)" '
      ($s[$t] // ([.[] | select(.from <= $t)] | last | .name)) as $now
      | ([.[] | select(.from > $t) | {name, from}] + [$s | to_entries[] | select(.key > $t) | {name: .value, from: .key}])
        | sort_by(.from) | map(select(.name != $now)) | .[0] // null
      | if $now == null and . == null then null else {now: $now, next: .} end')" || oc="null"
  fi
  if declare -F claim_live >/dev/null; then c="$(claim_live 2>/dev/null)" || c=""; fi
  [ -n "$c" ] || c='{}'; [ -n "$oc" ] || oc="null"
  jq -nc --argjson o "$oc" --argjson c "$c" '{onCall: $o,
    claims: ($c | to_entries | map({name: .key, note: (.value.note // "" | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160]), until: .value.until}) | sort_by(.until))}'
}

# handover_held <now>: [{project, kind: lock|snooze|limit, why, until}] of what is held back now (files absent: none).
handover_held() {
  local locks='{}' snz='{}' lim="" n
  [ ! -s "${LOCKS_FILE:-}" ] || locks="$(jq -c 'if type == "object" then . else {} end' "$LOCKS_FILE" 2>/dev/null)" || locks='{}'
  [ ! -s "$CONFIG_DIR/snoozed.json" ] || snz="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/snoozed.json" 2>/dev/null)" || snz='{}'
  [ -n "$locks" ] || locks='{}'; [ -n "$snz" ] || snz='{}'
  if declare -F limit_load >/dev/null && declare -F limit_denied >/dev/null; then
    # read line by line: the key "*" (all projects) must not become a file name
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      lim="$lim$(jq -nc --arg p "$n" --arg w "$(limit_denied "$n")" 'if $w == "" then empty else {project:$p, kind:"limit", why:$w, until:null} end')"$'\n'
    done < <(limit_load | jq -r 'keys[]' 2>/dev/null)
  fi
  jq -nc --argjson now "$1" --argjson l "$locks" --argjson s "$snz" --arg lim "$lim" '
    [ ($l | to_entries[] | select(.value | type == "object") | {project:.key, kind:"lock", why:(.value.reason // null), until:null}),
      ($s | to_entries[] | select((.value | type) == "number" and .value > $now) | {project:.key, kind:"snooze", why:null, until:(.value | strftime("%Y-%m-%d %H:%M UTC"))}),
      ($lim | split("\n")[] | select(length > 0) | fromjson) ] | sort_by(.project, .kind)'
}

# handover_budget <now> <journal file> [warn percent]: {warning, spentUsd, projectedUsd, limitUsd} from `deploys forecast`'s
# sums, or null without a budget or when the spend cannot be read.
handover_budget() {
  local spent limit
  # lib/plan.sh is loaded on demand: without it there was never a budget line.
  declare -F budget_limit >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
  declare -F forecast_from >/dev/null && declare -F budget_spent >/dev/null || { echo null; return 0; }
  limit="$(DEPLOYS_NO_GITHUB=1 budget_limit 2>/dev/null | jq -c '.monthlyUsd // empty' 2>/dev/null)" || limit=""
  [ -n "$limit" ] || { echo null; return 0; }
  spent="$(budget_spent | jq -c '.spentUsd // null' 2>/dev/null)" || spent=""
  case "$spent" in ''|null) echo null; return 0 ;; esac
  forecast_from "$1" "$spent" "$limit" "${3:-80}" < "$2" | jq -c '{warning, spentUsd, projectedUsd, limitUsd}' 2>/dev/null || echo null
}

x_handover_main() {
  local issue="" yes=0 text hours=24 jf now win tz next bud=1 budget=null held ppl
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--hours takes a number of hours, 1 or more" ;; esac; hours="$2"; shift ;;
      --no-budget) bud="" ;;
      --issue) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--issue takes a repository, owner/name"; issue="$2"; shift ;;
      --yes) yes=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys handover [--hours 24] [--no-budget] [--json] | --issue <owner/repo> [--yes]" ;;
    esac
    shift
  done
  [ "${#hours}" -le 4 ] && [ "$hours" -le 2160 ] || die_usage "--hours: 2160 at most"
  if [ -n "$issue" ]; then
    # The same text as an issue for the stand-in. A public repository would show project names to everyone: only a private one.
    [ "${json:-0}" != 1 ] || die_usage "--issue writes text: not with --json"
    if [ -n "$bud" ]; then text="$(x_handover_main --hours "$hours")" || return 1
    else text="$(x_handover_main --hours "$hours" --no-budget)" || return 1; fi
    if [ "$yes" != 1 ]; then printf '%s\n\nWould open this as an issue in %s (private repositories only): deploys handover --issue %s --yes\n' "$text" "$issue" "$issue"; return 0; fi
    require_write "handover --issue"
    command -v gh >/dev/null 2>&1 || die "handover --issue needs the GitHub CLI (gh) and its login"
    [ "$(gh api "repos/$issue" --jq .private 2>/dev/null </dev/null)" = true ] || die "$issue is not a private repository this login can read: nothing was written."
    gh api -X POST "repos/$issue/issues" -f "title=Handover $(date +%Y-%m-%d)" -f "body=$(printf '```\n%s\n```' "$text" | af_mask)" --jq .html_url 2>/dev/null </dev/null || die "GitHub did not open the issue in $issue."
    return 0
  fi
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  win="$(window_json 2>/dev/null)"; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$win" || win='{}'
  if [ "$(jq -r '.configured // false' <<<"$win")" = true ]; then
    tz="$(jq -r '.tz // empty' "$WINDOW" 2>/dev/null)" || tz=""
    next="$(handover_next "$WINDOW" "$(now_parts "$tz")")"; [ -n "$next" ] || next=null
    win="$(jq -c --argjson n "$next" '. + {next: $n}' <<<"$win")"
  fi
  [ -z "$bud" ] || budget="$(handover_budget "$now" "$jf")"; [ -n "$budget" ] || budget=null
  held="$(handover_held "$now")"; [ -n "$held" ] || held='[]'
  ppl="$(handover_people)"; [ -n "$ppl" ] || ppl='{"onCall":null,"claims":[]}'
  # the lines per project (deploys project-budget, IDEEN-44-early #7): only those near or over them
  local pb='[]'
  if [ -n "$bud" ] && [ -s "$CONFIG_DIR/project-budgets.json" ] && declare -F pbudget_status >/dev/null; then
    pb="$( { json=1 pbudget_status 2>/dev/null || true; } | jq -c '[(.projects // [])[] | select(.warning != null) | {project, warning, projectedUsd, monthlyUsd}]' 2>/dev/null)" || pb='[]'
    [ -n "$pb" ] || pb='[]'
  fi
  if [ "${json:-0}" = 1 ]; then handover_from "$now" "$hours" "$win" < "$jf" | handover_owners | jq --argjson b "$budget" --argjson h "$held" --argjson p "$ppl" --argjson pb "$pb" '. + {held: $h, budget: $b, projectBudgets: $pb} + $p'
  else
    handover_from "$now" "$hours" "$win" < "$jf" | handover_owners | jq -c --argjson b "$budget" --argjson h "$held" --argjson p "$ppl" '. + {held: $h, budget: $b} + $p' | handover_print
    jq -r '.[] | "  Project budget: \(.project) \(if .warning == "over" then "OVER" else "near" end) its line, about $\(.projectedUsd) of $\(.monthlyUsd) (deploys project-budget)"' <<<"$pb"
  fi
}
