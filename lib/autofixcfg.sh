# shellcheck shell=bash
# lib/autofixcfg.sh — the settings of `deploys autofix` without editing a file: how often its job runs and its caps.
#
#   deploys autofix schedule on [10m|30m|1h|...] | off | status [--json]   the launchd job (every 10 minutes by default)
#   deploys autofix limits [--json]                                        the caps in force and where each comes from
#   deploys autofix limits perProject|perDay <n>                           written to autofix-limits.json (0 = no cap)
#   deploys autofix persist on|off|status [--json]                         hand a build over again, as often as it takes,
#                                                                          while its session opened no fix PR in 90 minutes (always on: on|off is accepted, the setting is not read)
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
        s="$(duration_s "$2" 2>/dev/null)" || die "Usage: deploys autofix schedule on [10m|30m|1h|...] (5 minutes to 24 hours)"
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
    *) die "Usage: deploys autofix schedule on [10m|30m|1h|...] | off | status [--json]" ;;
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
      [[ "${2:-}" =~ ^[0-9]{1,4}$ ]] || die "Usage: deploys autofix limits $1 <number, 0-9999 (0 = no cap)>"
      mkdir -p "$CONFIG_DIR"
      json_keep "$f"
      { [ -s "$f" ] && cat "$f" || echo '{}'; } \
        | jq --arg k "$1" --argjson v "$((10#$2))" '.[$k] = $v' | atomic_write "$f" || die "Could not write $f"
      echo "autofix: $1 is $((10#$2))$([ "$((10#$2))" = 0 ] && echo " (no cap)")."
      case "$1" in
        perProject) [ -z "${DEPLOYS_AUTOFIX_PER_PROJECT:-}" ] || echo "DEPLOYS_AUTOFIX_PER_PROJECT is set and wins over the file." ;;
        perDay) [ -z "${DEPLOYS_AUTOFIX_PER_DAY:-}" ] || echo "DEPLOYS_AUTOFIX_PER_DAY is set and wins over the file." ;;
      esac ;;
    *) die "Usage: deploys autofix limits [--json] | limits perProject|perDay <n> (0 = no cap)" ;;
  esac
}

# "Until it is green" is how autofix works: a hand-over without a fix PR goes out again while the build is
# red. `autofix dismiss` is the stop. (The command is kept so older apps and scripts get an answer.)
af_persist_on() { true; }
af_cfg_persist() {  # af_cfg_persist status [--json]
  case "${1:-}" in off) echo "persist is always on and cannot be turned off. To stop the cancelling of long builds: deploys autofix hang off" >&2; return 1 ;; esac
  if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then echo '{"on":true,"afterMinutes":90}'
  else echo "on: always (a project is left alone with: deploys autofix dismiss <platform> <project>)"; fi
}

# The cancelling of hanging builds (lib/autofixhang.sh) has its own switch, on unless turned off: a build started by hand
# with an empty cache can run longer than 3x the median and is cancelled otherwise. File autofix-hang.json {"on":false}.
af_hang_file_cfg() { echo "$CONFIG_DIR/autofix-hang.json"; }
af_hang_on() { [ "$(jq -r 'if .on == false then "false" else "true" end' "$(af_hang_file_cfg)" 2>/dev/null)" != false ]; }
af_cfg_hang() {  # af_cfg_hang on|off|status [--json]
  case "${1:-status}" in
    on|off) printf '{"on":%s}\n' "$([ "$1" = on ] && echo true || echo false)" | atomic_write "$(af_hang_file_cfg)" || die "Could not write $(af_hang_file_cfg)"
      echo "Autofix hang cancelling: $1" ;;
    status) if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then printf '{"on":%s}\n' "$(af_hang_on && echo true || echo false)"
      else echo "$(af_hang_on && echo on || echo off) (builds running over 3x the median, at least 10 min, are cancelled when on; deploys autofix hang on|off)"; fi ;;
    *) die_usage "deploys autofix hang on|off|status" ;;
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

