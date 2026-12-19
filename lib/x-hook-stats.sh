# shellcheck shell=bash
# lib/x-hook-stats.sh — `deploys hook-stats`: how often your Claude Code hooks (perf-gate, stale-guard and your own)
# blocked, held or waited, and how often a session asked you, from the lines they write.
#
#   deploys hook-stats [--days 7] [--hook <name>] [--json]
#   deploys hook-stats --setup        the lines to add to ~/.claude/settings.json and to a hook of your own
#
# The hooks write one line per decision into <config>/hook-events.jsonl through integrations/hooks/hook-log.sh
# (dc_hook_log <hook> <decision> <reason>): {at, hook, decision, session, folder, reason}. perf-gate.sh writes "blocked"
# (the Mac stayed overloaded, the command was not started) and "waited" (it held the command 5 s or more); hook-log.sh
# as a Notification hook writes "asked" (a session waited for your answer). Counted per hook and decision, per day,
# per folder, and the most frequent reasons. Reads only: no hook is changed. Sourced by deploys; uses CONFIG_DIR,
# die_usage, json, DEPLOYS_NOW (tests).
# x-command: hook-stats | how often your Claude Code hooks (perf-gate, stale-guard, your own) blocked, held or asked, from their log | deploys hook-stats [--days 7] [--hook <name>] [--json] | --setup

HOOKSTATS_USAGE="Usage: deploys hook-stats [--days 7] [--hook <name>] [--json] | --setup"

# hookstats_from <now> <days> <hook or "">: stdin is the log. Pure.
hookstats_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg h "$3" '
    def t: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    ($now - $days * 86400) as $from
    | [split("\n")[] | fromjson? | select(type == "object") | . + {t: t} | select(.t != null and .t >= $from and .t <= $now)
        | select($h == "" or .hook == $h) | .hook = (.hook // "?" | tostring) | .decision = (.decision // "?" | tostring)] as $e
    | {days: $days, hook: (if $h == "" then null else $h end), events: ($e | length),
       hooks: ($e | group_by(.hook) | map({hook: .[0].hook, events: length,
                 decisions: (group_by(.decision) | map({key: .[0].decision, value: length}) | from_entries),
                 sessions: (map(.session // "" | select(. != "")) | unique | length),
                 last: (map(.at) | max)}) | sort_by(-.events, .hook)),
       perDay: ($e | group_by(.t / 86400 | floor) | map({day: (.[0].t / 86400 | floor * 86400 | todate | .[0:10]), events: length,
                 blocked: map(select(.decision == "blocked")) | length, asked: map(select(.decision == "asked")) | length})),
       folders: ($e | map(select((.folder // "") != "")) | group_by(.folder) | map({folder: .[0].folder, events: length}) | sort_by(-.events) | .[0:5]),
       reasons: ($e | map(select((.reason // "") != "" and .decision != "passed")) | group_by([.hook, .reason])
                 | map({hook: .[0].hook, reason: .[0].reason, events: length}) | sort_by(-.events) | .[0:5])}'
}

hookstats_print() {
  jq -r '
    def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    if .events == 0 then "No hook decision in the last \(.days) days. Do your hooks write the log? deploys hook-stats --setup"
    else
      "Hook decisions, last \(.days) days: \(.events)",
      (.hooks[] | "  \(.hook): " + ([.decisions | to_entries[] | "\(.value) \(.key)"] | join(", ")) + " (\(.sessions | n("session")))"),
      (if (.reasons | length) > 0 then "", "Most frequent:", (.reasons[] | "  \(.events)×  \(.hook): \(.reason)") else empty end),
      (if (.folders | length) > 0 then "", "Folders: " + (.folders | map("\(.folder) \(.events)") | join(", ")) else empty end),
      "", "Per day: " + (.perDay | map("\(.day[5:]) \(.events)\(if .blocked > 0 then " (\(.blocked) blocked)" else "" end)") | join(", "))
    end' <<<"$1"
}

hookstats_setup() {
  local src="integrations/hooks/hook-log.sh"
  cat <<EOF
1. Copy $src to ~/.claude/hooks/hook-log.sh (from this checkout, or the app's Resources folder).
2. In a hook of your own, write a line when it decides (perf-gate.sh does it when hook-log.sh is next to it):
     . "\$HOME/.claude/hooks/hook-log.sh"
     dc_hook_log stale-guard blocked "branch far behind origin/main" "\$input"
3. For the sessions that wait for you (deploys approvals), add to ~/.claude/settings.json under "hooks":
EOF
  jq -n '{Notification: [{hooks: [{type: "command", command: "bash \"$HOME/.claude/hooks/hook-log.sh\"", timeout: 5}]}],
    UserPromptSubmit: [{hooks: [{type: "command", command: "bash \"$HOME/.claude/hooks/hook-log.sh\"", timeout: 5}]}],
    PreToolUse: [{hooks: [{type: "command", command: "bash \"$HOME/.claude/hooks/hook-log.sh\"", timeout: 5}]}],
    SessionEnd: [{hooks: [{type: "command", command: "bash \"$HOME/.claude/hooks/hook-log.sh\"", timeout: 5}]}]}'
  echo "Nothing was changed: the settings are yours to edit."
}

x_hook_stats_main() {
  local days=7 hook="" now f out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes 1 to 999"; days="$2"; shift ;;
      --hook) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]{1,40}$ ]] || die_usage "--hook takes a hook name"; hook="$2"; shift ;;
      --setup) hookstats_setup; return 0 ;;
      --json) json=1 ;;
      -h|--help) echo "$HOOKSTATS_USAGE"; return 0 ;;
      *) die_usage "Unknown option $1. $HOOKSTATS_USAGE" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  f="$CONFIG_DIR/hook-events.jsonl"
  out="$( { [ ! -s "$f" ] || cat "$f"; } | hookstats_from "$now" "$days" "$hook")" || out=""
  [ -n "$out" ] || die "Could not read $f."
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  hookstats_print "$out"
}
