# shellcheck shell=bash disable=SC2034  # failskip, list and the like are read by deploys
# lib/schedule.sh - `deploys schedule daily|off|status` and the nightly-batch filters of deploy-changed and plan
# (--skip-failed, --between). Sourced by deploys; uses job_on, job_off, job_plist, job_missing, die, json and the
# AUTOFIX_* rules and PREVIEW_ROWS from there.

# The list of deploy-changed and plan: a project whose newest build failed at the very commit that would go out now
# (nothing new since), or whose branch head is a commit that failed before (lib/shafail.sh), is left out, so a broken
# commit is not built again by itself. A newer commit (a fix) still goes; --force "why" builds it anyway.
# The same for a head that a rollback took off production (rolled-back.json, lib/shafail.sh).
# --skip-failed ("all") also leaves out a failed build whose commit is not known.
# The left-out rows go to $failskip (PREVIEW_ROWS, action "would-skip").
failskip="[]"
skip_failed() {  # skip_failed [all]
  ! declare -F af_rule >/dev/null || af_rule
  local fs='{}' known='false' f; ! declare -F shafail_load >/dev/null || fs="$(shafail_load)"
  [ "${1:-}" != all ] || known='((.latestSha // null) == null)'
  f="(($AUTOFIX_FAILED or $AUTOFIX_REPORT_ONLY) and ($known or (.latestSha != null and .latestSha == .headSha)))"
  local hit='false' back='false' rb='{}'
  if declare -F shafail_skip_jq >/dev/null; then hit="$(shafail_skip_jq)"; rb="$(SHAFAIL_FILE="$(rolledback_file)" shafail_load)"; back="(\$rb as \$fs | $hit)"; fi
  # A hook's failed build whose commit was never read (buildFailed, no sha): nothing could be remembered, so it is held here.
  f="($f or $hit or $back or (.buildFailed == true and (.latestSha // null) == null))"
  failskip="$(echo "$list" | jq -c --argjson fs "$fs" --argjson rb "$rb" "[.[] | select($f)] | map(.latestSha // null) as \$ls | map(.headSha // null) as \$hs | map($hit) as \$hit | map($back) as \$back | ($PREVIEW_ROWS)"' | [to_entries[] | .key as $k
      | .value + {action:"would-skip", reason:(if $back[$k] then "\($hs[$k][0:7]) was rolled back; a new commit, or deploying it on its own, starts it"
                                               elif $ls[$k] and $ls[$k] == $hs[$k] then "its last build failed at \($ls[$k][0:7]) and nothing is new since"
                                               elif $hit[$k] then "its build of \($hs[$k][0:7]) failed before; a new commit or --force \"why\" builds it"
                                               else "its last build failed and its commit is not known" end)}]')"
  list="$(echo "$list" | jq -c --argjson fs "$fs" --argjson rb "$rb" "[.[] | select($f | not)]")"
}