# ---- Until the build is green ----
# A red streak is every hand-over of a project since its newest deploy was last seen live. From the second
# one on the session is told to bisect. `autofix dismiss` stops a project by hand until it is green again;
# that lives in its own file, so a running autofix (which holds the state) cannot write over it.
af_stop_file() { echo "$CONFIG_DIR/autofix-stopped.json"; }
af_stopped() { af_never "$1" "$2" && return 0; [ -f "$(af_stop_file)" ] && jq -e --arg k "$1/$2" 'has($k)' "$(af_stop_file)" >/dev/null 2>&1; }  # <platform> <project>
af_stop_edit() {  # <jq filter> <jq args…>
  local f cur="{}"; f="$(af_stop_file)"; mkdir -p "$CONFIG_DIR"
  # A file that cannot be read is not "no stops": writing only the new entry over it would free every stopped project.
  [ ! -s "$f" ] || cur="$(jq -c 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" \
    || { echo "autofix: $f cannot be read (not valid JSON); fix or remove it, nothing was changed." >&2; return 1; }
  jq -c "${@:2}" "$1" <<<"$cur" | atomic_write "$f"
}
af_cfg_dismiss() {  # af_cfg_dismiss <platform> <project>
  [ -n "${1:-}" ] && [ -n "${2:-}" ] || die "Usage: deploys autofix dismiss <platform> <project>"
  af_stop_edit '.[$k] = $t' --arg k "$1/$2" --argjson t "$(date +%s)" || die "Could not write $(af_stop_file)"
  echo "autofix: $2 is left to you until its build is green again (by hand: deploys autofix --only $1 $2)."
}

# `autofix never`: a project that is never handed over automatically (a production project with customer data, say).
# Unlike dismiss it stays when the build is green again; only `never remove` lifts it. `--only` still hands it over by hand.
af_never_file() { echo "$CONFIG_DIR/autofix-never.json"; }
af_never() { [ -s "$(af_never_file)" ] && jq -e --arg k "$1/$2" 'type == "object" and has($k)' "$(af_never_file)" >/dev/null 2>&1; }  # <platform> <project>
af_cfg_never() {  # af_cfg_never add <platform> <project> | remove <platform> <project> | list [--json]
  local f cur="{}"; f="$(af_never_file)"
  [ ! -s "$f" ] || cur="$(jq -c 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" \
    || die "$f cannot be read (not valid JSON); fix or remove it, nothing was changed."
  case "${1:-list}" in
    add|remove)
      [ -n "${2:-}" ] && [ -n "${3:-}" ] || die "Usage: deploys autofix never add|remove <platform> <project> | list [--json]"
      mkdir -p "$CONFIG_DIR"
      if [ "$1" = add ]; then jq -c --arg k "$2/$3" --argjson t "$(date +%s)" '.[$k] = $t' <<<"$cur" | atomic_write "$f" || die "Could not write $f"
        echo "autofix: $3 is never handed over automatically (by hand: deploys autofix --only $2 $3). Lift it: deploys autofix never remove $2 $3"
      else jq -c --arg k "$2/$3" 'del(.[$k])' <<<"$cur" | atomic_write "$f" || die "Could not write $f"
        echo "autofix: $3 is handed over automatically again when its build fails."; fi ;;
    list|--json)
      if [ "${1:-}" = --json ] || [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then jq -c '[to_entries[] | {platform:(.key | split("/")[0]), project:(.key | split("/")[1:] | join("/")), since:.value}] | sort_by(.platform, .project)' <<<"$cur"
      else jq -r 'to_entries | if length == 0 then "No project is excluded from autofix." else (.[] | .key) end' <<<"$cur"; fi ;;
    *) die "Usage: deploys autofix never add|remove <platform> <project> | list [--json]" ;;
  esac
}

# ---- The same failure in several projects ----
# af_signature (stdin: an error line): the line without what differs between projects (urls, paths, hashes, times, numbers),
# so the same failure reads the same. The same steps as LogGroups.signature in the app (app/LogSearch.swift).
af_signature() {
  tr '[:upper:]' '[:lower:]' | sed -E 's#https?://[^[:space:]]+#<url>#g; s#(^|[^[:alnum:]_@.+-])(~|\.{1,2})?/[[:alnum:]_@.+/-]+#\1<path>#g; s#\b[[:alnum:]_@.-]+(/[[:alnum:]_@.-]+)*/[[:alnum:]_@-]+\.[a-z]{1,5}\b#<path>#g;' | perl -pe 's/\b(?:(?=[0-9a-f]*\d)[0-9a-f]{7,11}|[0-9a-f]{12,40})\b/<hash>/g' | sed -E 's#[0-9]{4}-[0-9]{2}-[0-9]{2}[t ][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?z?#<time>#g; s#[0-9]+#\##g; s#[[:space:]]+# #g; s#^ +| +$##g'
}

