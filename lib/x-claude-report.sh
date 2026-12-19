# shellcheck shell=bash
# lib/x-claude-report.sh — `deploys claude-report`: one day of Claude Code in a few lines. Tokens and the estimated cost,
# the pull requests the sessions linked and how many of them are merged, the builds that failed (the journal), how long
# sessions waited for you, and the top 3 wasters. A report only: nothing is stopped, switched or archived.
#
#   deploys claude-report [--yesterday] [--json] [--push] [--offline]
#
# Tokens and cost: the same reading as `deploys claude-usage` (lib/x-claude-usage.sh, API list prices, an estimate).
# Pull requests: the pr-link lines of the transcripts in that day; whether each is merged is asked with `gh api`
# (20 at most; --offline or no gh: not asked). Waiting for you: the seconds between a session's last step and your next
# prompt, each pause counted up to 4 hours. Wasters: the sessions of that day by cost, those with a hint first (the
# model does not fit the task: `deploys model-check`; too long or several tasks: `deploys long-sessions`; many answers
# with no file edited and no pull request). --push sends the one line through `deploys notify` (this Mac, your own
# command, the push webhook). `deploys morning` shows yesterday's line, `deploys digest` the tokens of its days.
# Tests: DEPLOYS_CLAUDE_PROJECTS and DEPLOYS_CLAUDE_USAGE_NOW. Bash 3.2.
# x-command: claude-report | one day of Claude Code: tokens and cost, merged PRs, failed builds, time waiting for you, top 3 wasters | deploys claude-report [--yesterday] [--json] [--push] [--offline]

CR_WAIT_CAP=14400   # one pause counts up to 4 hours: a night away is not waiting