# --between HH:MM-HH:MM: is the local time now inside it? (17:00-02:00 goes over midnight; the end is not inside.)
# For the scheduled job: launchd starts a missed run when the Mac wakes, and that must not deploy at 09:00.
between_ok() {  # between_ok <HH:MM-HH:MM> [<HHMM now>]
  local a="${1%-*}" b="${1#*-}" now="${2:-$(date +%H%M)}"
  a="${a/:/}"; b="${b/:/}"; a=$((10#$a)); b=$((10#$b)); now=$((10#$now))
  if [ "$a" -le "$b" ]; then [ "$now" -ge "$a" ] && [ "$now" -lt "$b" ]
  else [ "$now" -ge "$a" ] || [ "$now" -lt "$b" ]; fi
}
between_valid() {  # between_valid <text>: HH:MM-HH:MM with real times and two different ends
  [[ "${1:-}" =~ ^([0-2][0-9]):([0-5][0-9])-([0-2][0-9]):([0-5][0-9])$ ]] || return 1
  [ "$((10#${BASH_REMATCH[1]}))" -le 23 ] && [ "$((10#${BASH_REMATCH[3]}))" -le 23 ] && [ "${1%-*}" != "${1#*-}" ]
}

# --- skip-next: the daily deploy leaves out chosen days without being turned off (schedule-skip.json) ---
sched_skip_file() { echo "$CONFIG_DIR/schedule-skip.json"; }
# sched_skip_load: the skipped dates from today on (older ones count as nothing).
sched_skip_load() {
  local today; today="$(now_parts)"; today="${today##* }"
  jq -c --arg t "$today" '[(.dates // [])[] | strings | select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") and . >= $t)] | unique' "$(sched_skip_file)" 2>/dev/null || echo '[]'
}
# sched_run_dates <schedule.json> <n>: the dates of the next n runs of the daily deploy (local time): today when its time
# is still to come, else from tomorrow; with weekdays only Monday to Friday.
sched_run_dates() {
  local f="$1" n="$2" now jobs
  # The unnamed daily deploy and every named one: a skipped day holds them all.
  jobs="$(jq -c '[.daily, ((.named // {}) | .[])] | map(select(type == "object" and (.at // "") != "") | {at, weekdays: (.weekdays // false)})' "$f" 2>/dev/null)" || return 1
  [ -n "$jobs" ] && [ "$jobs" != "[]" ] || return 1
  now="$(now_parts)"
  jq -nr --arg date "${now##* }" --arg time "$(echo "$now" | cut -d' ' -f2)" --argjson jobs "$jobs" --argjson n "$n" '
    (($date + "T12:00:00Z") | fromdateiso8601) as $noon
    | [range(0; 3 * $n + 7) | ($noon + . * 86400) | {d: strftime("%Y-%m-%d"), w: strftime("%u")}] as $days
    | [$jobs[] as $j | $days | map(select(.d != $date or $time < $j.at)) | map(select(($j.weekdays | not) or (.w | tonumber) <= 5)) | .[0:$n][] | .d]
    | unique | .[0:$n][]'
}
# sched_skip_now <the words of deploy-changed>: in a run the daily job started (launchd names it, the cron line sets
# DEPLOYS_LOG_ROTATE), with --yes, on a skipped day: says so, journals it, and ends the run without an error.
sched_skip_now() {
  local a yes="" today
  for a in "$@"; do [ "$a" != --yes ] || yes=1; done
  [ -n "$yes" ] || return 0
  case "${XPC_SERVICE_NAME:-}" in app.deploycenter.daily|app.deploycenter.daily.*|app.deploycenter.every) ;; app.deploycenter.*) return 0 ;; *) [ -n "${DEPLOYS_LOG_ROTATE:-}" ] || return 0 ;; esac
  today="$(now_parts)"; today="${today##* }"
  # Unreadable days are not "no days": the run starts nothing, as with a half written rules.json.
  [ ! -s "$(sched_skip_file)" ] || jq -e 'type == "object"' "$(sched_skip_file)" >/dev/null 2>&1 \
    || die "$(sched_skip_file) could not be read, so today may be a day to skip. Nothing was started (deploys schedule skip-clear)."
  sched_skip_load | jq -e --arg t "$today" 'index($t)' >/dev/null || return 0
  echo "The scheduled deploy skips today ($today): deploys schedule skip. Nothing was started."
  journal_add cli deploy-changed skipped "The daily deploy skipped $today (schedule skip-next)" 2>/dev/null || true
  exit 0
}