# af_groups_from <rows>: [{project, platform, repo, error}] on stdin (one JSON array) -> the groups, the biggest first:
# [{signature, sample, projects:[{platform, project, repo}], bundle: <more than one project>}]. A row without an error line is left out.
af_groups_from() {
  jq -c '[.[] | select((.error // "") != "")] | group_by(.signature) | map({signature:.[0].signature, sample:.[0].error,
      projects:map({platform, project, repo}), bundle:(length > 1)}) | sort_by(-(.projects | length), .signature)'
}

# deploys autofix groups [--json]: which failed builds fail the same way, from the masked error lines. Reads only; nothing is
# handed over. Several projects with one signature are what a single hand-over with all their repos would be for; today each
# project still gets its own (one fix PR per repo), so this says where the same fix is being paid for more than once.
af_cfg_groups() {
  af_rule
  local all rows="[]" c p plat log err sig
  all="$(af_all)" || die "the platforms could not be read"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    p="$(echo "$c" | jq -r .name)"; plat="$(echo "$c" | jq -r .platform)"
    log="$(AF_LOG_PLATFORM="$plat" af_logs "$p" "$(echo "$c" | jq -r .latestId)" 2>/dev/null </dev/null | af_mask | grep -Eiv 'npm warn ' | awk '!seen[$0]++' | tail -c 30000)" || continue
    err="$(printf '%s\n' "$log" | af_errline)"; sig="$(printf '%s' "$err" | af_signature)"
    rows="$(jq -c --arg p "$p" --arg pl "$plat" --arg r "$(echo "$c" | jq -r '.repo // ""')" --arg e "$err" --arg s "$sig" '. + [{project:$p, platform:$pl, repo:$r, error:$e, signature:$s}]' <<<"$rows")"
  done < <(echo "$all" | jq -c ".[] | select($AUTOFIX_FAILED and .latestId != null and .repo != null)")
  rows="$(af_groups_from <<<"$rows")"
  if [ "${1:-}" = --json ] || [ "${json:-0}" = 1 ]; then echo "$rows"
  elif [ "$(jq length <<<"$rows")" = 0 ]; then echo "No failed build with an error line."
  else jq -r '.[] | "\(.projects | length) project\(if (.projects | length) == 1 then "" else "s" end)\(if .bundle then " (the same failure)" else "" end): \(.sample)",
      (.projects[] | "  \(.platform)  \(.project)  \(.repo)")' <<<"$rows"; fi
}

# In autofix_run (its st, all, dry): a live project ends its red streak and lifts its stop.
af_green_sweep() {
  local green k
  green="$(echo "${all:?}" | jq -c '[.[] | select(((.latestState // .lastState // "") | IN("READY", "live", "ready")) or ((.platform | IN("vercel", "render") | not) and .phase == "ready")) | .platform + "/" + .name]' 2>/dev/null)" || return 0
  [ -n "$green" ] || return 0
  if [ -z "${dry:-}" ] && declare -F af_bisect_save >/dev/null; then for k in $(jq -r --argjson g "$green" 'keys[] | select(. as $k | $g | index($k))' <<<"$(af_bisect_state)"); do af_bisect_save "$k" null; done; fi
  ! declare -F af_main_red >/dev/null || green="$(jq -c --argjson r "$(af_main_red)" '. - $r' <<<"$green")"
  # .ghFail (af_ask_prs): a live project is not asked any more, so its old "could not be asked" goes too.
  st="$(echo "$st" | jq -c --argjson g "$green" '(.fires |= map(if ((.platform // "") + "/" + .project) as $k | $g | index($k) then .green = true else . end))
    | if .ghFail then .ghFail |= with_entries(select(.key as $k | $g | index($k) | not)) else . end')"
  [ -n "${dry:-}" ] || [ ! -f "$(af_stop_file)" ] || af_stop_edit 'with_entries(select(.key as $k | $g | index($k) | not))' --argjson g "$green"
}

