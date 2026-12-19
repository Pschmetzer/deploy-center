# shellcheck shell=bash
# lib/x-long-sessions.sh — `deploys long-sessions`: Claude Code sessions that grew too long or took on several tasks,
# with the hint "archive it, start a new session" (one task = one session). Only a hint: nothing is archived or ended.
#
# Read from each session's main transcript (cs_facts, lib/x-model-check.sh): the context of its last answer, its
# answers, the prompts typed, how often it was compacted, and signs of more than one task: several git branches,
# several pull requests it linked, or a long prompt after a long quiet spell. Limits: the defaults below, or any key in
# <config>/long-sessions.json; `deploys long-sessions limits` shows them.
# Tests: DEPLOYS_CLAUDE_PROJECTS and DEPLOYS_CLAUDE_USAGE_NOW (lib/x-claude-usage.sh). Bash 3.2.
# x-command: long-sessions | Claude Code sessions that grew too long or took on several tasks: "archive it, start a new one" | deploys long-sessions [--days 2] [--all] [--json] | limits

LS_LIMITS_DEFAULT='{"contextMax": 200000, "tokensMax": 40000000, "answersMax": 400, "promptsMax": 30, "compactionsMax": 1,
  "branchesMax": 1, "prsMax": 1, "taskGapMin": 45}'

ls_limits_file() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/long-sessions.json"; }
ls_limits() {
  local f own='{}'; f="$(ls_limits_file)"
  if [ -f "$f" ]; then
    own="$(jq -c 'if type == "object" then with_entries(select((.value | type) == "number" and .value >= 0)) else error("no object") end' "$f" 2>/dev/null)" \
      || { echo "Note: $f could not be read; the default limits apply." >&2; own='{}'; }
  fi
  jq -nc --argjson a "$LS_LIMITS_DEFAULT" --argjson b "$own" '$a + $b'
}

# ls_judge [all]: cs_facts lines on stdin → {limits, long, sessions: [{session, project, model, ..., reasons, tasks, long}]}.
ls_judge() {
  jq -sc --argjson l "$(ls_limits)" --argjson all "${1:-0}" '
    def k: if . >= 1000000 then "\((. / 100000 | floor) / 10)M" elif . >= 1000 then "\(. / 1000 | floor)k" else tostring end;
    map(. as $s
      | (1 + ($s.gaps | map(select(. >= $l.taskGapMin * 60)) | length)) as $gapTasks
      | ([$gapTasks, ($s.branches | length), ($s.prs | length)] | max) as $tasks
      | [ (select($s.context > $l.contextMax) | "context \($s.context | k) tokens (over \($l.contextMax | k))"),
          (select($s.tokens > $l.tokensMax) | "\($s.tokens | k) tokens in all (over \($l.tokensMax | k))"),
          (select($s.answers > $l.answersMax) | "\($s.answers) answers (over \($l.answersMax))"),
          (select($s.prompts > $l.promptsMax) | "\($s.prompts) prompts (over \($l.promptsMax))"),
          (select($s.compactions > $l.compactionsMax) | "compacted \($s.compactions) times"),
          (select(($s.branches | length) > $l.branchesMax) | "\($s.branches | length) branches"),
          (select(($s.prs | length) > $l.prsMax) | "\($s.prs | length) pull requests"),
          (select($gapTasks > 1 and $gapTasks > ($s.branches | length) and $gapTasks > ($s.prs | length))
            | "\($gapTasks - 1) new task\(if $gapTasks > 2 then "s" else "" end) after a pause of \($l.taskGapMin) min or more") ] as $r
      | ($s | del(.prompt, .file, .gaps, .waits, .tools, .models)) + {tasks: $tasks, reasons: $r, long: ($r | length > 0)})
    | map(select($all == 1 or .long))
    | {limits: $l, long: map(select(.long)) | length, sessions: sort_by(-(.reasons | length), -.context)}'
}

x_long_sessions_main() {
  local days=2 all=0 j=0 out
  [ "${json:-0}" = 1 ] && j=1
  if [ "${1:-}" = limits ]; then
    shift; [ "${1:-}" != --json ] || j=1
    if [ "$j" = 1 ]; then ls_limits; return 0; fi
    echo "Limits ($(ls_limits_file); missing keys keep their default):"
    ls_limits | jq -r 'to_entries[] | "  \(.key): \(.value)"'
    return 0
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --today) days=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes a number of days, 1 to 999"; days="$2"; shift ;;
      --all) all=1 ;;
      --json) j=1 ;;
      -h|--help) echo "Usage: deploys long-sessions [--days 2] [--all] [--json] | limits [--json]"; return 0 ;;
      *) die_usage "Usage: deploys long-sessions [--days 2] [--all] [--json] | limits [--json]" ;;
    esac
    shift
  done
  out="$(cs_facts "$days" | ls_judge "$all")" || die "Could not read the Claude Code transcripts."
  if [ "$j" = 1 ]; then echo "$out"; return 0; fi
  if [ "$(jq '.sessions | length' <<<"$out")" = 0 ]; then echo "No Claude Code session of the last $days day$([ "$days" = 1 ] || echo s) is too long (limits: deploys long-sessions limits)."; return 0; fi
  jq -r '.sessions[] | "\(if .long then "⚠" else " " end) \(.session[0:8])  \(if .project == "" then "-" else .project end)  \(.model)  last \(.last)"
    + (if .long then "\n    \(.reasons | join(" · "))\n    → archive it and start a new session (one task = one session)" else "" end)' <<<"$out"
  echo
  echo "Only a hint: nothing was archived or ended."
}