# --- every: deploy-changed --yes every 15 minutes, half hour, hour ... (off until turned on; the person decides) ---
EVERY_LABEL="app.deploycenter.every"
sched_every_file() { echo "$CONFIG_DIR/schedule-every.json"; }
# sched_every_status: {minutes, args, scheduled, pathMissing} of the interval deploy; minutes null when it is off.
sched_every_status() {
  local on=false f; f="$(sched_every_file)"
  [ -f "$(job_plist "$EVERY_LABEL")" ] && command -v launchctl >/dev/null 2>&1 && launchctl print "gui/$(id -u)/$EVERY_LABEL" >/dev/null 2>&1 && on=true
  jq -c --argjson on "$on" --arg miss "$(job_missing "$EVERY_LABEL")" '{minutes:(.minutes // null), args:(.args // []), scheduled:$on,
      pathMissing:($miss | split(" ") | map(select(. != "")))}' "$f" 2>/dev/null \
    || echo '{"minutes":null,"args":[],"scheduled":false,"pathMissing":[]}'
}
# sched_last <launchd label> <log name>: {lastExit, log, logAt, logTail} of a scheduled job (IDEEN-11 #491): the exit code
# launchd keeps of the last run, the job's log, when it was last written and its last three lines. null where unknown.
sched_last() {
  local ex="" f="" at="" tail=""
  if command -v launchctl >/dev/null 2>&1; then
    ex="$(launchctl print "gui/$(id -u)/$1" 2>/dev/null | sed -n 's/^[[:space:]]*last exit code = \([0-9-][0-9]*\).*/\1/p' | head -n 1)"
  fi
  for f in "$HOME/Library/Logs/$2.log" "$HOME/.local/state/deploys-$2.log" ""; do [ -z "$f" ] || [ ! -f "$f" ] || break; done
  if [ -n "$f" ]; then at="$(mtime "$f" 2>/dev/null)" || at=""; tail="$(tail -n 3 "$f" 2>/dev/null | cut -c1-200)"; fi
  jq -nc --arg ex "$ex" --arg f "$f" --arg at "$at" --arg t "$tail" '{lastExit:(if $ex == "" then null else ($ex | tonumber? // null) end),
    log:(if $f == "" then null else $f end), logAt:(if $at == "" then null else ($at | tonumber? // null) end),
    logTail:(if $t == "" then [] else ($t | split("\n")) end)}'
}
sched_last_text() {  # <the JSON of sched_last>: one line, or nothing when the job never ran
  jq -r 'select(.logAt != null or .lastExit != null) | "  last run: \(if .logAt then (.logAt | strflocaltime("%Y-%m-%d %H:%M")) else "?" end)\(if .lastExit != null then ", exit \(.lastExit)" else "" end)\(if .log then " (log: \(.log))" else "" end)", (.logTail[] | "    " + .)' <<<"$1"
}
sched_every_text() {  # <the JSON of sched_every_status>
  jq -r 'if .minutes == null then "off"
    else "every \(if .minutes % 60 == 0 then "\(.minutes / 60) h" else "\(.minutes) min" end)\(if (.args | length) > 0 then " (\(.args | join(" ")))" else "" end): \(if .scheduled then "on" else "set, but launchd has no job (deploys schedule every again)" end)" end' <<<"$1"
}
# sched_every <15m|30m|1h|...> [deploy-changed options] | off | status [--json]
sched_every() {
  local u="Usage: deploys schedule every <15m|30m|1h|2h|...> [--skip-failed] [--when-green] [--by-rules] [--strict] [--only <p>]... [--exclude <p>]... [--platform <p>] [--max <n>] [--between 03:00-05:00] [--wait 30m] [--wait-for-window 3h] | every off | every status [--json]"
  local s extra=() a
  case "${1:-status}" in
    off) job_off "$EVERY_LABEL"; rm -f "$(sched_every_file)"; echo "The interval deploy no longer runs by itself."; return 0 ;;
    status)
      [ "${2:-}" != --json ] || json=1
      if [ "${json:-0}" = 1 ]; then sched_every_status; else sched_every_text "$(sched_every_status)"; fi; return 0 ;;
  esac
  s="$(duration_s "$1" 2>/dev/null)" || die "$u"
  # At least 15 minutes (a build takes minutes; launchd does not start the job twice), at most a day (that is schedule daily).
  [ "$s" -ge 900 ] && [ "$s" -le 86400 ] || die "deploys schedule every: 15m to 24h (for once a day at a set time: deploys schedule daily HH:MM)"
  shift
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --when-green|--by-rules|--strict|--skip-failed|--only-green-risk) extra+=("$a") ;;
      --between) between_valid "${2:-}" || die_usage "--between takes two local times like 03:00-05:00"; extra+=("$a" "$2"); shift ;;
      --only|--exclude) [ -n "${2:-}" ] || die_usage "$a takes a project name"; safe_name "$2"; extra+=("$a" "$2"); shift ;;
      --platform) [ -n "${2:-}" ] || die_usage "--platform takes a platform"; is_provider "$2" || die_usage "--platform: \"$2\" is not a platform here"; extra+=("$a" "$2"); shift ;;
      --max) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--max takes a number of projects, 1 or more" ;; esac; extra+=("$a" "$2"); shift ;;
      --wait|--wait-for-window) duration_s "${2:-}" >/dev/null 2>&1 || die_usage "$a takes a time like 30m, 90s or 3h"; extra+=("$a" "$2"); shift ;;
      *) die "$u" ;;
    esac
    shift
  done
  require_write "schedule every"
  # One automatic deploy at a time: the interval one replaces the daily one. The skipped days (schedule-skip.json) stay:
  # sched_skip_now holds the interval job back on them too.
  job_on "$EVERY_LABEL" "$s" DeployCenter-every deploy-changed --yes ${extra[@]+"${extra[@]}"}
  if [ -f "$CONFIG_DIR/schedule.json" ]; then sched_named_all_off; job_off "app.deploycenter.daily" >/dev/null; rm -f "$CONFIG_DIR/schedule.json"; echo "The daily deploy is off; the interval one replaces it."; fi
  jq -n --argjson m "$((s / 60))" --args '{minutes:$m, args:$ARGS.positional}' -- ${extra[@]+"${extra[@]}"} | atomic_write "$(sched_every_file)" || die "Could not write $(sched_every_file)"
  command -v launchctl >/dev/null 2>&1 && echo "deploy-changed --yes${extra[*]:+ ${extra[*]}} runs every $([ $((s % 3600)) = 0 ] && echo "$((s / 3600)) h" || echo "$((s / 60)) min") (log: ~/Library/Logs/DeployCenter-every.log). Off: deploys schedule every off"
  return 0
}