# The number of the next hand-over in this red streak (state on stdin).
af_attempt() {  # <platform> <project>
  jq -r --arg pl "$1" --arg p "$2" '1 + ([.fires[] | select(.platform == $pl and .project == $p and .status == "fired" and .green != true and (.kind // "") != "codex") | .tries // 1] | add // 0)'
}

# Is a hand-over without a working fix old enough to go out again (state on stdin)? A local run is over
# when its process is (checked by the caller), a cloud session gets its window, a merged fix its deploy.
# A local run that ended without a fix (noFix, lib/autofixlocal.sh) waits 10 min, 30 min, 1 h, then 4 h each time.
af_due() {  # <deploy id> <now>
  jq -e --arg d "$1" --argjson t "$2" '[.fires[] | select(.deployId == $d)][0]
    | if .prState == "merged" then (.mergedSeenAt // .at) + 5400 <= $t
      elif .prState == "open" then false
      elif .prState == "closed" then .at + 5400 <= $t
      elif .engine == "local" then (.noFix // 0) as $n | $n == 0 or (.localEnd // .at) + ([600, 1800, 3600][$n - 1] // 14400) <= $t
      else .at + (if .bisect then 21600 else 5400 end) <= $t end' >/dev/null
}

# A running cloud bisect is not taken over by this Mac before its window ends (state on stdin).
af_takeover() { jq -e --arg d "$1" --argjson t "$2" '[.fires[] | select(.deployId == $d)][0] | .bisect != true or .at + 21600 <= $t' >/dev/null; }

af_history() { "$SELF" history "$2" 100 --json; }  # <platform> <project>

# A build log with no error line (a hang, a timeout) starts at the bisect level at once.
af_level() {  # <attempt> <payload file> <candidate row json>
  ! declare -F af_hang_note >/dev/null || af_hang_note "$(jq -r .latestId <<<"$3" 2>/dev/null)" "$2"
  if [ "$1" = 1 ] && { grep -q '^failure: hang/timeout' "$2" || { ! grep -q '^error line:' "$2" \
     && jq -e '.lastState != "pre_deploy_failed" and .lastState != "update_failed"' <<<"$3" >/dev/null; }; }; then echo 2
  else echo "$1"; fi
}

# What a later hand-over adds to the payload (state on stdin): the two commits to bisect between.
af_escalation() {  # <platform> <project> <attempt> <red sha>
  [ "$3" -gt 1 ] || { cat >/dev/null 2>&1; return 0; }   # drain stdin: the writer must not get SIGPIPE
  local last shas
  last="$(jq -r --arg pl "$1" --arg p "$2" '[.fires[] | select(.platform == $pl and .project == $p and .green != true and .error != null)] | last | .error // ""' | tr '\n' ' ' | cut -c1-200)"
  shas="$(af_history "$1" "$2" 2>/dev/null </dev/null | jq -r --arg pl "$1" '
    [.[] | select((.platform // $pl) == $pl and (.target // "production") == "production")] as $h
    | ([$h | to_entries[] | select(.value.state | IN("READY", "live", "deactivated")) | .key][0]) as $g
    | if $g == null then "\t" else
        ($h[$g].commit // "") + "\t" + ([$h[:$g][] | select(.state | IN("ERROR", "build_failed", "pre_deploy_failed", "update_failed")) | .commit // empty] | last // "") end' 2>/dev/null)" || shas=""
  # A red main (preview builds) brings its own anchor: the last main commit that built.
  if declare -F af_main_state >/dev/null && [ "$1" = vercel ]; then
    local own; own="$(af_main_state | jq -r --arg p "$2" '.[$p] | select(.redSince != null and .green != null) | .green + "\t" + .redSince')"
    [ -z "$own" ] || shas="$own"
  fi
  [ -n "$shas" ] || shas=$'\t'
  local good="${shas%%$'\t'*}" red="${shas#*$'\t'}"
  printf '\nmode: bisect\nattempt: %s\nlast green commit: %s\nfirst red commit: %s\n' "$3" \
    "${good:-unknown (walk back from the first red commit until one builds)}" "${red:-${4:0:7}}"
  [ -z "$last" ] || printf 'the earlier attempt ended with: %s\n' "$last"
}

# The rule for a payload with "mode: bisect", part of both prompts.
af_bisect_prompt() {
  cat <<'PROMPT'

If the facts say "mode: bisect", earlier attempts did not get this project green. Do not stop because the
log shows no error: a hang or a timeout is the failure. With a "culprit commit", fix what that commit
changed; a build that passes on your machine does not mean it is fixed. Without one, read the changes
between "last green commit" and "first red commit" (git log, git diff) and fix the likeliest cause.
PROMPT
}

# af_own_prs <fix branch> <project> <PR number recorded for the fire>: stdin is what af_prs found (by branch or by title).
# Only the fire's own PR counts: its branch (claude/autofix-<project>-<sha7>, or the one a local retry stored), or the PR
# number recorded for it. Without a known branch, only the autofix branches of this project (not web-app's for web); a PR on someone else's
# branch that only names the project in its title never ends a fire or triggers its redeploy. Newest merge or close first.
af_own_prs() {
  jq -c --arg b "${1:-}" --arg pre "claude/autofix-$2-" --arg n "${3:-}" '
    map(select((if $b != "" then .ref == $b else ((.ref // "") | startswith($pre) and (ltrimstr($pre) | test("^[0-9a-f]{7}"))) end)
               or ($n != "" and ((.number | tostring) == $n))))
    | sort_by(.merged_at // .closed_at // "") | reverse'
}

# af_ask_prs <platform> <project> <repo> <open|closed>: af_prs, with GitHub's reason kept. The answer is in AF_PRS (not
# printed: the caller's st is written here). .ghFail["<platform>/<project>"] counts the runs in a row that GitHub could
# not be asked about a project; at the third it is said once, and `autofix status` lists it until an answer comes.
af_ask_prs() {
  local k="$1/$2" e n why
  e="$(mktemp)"
  if AF_PRS="$(af_prs "$3" "$2" "$4" 2>"$e")"; then
    : "$AF_PRS"  # read by the callers in deploys and lib/autofixrun.sh
    rm -f "$e"
    [ "$(jq --arg k "$k" '.ghFail[$k] != null' <<<"${st:?}")" != true ] || st="$(jq --arg k "$k" 'del(.ghFail[$k])' <<<"$st")"
    return 0
  fi
  why="$(grep -m 1 '^gh:' "$e" || tail -n 1 "$e")" || why=""; rm -f "$e"
  why="$(printf '%s' "${why:-no answer}" | af_mask 2>/dev/null | cut -c1-200)" || why="no answer"
  echo "autofix: could not ask GitHub about $2: $why" >&2
  n="$(jq -r --arg k "$k" --argjson t "${now:?}" '.ghFail[$k] | if . == null then 1 elif .at == $t then 0 else .n + 1 end' <<<"$st")"
  [ "$n" != 0 ] || return 1   # counted already in this run
  st="$(jq --arg k "$k" --argjson n "$n" --arg w "$why" --argjson t "$now" '.ghFail[$k] = {n:$n, reason:$w, at:$t}' <<<"$st")"
  [ "$n" != 3 ] || [ -n "${dry:-}" ] || af_notify "Autofix: GitHub could not be asked about $2 three runs in a row ($why). A red build of it is not handed over until that works."
  return 1
}

# af_save: stdin is the new state of autofix.json (AUTOFIX_STATE).
af_save() {  # the newest 1000 fires and the newest one of each project; older ones go
  local s; s="$(jq 'if (.fires | type) == "array" and (.fires | length) > 1000 then ((.fires | length) - 1000) as $cut
    | ([.fires | to_entries[] | {k:"\(.value.platform):\(.value.project)", i:.key}] | group_by(.k) | map(map(.i) | max | {key:tostring, value:true}) | from_entries) as $last
    | .fires |= [to_entries[] | select(.key >= $cut or $last[.key | tostring]) | .value] else . end')" || return 1
  printf '%s\n' "$s" | atomic_write "$AUTOFIX_STATE"
}
