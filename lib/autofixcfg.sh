# shellcheck shell=bash
# lib/autofixcfg.sh — the settings of `deploys autofix` without editing a file: how often its job runs and its caps.
#
#   deploys autofix schedule on [10m|30m|1h|...] | off | status [--json]   the launchd job (every 10 minutes by default)
#   deploys autofix limits [--json]                                        the caps in force and where each comes from
#   deploys autofix limits perProject|perDay <n>                           written to autofix-limits.json (0 = no cap)
#   deploys autofix persist on|off|status [--json]                         hand a build over again, as often as it takes,
#                                                                          while its session opened no fix PR in 90 minutes (off by default)
#
# The interval lives in autofix-schedule.json ({"minutes":10}), the caps in autofix-limits.json ({"perProject":2,"perDay":6});
# the environment variables DEPLOYS_AUTOFIX_PER_PROJECT and DEPLOYS_AUTOFIX_PER_DAY still win over the file (af_limit).
# Sourced by deploys; uses CONFIG_DIR, AUTOFIX_LABEL, job_on, job_off, af_scheduled, duration_s, atomic_write, die.

af_every_file() { echo "$CONFIG_DIR/autofix-schedule.json"; }
# af_every_minutes: the chosen interval, 10 without a file (or with one that does not say 5 to 1440).
af_every_minutes() {
  local m; m="$(jq -r '.minutes // empty' "$(af_every_file)" 2>/dev/null || true)"
  case "$m" in ''|*[!0-9]*) m=10 ;; esac
  { [ "$m" -ge 5 ] && [ "$m" -le 1440 ]; } || m=10
  echo "$m"
}
af_every_text() { local m="$1"; if [ $((m % 60)) = 0 ]; then echo "$((m / 60)) h"; else echo "$m minutes"; fi; }

# af_limits_json: {perProject, perDay, perProjectFromEnv, perDayFromEnv} as autofix counts them now.
af_limits_json() {
  jq -nc --argjson p "${AUTOFIX_PER_PROJECT:-2}" --argjson d "${AUTOFIX_PER_DAY:-6}" \
    --argjson pe "$([ -n "${DEPLOYS_AUTOFIX_PER_PROJECT:-}" ] && echo true || echo false)" \
    --argjson de "$([ -n "${DEPLOYS_AUTOFIX_PER_DAY:-}" ] && echo true || echo false)" \
    '{perProject:$p, perDay:$d, perProjectFromEnv:$pe, perDayFromEnv:$de}'
}

af_cfg_schedule() {  # af_cfg_schedule on [<interval>] | off | status [--json]
  local s m
  case "${1:-status}" in
    on)
      if [ -n "${2:-}" ]; then
        s="$(duration_s "$2" 2>/dev/null)" || die_usage "Usage: deploys autofix schedule on [10m|30m|1h|...] (5 minutes to 24 hours)"
        { [ "$s" -ge 300 ] && [ "$s" -le 86400 ]; } || die_usage "deploys autofix schedule on: 5m to 24h"
        jq -n --argjson m "$((s / 60))" '{minutes:$m}' | atomic_write "$(af_every_file)" || die "Could not write $(af_every_file)"
      fi
      m="$(af_every_minutes)"
      job_on "$AUTOFIX_LABEL" "$((m * 60))" DeployCenter-autofix autofix
      # Without launchd job_on only printed a cron line: nothing runs yet.
      if command -v launchctl >/dev/null 2>&1; then echo "Autofix runs every $(af_every_text "$m") (log: ~/Library/Logs/DeployCenter-autofix.log)."; fi ;;
    off) job_off "$AUTOFIX_LABEL"; echo "Autofix no longer runs by itself." ;;
    status)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then
        jq -nc --argjson on "$(af_scheduled && echo true || echo false)" --argjson m "$(af_every_minutes)" '{scheduled:$on, everyMinutes:$m}'
      elif af_scheduled; then echo "on, every $(af_every_text "$(af_every_minutes)")"; else echo off; fi ;;
    *) die_usage "Usage: deploys autofix schedule on [10m|30m|1h|...] | off | status [--json]" ;;
  esac
}

af_cfg_limits() {  # af_cfg_limits [--json] | perProject|perDay <n>
  local f; f="$CONFIG_DIR/autofix-limits.json"
  case "${1:-}" in
    ""|--json)
      if [ "${1:-}" = --json ] || [ "${json:-0}" = 1 ]; then af_limits_json
      else af_limits_json | jq -r 'def c($n): if $n == 0 then "no cap" else "\($n)" end;
        "per project and 24 h: \(c(.perProject))\(if .perProjectFromEnv then " (DEPLOYS_AUTOFIX_PER_PROJECT)" else "" end)",
        "per account and 24 h: \(c(.perDay))\(if .perDayFromEnv then " (DEPLOYS_AUTOFIX_PER_DAY)" else "" end)"'; fi ;;
    perProject|perDay)
      [[ "${2:-}" =~ ^[0-9]{1,4}$ ]] || die_usage "Usage: deploys autofix limits $1 <number, 0-9999 (0 = no cap)>"
      mkdir -p "$CONFIG_DIR"
      json_keep "$f"
      { [ -s "$f" ] && cat "$f" || echo '{}'; } \
        | jq --arg k "$1" --argjson v "$((10#$2))" '.[$k] = $v' | atomic_write "$f" || die "Could not write $f"
      echo "autofix: $1 is $((10#$2))$([ "$((10#$2))" = 0 ] && echo " (no cap)")."
      case "$1" in
        perProject) [ -z "${DEPLOYS_AUTOFIX_PER_PROJECT:-}" ] || echo "DEPLOYS_AUTOFIX_PER_PROJECT is set and wins over the file." ;;
        perDay) [ -z "${DEPLOYS_AUTOFIX_PER_DAY:-}" ] || echo "DEPLOYS_AUTOFIX_PER_DAY is set and wins over the file." ;;
      esac ;;
    *) die_usage "Usage: deploys autofix limits [--json] | limits perProject|perDay <n> (0 = no cap)" ;;
  esac
}