# Named daily deploys (`schedule daily --name`): more than one time of day, each with its own options. Kept in
# schedule.json under "named", one launchd job app.deploycenter.daily.<name> each.
sched_named() {
  local f="$CONFIG_DIR/schedule.json"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -ce '.named // {} | objects' "$f" 2>/dev/null || die "$f could not be read (not JSON): fix it or remove it, then set the times again"
}
sched_named_save() {  # sched_named_save <named JSON>: the unnamed daily stays as it is
  local f="$CONFIG_DIR/schedule.json" old=""
  [ ! -s "$f" ] || old="$(jq -ce 'objects' "$f" 2>/dev/null)" || die "$f could not be read (not JSON): nothing was changed"
  [ -n "$old" ] || old='{}'
  jq -n --argjson o "$old" --argjson n "$1" '$o + {named:$n} | if .named == {} then del(.named) else . end' | atomic_write "$f" || die "Could not write $f"
  [ "$(jq 'length' "$f")" != 0 ] || rm -f "$f"
}
sched_every_off() {
  [ -f "$(sched_every_file)" ] || return 0
  job_off "$EVERY_LABEL" >/dev/null; rm -f "$(sched_every_file)"; echo "The interval deploy is off; the daily one replaces it."
}
sched_named_on() {  # sched_named_on <name> <HH:MM> <weekdays: 1 or empty> [<deploy-changed options>…]
  local n="$1" at="$2" wkd="$3" entry; shift 3
  JOB_WEEKDAYS="$wkd" job_on "app.deploycenter.daily.$n" "@$at" "DeployCenter-daily-$n" deploy-changed --yes "$@"
  entry="$(jq -n --arg at "$at" --argjson wd "$([ -n "$wkd" ] && echo true || echo false)" --args '{at:$at, args:$ARGS.positional} + (if $wd then {weekdays:true} else {} end)' -- "$@")"
  sched_named_save "$(jq -c --arg n "$n" --argjson e "$entry" '.[$n] = $e' <<<"$(sched_named)")"
  ! command -v launchctl >/dev/null 2>&1 || echo "\"$n\": deploy-changed --yes${*:+ $*} runs every $([ -n "$wkd" ] && echo "weekday" || echo day) at $at. Off: deploys schedule off --name $n"
}
sched_named_off() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] || die "Usage: deploys schedule off --name <name>"
  jq -e --arg n "$1" 'has($n)' <<<"$(sched_named)" >/dev/null || die "No daily deploy named \"$1\" (deploys schedule status)."
  job_off "app.deploycenter.daily.$1"
  sched_named_save "$(jq -c --arg n "$1" 'del(.[$n])' <<<"$(sched_named)")"
  echo "The daily deploy \"$1\" is off."
}
sched_named_all_off() {
  local n
  for n in $(jq -r 'keys[]' <<<"$(sched_named)"); do
    [[ "$n" =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
    job_off "app.deploycenter.daily.$n" >/dev/null
  done
}

# The log a scheduled deploy-changed writes to: every, daily or daily-<name>.
sched_log_name() {
  case "${XPC_SERVICE_NAME:-}" in
    app.deploycenter.every) echo DeployCenter-every ;;
    app.deploycenter.daily.*) echo "DeployCenter-daily-${XPC_SERVICE_NAME#app.deploycenter.daily.}" ;;
    *) echo DeployCenter-daily ;;
  esac
}

