# shellcheck shell=bash
# lib/preview.sh — `deploys preview <project>`: what a production deploy of one project would do, started by nothing.
#
#   deploys preview <project> [--json]
#
# Puts together what is already known and shows it in one place: the commits that wait, the files they touch, the
# risk check, the rule that matches, the deploy window (freeze), the monthly budget and a verdict. It only reads:
# nothing is started, no hook runs, nothing is written. Sourced by deploys; uses die, resolve, journal-free helpers.

# preview_from <project JSON> <notes JSON> <risk JSON> <rules JSON> <window JSON> <budget JSON>: one object.
# Every part may be null (not known / not set up); the verdict is the worst of what is known.
preview_from() {
  jq -nc --argjson p "$1" --argjson notes "$2" --argjson risk "$3" --argjson rules "$4" --argjson win "$5" --argjson budget "$6" --argjson cl "${7:-[]}" --argjson env "${8:-null}" --arg unk "${9:-}" '
    ($notes.commits // []) as $c
    | ($rules | map(select(.matched)) | sort_by(.index) | .[0]) as $rule
    | ($win.denied == true) as $frozen
    # The number of the team (budget of deploy-center.json) only informs: only a budget set on this Mac blocks (lib/plan.sh).
    | ($budget != null and $budget.over == true and ($budget.from // "budget.json") == "budget.json") as $over
    | ($rule != null and $rule.action == "hold") as $held
    | (if $unk != "" then $unk
       elif ($c | length) == 0 and ($risk.level // "unknown") == "unknown" then "the waiting commits could not be read" else "" end) as $why
    | { project:$p.name, platform:$p.platform, wouldDeploy:true, preview:false,
        head:($risk.head // null),
        commits:{count:($c | length), list:($c[0:10] | map({sha:(.sha // null), message:.message, author:(.author // null)}))},
        files:($risk.files // null), lines:($risk.lines // null),
        risk:{level:($risk.level // "unknown"), reasons:(($risk.reasons // []) | map(.text))},
        rule:(if $rule then {name:$rule.rule, action:$rule.action} + (if $rule.reason then {reason:$rule.reason} else {} end) else null end),
        freeze:{denied:$frozen, reason:(if $frozen then $win.reason else null end)},
        budget:(if $budget == null then null else {monthlyUsd:$budget.monthlyUsd, spentUsd:$budget.spentUsd, over:$budget.over} end),
        blockers:([ (if $frozen then "deploy window closed: \($win.reason)" else empty end),
                    (if $over then "over the monthly budget" else empty end),
                    (if $held then "rule \"\($rule.rule)\" says hold\(if $rule.reason then " (\($rule.reason))" else "" end)" else empty end),
                    (if $why != "" and ($frozen or $over or $held | not) then $why else empty end) ]),
        verdict:(if $frozen or $over or $held then "blocked"
                 elif $why != "" then "unknown"
                 elif ($risk.level // "") == "red" then "careful"
                 elif ($c | length) == 0 and $risk.level == "green" then "nothing-waits"
                 else "ok" end),
        checklist:$cl,
        envDiff:(if $env != null and $env.same == false then {onlyProduction:$env.onlyProduction, onlyPreview:$env.onlyPreview} else null end),
        startedNothing:true }'
}

preview_print() {  # stdin: preview JSON
  jq -r '
    "Preview of a production deploy: \(.project) (\(.platform))",
    "  Commits: \(.commits.count)\(if .commits.count == 0 then " (nothing waits, or the live commit is not known)" else "" end)",
    (.commits.list[] | "    \((.sha // "-")[0:7])  \(.message)\(if .author then " (" + .author + ")" else "" end)"),
    (if .files != null then "  Files: \(.files), lines changed: \(.lines)" else empty end),
    "  Risk: \(.risk.level)",
    (.risk.reasons[] | "    - \(.)"),
    "  Rule: \(if .rule then "\(.rule.name) -> \(.rule.action)\(if .rule.reason then " (\(.rule.reason))" else "" end)" else "none matches" end)",
    "  Deploy window: \(if .freeze.denied then "CLOSED (\(.freeze.reason))" else "open" end)",
    "  Budget: \(if .budget == null then "none set" else "$\(.budget.spentUsd // "?") of $\(.budget.monthlyUsd) spent this month\(if .budget.over then " (over)" else "" end)" end)",
    (if (.checklist // []) == [] then empty else "  Your checklist (a reminder; nothing waits for it):", (.checklist[] | "    [ ] \(.)") end),
    (if .envDiff then "  Env names: production and preview differ" + ([(if (.envDiff.onlyProduction | length) > 0 then " — only in production: \(.envDiff.onlyProduction | join(", "))" else empty end),
       (if (.envDiff.onlyPreview | length) > 0 then " — only in preview: \(.envDiff.onlyPreview | join(", "))" else empty end)] | join("")) + " (names only; deploys env-diff \(.project))" else empty end),
    "  Verdict: \(.verdict)\(if (.blockers | length) > 0 then " - " + (.blockers | join("; ")) else "" end)",
    "Nothing was started. To deploy: deploys deploy \(.project)"'
}

preview_main() {  # preview_main <project> [--json handled globally]
  local p="" j
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -*) die "Unknown option $1. Usage: deploys preview <project> [--json]" ;;
      *) [ -z "$p" ] || die "Usage: deploys preview <project> [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys preview <project> [--json]"
  safe_name "$p"; resolve "$p"
  local plat="$PLAT" name="$PNAME" notes risk rules win budget
  local unk=""
  notes="$("$SELF" notes "$p" --json 2>/dev/null)" && [ -n "$notes" ] || { notes='{"commits":[]}'; unk="the waiting commits could not be read"; }
  # A risk that could not be judged is no "ok": the verdict says unknown, with the reason.
  risk="$("$SELF" risk "$p" --json 2>/dev/null)" && [ -n "$risk" ] || { risk='{"level":"unknown","reasons":[]}'; unk="${unk:+$unk; }the risk could not be judged"; }
  # The rules, asked about this one project only. Output and exit code count apart: a platform that could not be read
  # ends "rules check" with an error, and what it did say (a hold rule) still counts. Only this project's platform is
  # listed: the other hosts have nothing to say about it, and autoship asks once per project.
  local raw rrc=0
  raw="$(DEPLOYS_ONLY="$name" DEPLOYS_ONLY_ID="$PID" DEPLOYS_ONLY_PLATFORM="$plat" "$SELF" rules check --json 2>/dev/null)" || rrc=$?
  rules="$(jq -c --arg n "$name" --arg pl "$plat" 'if type == "array" then [.[] | select(.name == $n and .platform == $pl)] else error("no list") end' 2>/dev/null <<<"$raw")" || rules=""
  if [ -z "$rules" ] || { [ "$rrc" != 0 ] && [ "$rules" = '[]' ]; }; then rules='[]'; unk="${unk:+$unk; }the rules could not be checked"; fi
  # A damaged window or budget file is no "open" or "none": the verdict says unknown, with the reason.
  win="$(window_json "$name" 2>/dev/null)" || { win='{"denied":false}'; unk="${unk:+$unk; }the deploy window could not be read"; }
  if team_on; then
    local why; why="$(team_window_denied "$name" 2>/dev/null || true)"
    [ -z "$why" ] || win="$(jq -nc --arg r "$why" '{denied:true, reason:$r}')"
  fi
  budget="$(budget_json 0 2>/dev/null)" || { budget=null; [ ! -s "${BUDGET:-}" ] || unk="${unk:+$unk; }the budget could not be read"; }
  [ -n "$budget" ] || budget=null
  local cl='[]'; ! declare -F checklist_points >/dev/null || cl="$(checklist_points "$name")"; [ -n "$cl" ] || cl='[]'
  # Production and preview variable names, only with the switch on (lib/envdiff.sh); never a value, never a stop.
  local env=null; if declare -F envdiff_warn_on >/dev/null && envdiff_warn_on; then env="$(envdiff_quick "$plat" "$PID")"; [ -n "$env" ] || env=null; fi
  j="$(preview_from "$(jq -nc --arg n "$name" --arg p "$plat" '{name:$n, platform:$p}')" "$notes" "$risk" "$rules" "$win" "$budget" "$cl" "$env" "$unk")"
  if [ "${json:-0}" = 1 ]; then echo "$j" | jq .; else echo "$j" | preview_print; fi
}