# Persist: autofix-persist.json ({"on":true}). Off without the file. A hand-over whose Claude session opened no fix PR
# within 90 minutes goes out again on the next run (the same as `--again`, by itself), until a PR is there or the build
# is green; a fix that fails to build is handed over too. Nothing is deployed by it.
af_persist_file() { echo "$CONFIG_DIR/autofix-persist.json"; }
af_persist_on() { [ -f "$(af_persist_file)" ] && jq -e '.on == true' "$(af_persist_file)" >/dev/null 2>&1; }
af_cfg_persist() {  # af_cfg_persist on|off|status [--json]
  case "${1:-status}" in
    on|off)
      mkdir -p "$CONFIG_DIR"
      jq -n --argjson on "$([ "$1" = on ] && echo true || echo false)" '{on:$on}' | atomic_write "$(af_persist_file)" || die "Could not write $(af_persist_file)"
      if [ "$1" = on ]; then echo "autofix: a build whose Claude session opened no fix PR in 90 minutes is handed over again, until it is green (persist on)."
        af_scheduled 2>/dev/null || echo "Note: autofix does not run by itself yet: deploys autofix schedule on"
      else echo "autofix: a hand-over without a fix PR is no longer repeated by itself (persist off; by hand: --again)."; fi ;;
    status)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then jq -nc --argjson on "$(af_persist_on && echo true || echo false)" '{on:$on, afterMinutes:90}'
      elif af_persist_on; then echo "on: handed over again after 90 minutes without a fix PR"; else echo off; fi ;;
    *) die_usage "Usage: deploys autofix persist on|off|status [--json]" ;;
  esac
}

# The line of a build log (stdin, masked) that names the real cause: an error, not the first warning. npm prints
# `npm warn ERESOLVE …` long before the `error TS6133 …` or `ESLint found too many warnings` that failed the build, and
# the closing "Command … exited with 1" says nothing. Scores: TS errors highest, then compiler and lint verdicts and ✖,
# then "Error:", then any "error", then "failed"; warnings never count. The first line with the best score wins.
af_errline() {
  awk 'function score(l,   s) {
      s = tolower(l)
      if (s ~ /^[ \t]*(npm )?warn(ing)?[ :!]/ || s ~ /(^|[^a-z])npm warn /) return 0
      if (l ~ /Command "[^"]*" exited with|exited with (code|status)? ?[0-9]|ELIFECYCLE|npm ERR! (code|errno|path|command|syscall|A complete log|This is probably|Failed at)|Error: Command failed|lifecycle script|Build failed because of webpack errors|^[ \t]*Error: Process completed with exit code/) return 1
      if (l ~ /error TS[0-9]+|[^A-Za-z]TS[0-9][0-9][0-9][0-9]:/) return 6
      if (l ~ /ESLint found too many (warnings|errors)|Failed to compile|Type error:|SyntaxError|TypeError|ReferenceError|Module not found|Cannot find module|✖/) return 5
      if (l ~ /Error:/) return 4
      if (s ~ /(^|[^a-z])(error|err!)([^a-z]|$)/) return 3
      if (s ~ /(^|[^a-z])failed([^a-z]|$)/) return 2
      return 0 }
    /^```$/ { next }
    { n = score($0); if (n > best) { best = n; line = $0 } }
    END { if (line != "") { gsub(/^[ \t]+|[ \t]+$/, "", line); print substr(line, 1, 200) } }'
}

# af_clock <epoch>: the local time of a hand-over (HH:MM, or the date too when not today).
af_clock() {
  local t="${1:-0}"
  if [ "$(date -r "$t" +%F 2>/dev/null || date -d "@$t" +%F 2>/dev/null)" = "$(date +%F)" ]; then date -r "$t" +%H:%M 2>/dev/null || date -d "@$t" +%H:%M
  else date -r "$t" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$t" '+%Y-%m-%d %H:%M'; fi
}
# af_again_hint <prev> <at> <now> <again>: when --again can hand the same failed build over once more (90 minutes on).
af_again_hint() {
  [ "$1" = fired ] || return 0
  local left=$(( $2 + 5400 - $3 ))
  if [ "$left" -gt 0 ]; then echo " --again works 90 minutes after the hand-over: in $(( (left + 59) / 60 )) min, from $(af_clock $(( $2 + 5400 )))."
  elif [ -z "$4" ]; then echo " After 90 minutes without a fix PR: --again"; fi
}