# schedule_main <the words of the command line>: FEA-068, the daily deploy as a launchd job (or the cron line).
schedule_main() {
  # FEA-068: the daily deploy as a launchd job (or the cron line): deploy-changed --yes at a time.
  sf="$CONFIG_DIR/schedule.json"; DAILY_LABEL="app.deploycenter.daily"
  case "${2:-}" in
    daily)
      at="09:00"; extra=(); wkd=""; sname=""; sd_usage="Usage: deploys schedule daily [HH:MM] [--name <name>] [--weekdays] [--when-green [--wait 30m]] [--by-rules] [--strict] [--only <p>]... [--exclude <p>]... [--platform <p>] [--max <n>] [--skip-failed] [--between 03:00-05:00] [--wait-for-window 3h]"
      set -- "${@:3}"
      while [ $# -gt 0 ]; do
        a="$1"
        case "$a" in
          [0-2][0-9]:[0-5][0-9]) [ "$((10#${a%%:*}))" -le 23 ] || die "The time is HH:MM, 00:00 to 23:59."; at="$a" ;;
          --weekdays) wkd=1 ;;
          --name) [[ "${2:-}" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] || die_usage "--name takes a short name: small letters, digits and -"; sname="$2"; shift ;;
          --when-green|--by-rules|--strict|--skip-failed) extra+=("$a") ;;
          --between) between_valid "${2:-}" || die_usage "--between takes two local times like 03:00-05:00"; extra+=("$a" "$2"); shift ;;
          # The options of deploy-changed that take a value, checked the way it checks them.
          --only|--exclude) [ -n "${2:-}" ] || die_usage "$a takes a project name"; safe_name "$2"; extra+=("$a" "$2"); shift ;;
          --platform) [ -n "${2:-}" ] || die_usage "--platform takes a platform"; is_provider "$2" || die_usage "--platform: \"$2\" is not a platform here"; extra+=("$a" "$2"); shift ;;
          --max) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--max takes a number of projects, 1 or more" ;; esac; extra+=("$a" "$2"); shift ;;
          --wait|--wait-for-window) duration_s "${2:-}" >/dev/null 2>&1 || die_usage "$a takes a time like 30m, 90s or 3h"; extra+=("$a" "$2"); shift ;;
          *) die "$sd_usage" ;;
        esac
        shift
      done
      require_write "schedule daily"
      # A damaged schedule.json ends here, before any job changes, never rewritten as if it were empty.
      local named; named="$(sched_named)"
      # One automatic deploy at a time: a daily one (named or not) replaces the interval one.
      # --name: one more daily deploy next to the others, with its own time and options.
      # The interval job goes only after the daily one is there (job_on ends the command when it fails): never neither.
      if [ -n "$sname" ]; then sched_named_on "$sname" "$at" "$wkd" ${extra[@]+"${extra[@]}"}; sched_every_off; return; fi
      JOB_WEEKDAYS="$wkd" job_on "$DAILY_LABEL" "@$at" DeployCenter-daily deploy-changed --yes ${extra[@]+"${extra[@]}"}
      jq -n --arg at "$at" --argjson wd "$([ -n "$wkd" ] && echo true || echo false)" --argjson named "$named" --args '{daily:({at:$at, args:$ARGS.positional} + (if $wd then {weekdays:true} else {} end))} + (if $named == {} then {} else {named:$named} end)' -- ${extra[@]+"${extra[@]}"} | atomic_write "$sf" || die "Could not write $sf"
      sched_every_off
      ! command -v launchctl >/dev/null 2>&1 || echo "deploy-changed --yes${extra[*]:+ ${extra[*]}} runs every $([ -n "$wkd" ] && echo "weekday (Monday to Friday)" || echo day) at $at (log: ~/Library/Logs/DeployCenter-daily.log)." ;;
    every) sched_every "${@:3}" ;;
    off)
      if [ "${3:-}" = --name ]; then sched_named_off "${4:-}"; return; fi
      [ -z "${3:-}" ] || die "Usage: deploys schedule off [--name <name>]"
      sched_named_all_off
      job_off "$DAILY_LABEL"; rm -f "$sf" "$(sched_skip_file)"
      # Off is off: the interval deploy goes too, so one word stops every automatic deploy of this command.
      if [ -f "$(sched_every_file)" ] || [ -f "$(job_plist "$EVERY_LABEL")" ]; then job_off "$EVERY_LABEL" >/dev/null; rm -f "$(sched_every_file)"; fi
      echo "The scheduled deploy no longer runs by itself (daily and interval)." ;;
    skip-next)
      # skip-next [--days N]: the next N runs (1 by default) start nothing; the job stays.
      local n=1 dates
      case "${3:-}" in "") ;; --days) case "${4:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of runs, 1 to 31" ;; esac; n="$4" ;; *) die "Usage: deploys schedule skip-next [--days N] | skip-clear" ;; esac
      [ "$n" -le 31 ] || die_usage "--days takes a number of runs, 1 to 31"
      if [ -f "$sf" ]; then dates="$(sched_run_dates "$sf" "$n")" || die "$sf could not be read"
      elif [ -f "$(sched_every_file)" ]; then
        # Interval only: it runs every day, so the next n days from today are the ones to skip.
        dates="$(jq -nr --arg d "$(now_parts | awk '{print $NF}')" --argjson n "$n" '($d + "T12:00:00Z" | fromdateiso8601) as $t | range(0; $n) | ($t + . * 86400) | strftime("%Y-%m-%d")')" || die "Could not work out the days"
      else die "No automatic deploy is on: there is nothing to skip (deploys schedule daily, or every)"; fi
      require_write "schedule skip-next"
      json_keep "$(sched_skip_file)"
      jq -n --argjson old "$(sched_skip_load)" --arg new "$dates" '{dates:(($old + ($new | split("\n") | map(select(. != "")))) | unique)}' | atomic_write "$(sched_skip_file)" || die "Could not write $(sched_skip_file)"
      echo "The daily deploy skips $(printf '%s' "$dates" | paste -sd ',' - | sed 's/,/, /g'). The job stays on; undo: deploys schedule skip-clear" ;;
    skip)
      # skip <YYYY-MM-DD>... [--undo]: fixed days (a holiday in three weeks) start nothing; the job stays (IDEEN-21-cli-b #4).
      local a undo="" want="" today bad=""
      for a in "${@:3}"; do case "$a" in --undo) undo=1 ;; *) want="$want$a"$'\n' ;; esac; done
      [ -n "$want" ] || die "Usage: deploys schedule skip <YYYY-MM-DD>... [--undo]"
      today="$(now_parts)"; today="${today##* }"
      bad="$(printf '%s' "$want" | jq -Rr --arg t "$today" 'select(length > 0) | . as $d
        | if (test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") | not) or ((((. + "T12:00:00Z") | fromdateiso8601?) // 0 | strftime("%Y-%m-%d")) != $d) then "\($d) is no date (YYYY-MM-DD)"
          elif $d < $t then "\($d) is over" else empty end' | head -n 1)"
      [ -z "$bad" ] || die "$bad"
      require_write "schedule skip"
      json_keep "$(sched_skip_file)"
      if [ -n "$undo" ]; then
        jq -n --argjson old "$(sched_skip_load)" --arg w "$want" '{dates:($old - ($w | split("\n") | map(select(. != ""))))}' | atomic_write "$(sched_skip_file)" || die "Could not write $(sched_skip_file)"
        echo "Not skipped any more: $(printf '%s' "$want" | paste -sd ',' - | sed 's/,/, /g')."
      else
        jq -n --argjson old "$(sched_skip_load)" --arg w "$want" '{dates:(($old + ($w | split("\n") | map(select(. != "")))) | unique)}' | atomic_write "$(sched_skip_file)" || die "Could not write $(sched_skip_file)"
        echo "The daily deploy skips $(printf '%s' "$want" | paste -sd ',' - | sed 's/,/, /g')$([ -f "$sf" ] || echo ' once it is on (deploys schedule daily)'). Undo: deploys schedule skip <date> --undo"
        [ ! -f "$(sched_every_file)" ] || echo "Note: the interval deploy (deploys schedule every) skips these days too."
      fi ;;
    skip-clear) rm -f "$(sched_skip_file)"; echo "No day is skipped." ;;
    ""|status)
      on=false; [ -f "$(job_plist "$DAILY_LABEL")" ] && command -v launchctl >/dev/null 2>&1 && launchctl print "gui/$(id -u)/$DAILY_LABEL" >/dev/null 2>&1 && on=true
      st="$(jq -c --argjson on "$on" --arg miss "$(job_missing "$DAILY_LABEL")" --argjson sk "$(sched_skip_load)" '.daily + {scheduled:$on, pathMissing:($miss | split(" ") | map(select(. != ""))), skipped:$sk}' "$sf" 2>/dev/null \
        || echo '{"at":null,"args":[],"scheduled":false,"pathMissing":[],"skipped":[]}')"
      local named; named="$(sched_named)"
      st="$(jq -c --argjson e "$(sched_every_status)" --argjson n "$named" --argjson ld "$(sched_last "$DAILY_LABEL" DeployCenter-daily)" \
        --argjson le "$(sched_last "$EVERY_LABEL" DeployCenter-every)" '. + {every:($e + {last:$le}), named:$n, last:$ld}' <<<"$st")"
      if [ "${json:-0}" = 1 ]; then echo "$st"
      elif [ "$(jq -r '.every.scheduled // false' <<<"$st")" = true ] || [ "$(jq -r '.every.minutes // empty' <<<"$st")" != "" ]; then sched_every_text "$(jq -c .every <<<"$st")"; sched_last_text "$(jq -c .every.last <<<"$st")"
        jq -r '.named // {} | to_entries[] | "daily \"\(.key)\" at \(.value.at)\(if (.value.args | length) > 0 then " (\(.value.args | join(" ")))" else "" end)"' <<<"$st"
      else echo "$st" | jq -r 'if .at then "daily at \(.at)\(if (.args | length) > 0 then " (\(.args | join(" ")))" else "" end): \(if .scheduled then "on" else "set, but launchd has no job (deploys schedule daily again)" end)\(if (.skipped | length) > 0 then "; skips \(.skipped | join(", "))" else "" end)" else "off" end'
        [ "$(jq -r '.at // empty' <<<"$st")" = "" ] || sched_last_text "$(jq -c .last <<<"$st")"
        jq -r '.named // {} | to_entries[] | "daily \"\(.key)\" at \(.value.at)\(if (.value.args | length) > 0 then " (\(.value.args | join(" ")))" else "" end)"' <<<"$st"; fi ;;
    *) die "Usage: deploys schedule daily [HH:MM] [--when-green] [--by-rules] [--strict] | every <15m|30m|1h> [--skip-failed] | every off | off | status [--json] | skip-next [--days N] | skip <YYYY-MM-DD>... [--undo] | skip-clear" ;;
  esac
}