# cr_build <today|yesterday> <offline 0|1>: the report as one JSON object.
cr_build() {
  local which="${1:-today}" offline="${2:-0}" days=1 until=0 since now usage facts mc ls jf fails='[]' prs='[]' merged='{}' r n m
  now="$(cu_now)"
  if [ "$which" = yesterday ]; then days=2; until="$(cu_since 1)"; since="$(cu_since 2)"; else since="$(cu_since 1)"; fi
  usage="$(cu_records "$days" "$until" | cu_report "$days" 500 "" "")" || usage='{}'
  facts="$(cs_facts "$days")"
  mc="$(printf '%s\n' "$facts" | sed '/^$/d' | mc_judge 1 2>/dev/null)" || mc='{"sessions":[]}'
  ls="$(printf '%s\n' "$facts" | sed '/^$/d' | ls_judge 1 2>/dev/null)" || ls='{"sessions":[]}'
  [ -n "$mc" ] || mc='{"sessions":[]}'; [ -n "$ls" ] || ls='{"sessions":[]}'
  # The pull requests linked in that day.
  prs="$(printf '%s\n' "$facts" | sed '/^$/d' | jq -sc --argjson a "$since" --argjson b "$until" --argjson now "$now" '
    [.[] | .session as $s | .prs[] | select(.t != null and .t >= $a and .t < (if $b == 0 then $now + 1 else $b end)) + {session: $s}]
    | unique_by([.repo, .number]) | sort_by(.t)')" || prs='[]'
  [ -n "$prs" ] || prs='[]'
  if [ "$offline" = 0 ] && command -v gh >/dev/null 2>&1; then
    merged="$(jq -r '.[0:20][] | "\(.repo) \(.number)"' <<<"$prs" | while read -r r n; do
      # Only owner/name and a number go to gh.
      [[ "$r" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ && "$n" =~ ^[0-9]+$ ]] || continue
      m="$(with_timeout 20 gh api "repos/$r/pulls/$n" --jq '.merged_at // ""' 2>/dev/null </dev/null)" || continue
      jq -nc --arg k "$r#$n" --arg m "$m" '{($k): ($m != "")}'
    done | jq -sc 'add // {}')" || merged='{}'
    [ -n "$merged" ] || merged='{}'
  else merged=null; fi
  jf="$(journal_file)"
  if [ -s "$jf" ]; then
    fails="$(jq -cRs --argjson a "$since" --argjson b "$until" --argjson now "$now" '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      [split("\n")[] | fromjson? | objects | select(.result == "failed")
       | . + {t: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null)}
       | select(.t != null and .t >= $a and .t < (if $b == 0 then $now + 1 else $b end))
       | {name: (.name // "" | clean), platform: (.platform // "" | clean), detail: ((.detail // "") | clean)}]' < "$jf" 2>/dev/null)" || fails='[]'
    [ -n "$fails" ] || fails='[]'
  fi
  printf '%s\n' "$facts" | sed '/^$/d' | jq -sc --arg which "$which" --argjson a "$since" --argjson b "$until" --argjson now "$now" \
    --argjson u "$usage" --argjson mc "$mc" --argjson ls "$ls" --argjson prs "$prs" --argjson merged "$merged" \
    --argjson fails "$fails" --argjson cap "$CR_WAIT_CAP" '
    (if $b == 0 then $now + 1 else $b end) as $end
    | ($u.sessions // []) as $us
    | ($us | map(.session)) as $ids
    | (map(select(.session as $s | $ids | index($s)))) as $f
    | ([$f[] | .waits[] | select(.t >= $a and .t < $end) | ([.s, $cap] | min)] | add // 0) as $wait
    | ($mc.sessions | map({key: .session, value: .}) | from_entries) as $m
    | ($ls.sessions | map({key: .session, value: .}) | from_entries) as $l
    | ($f | map({key: .session, value: .}) | from_entries) as $fx
    | def fam: if test("opus") then "Opus" elif test("sonnet") then "Sonnet" elif test("haiku") then "Haiku" else . end;
      [$us[] | .session as $s | ($m[$s] // {}) as $j | ($l[$s] // {}) as $k | ($fx[$s] // {}) as $x
       | {session: $s, project, model, answers, tokens, usd,
          flags: [ (select($j.verdict == "hint") | "\($j.family | fam) for a \($j.size) task (\($j.why)): \($j.suggest | fam) would do"),
                   (select($k.long == true) | "too long: \($k.reasons | join(", ")): archive it, start a new one"),
                   (select(($x.edits // 1) == 0 and (($x.prs // []) | length) == 0 and .answers >= 20) | "\(.answers) answers, no file edited and no pull request") ]}] as $all
    | (($all | map(select(.flags | length > 0))) + ($all | map(select(.flags | length == 0)))) as $ranked
    | {day: ($a | strflocaltime("%Y-%m-%d")), which: $which,
       from: ($a | todate), until: ($end - (if $b == 0 then 1 else 0 end) | todate),
       sessions: ($us | length), answers: ($u.answers // 0),
       tokens: ($u.total.tokens // 0), usd: ($u.total.usd // null), priced: ($u.priced // true),
       byModel: [($u.byModel // [])[] | {model, tokens, usd}],
       prs: {linked: ($prs | length), merged: (if $merged == null then null else ([$merged[] | select(.)] | length) end),
             list: [$prs[] | {repo, number, session: .session, merged: (if $merged == null then null else $merged["\(.repo)#\(.number)"] end)}]},
       builds: {failed: ($fails | length), list: $fails},
       waitedMin: ($wait / 60 | floor),
       wasters: [$ranked[] | select(.tokens > 0)] [0:3]}'
}

# cr_line: stdin is the report JSON; the one line for a notification or the morning report.
cr_line() {
  jq -r 'def k: if . >= 1000000 then "\((. / 100000 | floor) / 10)M" elif . >= 1000 then "\(. / 1000 | floor)k" else tostring end;
    "\(.tokens | k) tokens" + (if .usd != null then " (about $\(.usd))" else "" end)
    + ", \(.sessions) session\(if .sessions == 1 then "" else "s" end)"
    + (if .prs.merged != null then ", \(.prs.merged) of \(.prs.linked) PRs merged" else ", \(.prs.linked) PRs linked" end)
    + ", \(.builds.failed) failed build\(if .builds.failed == 1 then "" else "s" end)"
    + ", waited for you \(.waitedMin) min"
    + (if ((.wasters // []) | map(select(.flags | length > 0)) | length) > 0
       then "; look at " + (.wasters | map(select(.flags | length > 0)) | .[0] | "\(.project) \(.session[0:8])") else "" end)'
}

cr_text() {
  jq -r 'def k: if . >= 1000000 then "\((. / 100000 | floor) / 10)M" elif . >= 1000 then "\(. / 1000 | floor)k" else tostring end;
    def money: if . == null then "price unknown" else "$\(.)" end;
    "Claude Code, \(.which) (\(.day))",
    "  Sessions: \(.sessions), \(.tokens | k) tokens, \(.usd | money)\(if .usd != null then " (estimate, API list prices\(if .priced then "" else "; some models without a price" end))" else "" end)",
    (if (.byModel | length) > 0 then "  Models: " + (.byModel | map("\(.model) \(.tokens | k)\(if .usd != null then " ($\(.usd))" else "" end)") | join(", ")) else empty end),
    "  Pull requests: \(.prs.linked) linked" + (if .prs.merged == null then " (merged not asked: --offline or no gh)" else ", \(.prs.merged) merged" end),
    (.prs.list[] | "    \(.repo)#\(.number)\(if .merged == true then " merged" elif .merged == false then " open or closed" else "" end)"),
    "  Failed builds: \(.builds.failed)", (.builds.list[] | "    \(.name) (\(.platform)): \(.detail)"),
    "  Waited for you: \(if .waitedMin >= 60 then "\(.waitedMin / 60 | floor) h \(.waitedMin % 60) min" else "\(.waitedMin) min" end)",
    (if (.wasters | length) > 0 then "  Top wasters:",
       (.wasters | to_entries[] | "    \(.key + 1). \(.value.project) \(.value.session[0:8])  \(.value.usd | money)  \(.value.tokens | k) tokens  \(.value.model)",
          (.value.flags[] | "       \(.)")) else empty end),
    "Only a report: nothing was stopped, switched or archived."'
}

x_claude_report_main() {
  local which=today push=0 offline=0 out
  while [ $# -gt 0 ]; do
    case "$1" in
      --today) which=today ;;
      --yesterday) which=yesterday ;;
      --push) push=1 ;;
      --offline) offline=1 ;;
      --json) json=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys claude-report [--yesterday] [--json] [--push] [--offline]" ;;
    esac
    shift
  done
  command -v jq >/dev/null 2>&1 || die "claude-report needs jq."
  out="$(cr_build "$which" "$offline")" || die "The report could not be built."
  [ -n "$out" ] || die "The report could not be built."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else cr_text <<<"$out"; fi
  # The line goes through deploys notify: the Mac, DEPLOYS_NOTIFY_CMD and the push webhook, whichever is set up.
  if [ "$push" = 1 ]; then "$SELF" notify "Claude $which: $(cr_line <<<"$out")" >/dev/null 2>&1 || echo "The push could not be sent (deploys notify status)." >&2; fi
  return 0
}
