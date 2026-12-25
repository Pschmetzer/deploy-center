#!/bin/bash
# scheduler.sh — runs read-only jobs on a schedule inside the cron variant of the image (Dockerfile.cron). A small
# loop instead of cron: no extra package, no root, one process that logs to stdout and writes a heartbeat for the
# HEALTHCHECK. It cannot deploy: a job is `deploys <reading command>` or one of the integrations, nothing else,
# and anything with --yes is refused when the file is read, before the first job runs.
#
#   scheduler.sh [--jobs FILE] [--tick SECONDS] [--once] [--check] [--ticks N]
#
#   --jobs FILE   the schedule (default $DEPLOYS_JOBS, then /config/jobs.conf)
#   --once        run every job once now, whatever its schedule, and exit (1 if one failed)
#   --check       read and validate the file, print the plan, run nothing
#   --tick N      seconds between looks at the clock (default 30)
#   --ticks N     stop after N looks (tests; default: never)
#
# One job per line, `#` starts a comment. Times are UTC, or those of DEPLOYS_TZ (e.g. Europe/Berlin).
#
#   every 30m|6h|1d                       a first run soon after the start (spread out), then after that long
#   daily 07:30                           once a day, from that minute on
#   weekly mon 07:30                      once a week (mon tue wed thu fri sat sun)
#
# followed by an optional `out=FILE` (the job's output is written there, atomically) and the job:
#
#   deploys changed --json                what `deploys` reads: changed status plan list digest notes history risk
#                                         doctor explain ledger simulate metrics costs window freeze (listing only)
#   statuspage --config /config/statuspage.json --out /data/status       integrations/statuspage/statuspage.sh
#   badges /data/badges        badge-stats /data/badges        report --out /data/reports
#   notify --quiet-when-empty             integrations/notify/notify.sh: posts the daily summary (or --digest, --ask)
#                                         to DEPLOYS_NOTIFY_URL; it posts a message and never deploys
#
# Words are split at spaces: no quotes, pipes or redirects. A job that takes longer than DEPLOYS_JOB_TIMEOUT seconds
# (default 600, needs `timeout`) is stopped. A failed job is logged and tried again at its next time.
#
# Env: DEPLOYS_INTEGRATIONS   where the integrations are (default /opt/deploy-center/integrations)
#      DEPLOYS_HEARTBEAT_FILE the heartbeat file (default /tmp/scheduler.heartbeat)
#      DEPLOYS_PING_URL       an https URL asked (GET) after each job that worked: a dead man's switch; after a job
#                             that failed, <url>/fail (the Healthchecks.io convention)
#      DEPLOYS_JOB_STATE      how each job did last ({rc, at, fails in a row}; default: the heartbeat file + .jobs.json)
#      DEPLOYS_SCHEDULER_PARALLEL how many jobs may run at the same time (default 2), so a long status page check does not
#                             hold up the others; 1: one after the other. The same job never runs twice at once.
#      DEPLOYS_SCHEDULER_STAGGER  seconds between the first runs of the every-jobs after a start (default 60)
#      SCHEDULER_NOW, SCHEDULER_STEP   a fixed clock and how far it moves per look (tests)
set -eo pipefail   # no -u: bash 3.2 counts an empty array as unset
integ="${DEPLOYS_INTEGRATIONS:-/opt/deploy-center/integrations}"
hb="${DEPLOYS_HEARTBEAT_FILE:-/tmp/scheduler.heartbeat}"
jobs="${DEPLOYS_JOBS:-/config/jobs.conf}"
tick=30 once=0 check=0 ticks=0
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs) jobs="${2:?--jobs FILE}"; shift ;;
    --tick) tick="${2:?--tick SECONDS}"; shift ;;
    --ticks) ticks="${2:?--ticks N}"; shift ;;
    --once) once=1 ;;
    --check) check=1 ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option $1. See --help." >&2; exit 1 ;;
  esac
  shift
done
for v in "$tick" "$ticks"; do case "$v" in ''|*[!0-9]*) echo "--tick and --ticks take numbers." >&2; exit 1 ;; esac; done
# "08" is eight, not a bad octal number.
tick=$((10#$tick)) ticks=$((10#$ticks))
# --tick 0 would turn the main loop without a pause (sleep 0, a jq call per pass): one second at least.
[ "$tick" -ge 1 ] || { echo "--tick takes seconds, 1 or more." >&2; exit 1; }
[ -f "$jobs" ] || { echo "No schedule at $jobs. Start from integrations/docker/jobs.example.conf." >&2; exit 1; }
virtual="${SCHEDULER_NOW:-}"
clock() { if [ -n "$virtual" ]; then echo "$virtual"; else date +%s; fi; }
stamp() { jq -nr --argjson t "$1" '$t | strftime("%Y-%m-%dT%H:%M:%SZ")'; }

# The zone of daily and weekly times, checked like notify.sh does (a typo would silently mean UTC).
tz="${DEPLOYS_TZ:-UTC}"
case "$tz" in *[!A-Za-z0-9/_+-]*|/*) echo "DEPLOYS_TZ must be a zone name like Europe/Berlin" >&2; exit 1 ;; esac
if [ -d /usr/share/zoneinfo ] && [ "$tz" != UTC ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then echo "DEPLOYS_TZ: \"$tz\" is not a time zone known here" >&2; exit 1; fi

# What `deploys` may be asked for here: reading commands only.
allowed_cli=" changed status plan list digest notes history risk doctor explain ledger simulate metrics costs window freeze "

kinds=() specs=() outs=() cmds=() lasts=()   # parallel arrays, one slot per job
n=0 lineno=0 problems=0
while IFS= read -r line || [ -n "$line" ]; do
  lineno=$((lineno + 1))
  line="${line%%#*}"
  set -f; set -- $line; set +f   # words on purpose, no globbing
  [ $# -gt 0 ] || continue
  bad() { echo "$jobs:$lineno: $1" >&2; problems=$((problems + 1)); }
  kind="$1" spec="" ; shift
  case "$kind" in
    every)
      case "${1:-}" in [0-9]*[mhd]) ;; *) bad "every takes a time like 30m, 6h or 1d"; continue ;; esac
      num="${1%[mhd]}"; unit="${1#"$num"}"
      case "$num" in ''|*[!0-9]*|0) bad "every: $1 is not a number of minutes, hours or days"; continue ;; esac
      num=$((10#$num))  # 08m is 8 minutes, 010m is 10 (not octal 8)
      case "$unit" in m) secs=$((num * 60)) ;; h) secs=$((num * 3600)) ;; *) secs=$((num * 86400)) ;; esac
      [ "$secs" -ge 60 ] || { bad "every: a minute at least"; continue; }
      spec="$secs"; shift ;;
    daily)
      case "${1:-}" in [0-2][0-9]:[0-5][0-9]) ;; *) bad "daily takes a time like 07:30"; continue ;; esac
      [ "${1%%:*}" -le 23 ] || { bad "daily: $1 is not a time"; continue; }
      spec="${1%%:*}${1##*:}"; shift ;;
    weekly)
      case "${1:-}" in mon) d=1 ;; tue) d=2 ;; wed) d=3 ;; thu) d=4 ;; fri) d=5 ;; sat) d=6 ;; sun) d=7 ;; *) bad "weekly takes a day (mon ... sun) and a time"; continue ;; esac
      case "${2:-}" in [0-2][0-9]:[0-5][0-9]) ;; *) bad "weekly takes a day and a time like 07:30"; continue ;; esac
      [ "${2%%:*}" -le 23 ] || { bad "weekly: $2 is not a time"; continue; }
      spec="$d ${2%%:*}${2##*:}"; shift 2 ;;
    *) bad "a job starts with every, daily or weekly, not \"$kind\""; continue ;;
  esac
  out=""
  case "${1:-}" in out=*) out="${1#out=}"; shift ;; esac
  [ $# -gt 0 ] || { bad "no job after the time"; continue; }
  for w in "$@"; do case "$w" in --yes|-y|--yes=*) bad "--yes is refused: this scheduler only reads"; continue 2 ;; esac; done
  case "$1" in
    deploys)
      case "$allowed_cli" in *" ${2:-} "*) ;; *) bad "deploys ${2:-}: not allowed here, the scheduler runs reading commands only"; continue ;; esac
      # A reading command can still change something with a flag or a sub-command: freeze clear, doctor --fix, digest --post.
      for w in "$@"; do case "$w" in --fix|--post|--notify|--apply|--write|--install|--force|--set|--clear|--remove|--delete) bad "deploys ${2:-} $w: not allowed here, the scheduler only reads"; continue 2 ;; esac; done
      # freeze: every word that is no option must be a reading one. The CLI drops --json wherever it stands, so
      # "freeze --json clear" is "freeze clear": the first word after freeze is not enough.
      if [ "${2:-}" = freeze ]; then
        for w in "${@:3}"; do case "$w" in --*|status|list|check) ;;
          *) bad "deploys freeze $w: only freeze, freeze status or freeze --json are allowed here"; continue 2 ;; esac; done
      fi ;;
    statuspage|badges|badge-stats|report) ;;
    # notify posts a message (summary, digest, approval ask, test): nothing it does can start a build.
    notify) for w in "$@"; do case "$w" in -) bad "notify -: stdin is empty here, give a file"; continue 2 ;; esac; done ;;
    *) bad "unknown job \"$1\" (deploys, statuspage, badges, badge-stats, report or notify)"; continue ;;
  esac
  kinds[n]="$kind"; specs[n]="$spec"; outs[n]="$out"; cmds[n]="$*"; lasts[n]=0
  n=$((n + 1))
done < "$jobs"
[ "$problems" = 0 ] || { echo "$problems problem(s) in $jobs; nothing was run." >&2; exit 1; }
[ "$n" -gt 0 ] || { echo "No jobs in $jobs." >&2; exit 1; }

# The schedule as people write it: "every 30 min", "daily 07:30 UTC", "weekly mon 08:00 UTC".
when_text() {  # when_text <index>
  local k="${kinds[$1]}" sp="${specs[$1]}" hm
  case "$k" in
    every)
      if [ $((sp % 86400)) = 0 ]; then echo "every $((sp / 86400)) d"
      elif [ $((sp % 3600)) = 0 ]; then echo "every $((sp / 3600)) h"
      else echo "every $((sp / 60)) min"; fi ;;
    daily) echo "daily ${sp:0:2}:${sp:2:2} $tz" ;;
    weekly) hm="${sp#* }"
      case "${sp%% *}" in 1) d=mon ;; 2) d=tue ;; 3) d=wed ;; 4) d=thu ;; 5) d=fri ;; 6) d=sat ;; *) d=sun ;; esac
      echo "weekly $d ${hm:0:2}:${hm:2:2} $tz" ;;
  esac
}
if [ "$check" = 1 ]; then
  i=0; while [ "$i" -lt "$n" ]; do echo "job $((i + 1)): $(when_text "$i") -> ${cmds[$i]}${outs[$i]:+ (out=${outs[$i]})}"; i=$((i + 1)); done
  exit 0
fi

# One job: its words become the command, never a shell line.
run_job() {  # run_job <index>
  local i="$1" words rc=0 tmp="" lim="${DEPLOYS_JOB_TIMEOUT:-600}"
  set -f
  # shellcheck disable=SC2206 # the job's words are split on purpose, without globbing
  words=(${cmds[$i]})
  set +f
  case "${words[0]}" in
    deploys) words=("${DEPLOYS:-deploys}" "${words[@]:1}") ;;
    statuspage) words=("$integ/statuspage/statuspage.sh" "${words[@]:1}") ;;
    badges) words=("$integ/badge/badge.sh" "${words[@]:1}") ;;
    badge-stats) words=("$integ/badge/stats.sh" "${words[@]:1}") ;;
    report) words=("$integ/digest/report.sh" "${words[@]:1}") ;;
    notify) words=("$integ/notify/notify.sh" "${words[@]:1}") ;;
  esac
  case "$lim" in ''|*[!0-9]*) lim=600 ;; esac
  if command -v timeout >/dev/null 2>&1; then words=(timeout "$lim" "${words[@]}"); fi
  echo "[$(stamp "$now")] job $((i + 1)) start: ${cmds[$i]}"
  # The job runs in the background and the scheduler waits for it: a TERM (docker stop) is then handled at once,
  # not after the job, and the job and its temp file go with it. The jobs only read: DEPLOYS_READONLY=1 says so to the CLI.
  if [ -n "${outs[$i]}" ]; then
    mkdir -p "$(dirname "${outs[$i]}")"; tmp="$(mktemp "${outs[$i]}.XXXXXX")"; cur_tmp="$tmp"
    DEPLOYS_READONLY=1 "${words[@]}" > "$tmp" </dev/null & cur_job=$!
    wait "$cur_job" || rc=$?
    cur_job=""
    # mktemp makes the file 0600: give it the mode a new file gets here (umask), so a web server can read it.
    if [ "$rc" = 0 ]; then chmod "$(printf '%o' $((0666 & ~0$(umask))))" "$tmp" 2>/dev/null || true; mv "$tmp" "${outs[$i]}"; else rm -f "$tmp"; fi
    cur_tmp=""
  else
    DEPLOYS_READONLY=1 "${words[@]}" </dev/null & cur_job=$!
    wait "$cur_job" || rc=$?
    cur_job=""
  fi
  # A dead man's switch: one ping after a job that worked (healthchecks.io, Uptime Kuma push). https only.
  # A job that failed pings <url>/fail (the Healthchecks.io convention), so the failure shows at once and not only
  # when the next ping is missing; a job stopped by `timeout` (124) counts as failed too.
  if [ -n "${DEPLOYS_PING_URL:-}" ]; then
    pingu="$DEPLOYS_PING_URL"
    if [ "$rc" != 0 ]; then case "$pingu" in *\?*) pingu="${pingu%%\?*}/fail?${pingu#*\?}" ;; *) pingu="${pingu%/}/fail" ;; esac; fi
    # The URL holds the check's secret: to curl on stdin, never on its command line (ps would show it).
    case "$DEPLOYS_PING_URL" in
      *'"'*|*'\'*|*[[:space:]]*) echo "DEPLOYS_PING_URL has characters a URL cannot have" >&2 ;;
      https://*) printf 'url = "%s"\n' "$pingu" | curl -fsS -m 10 -o /dev/null -K - 2>/dev/null || echo "ping failed" >&2 ;;
      *) echo "DEPLOYS_PING_URL must start with https://" >&2 ;;
    esac
  fi
  if [ "$rc" = 0 ]; then echo "[$(stamp "$now")] job $((i + 1)) done"; else echo "[$(stamp "$now")] job $((i + 1)) failed (exit $rc); it runs again at its next time" >&2; fi
  # Next to others, the scheduler itself writes the state (reap): two writers would lose a line.
  [ -n "${worker:-}" ] || note_run "$i" "$rc"
  return "$rc"
}

# How each job did, for people and the healthcheck: $DEPLOYS_JOB_STATE (default: next to the heartbeat, .jobs.json),
# {"<n>": {"job", "rc", "at", "fails"}}; fails counts failures in a row. Written through a temp file and mv.
state="${DEPLOYS_JOB_STATE:-$hb.jobs.json}"
note_run() {  # note_run <index> <rc>
  local t="$state.$$" cur
  cur="$(cat "$state" 2>/dev/null)" || cur=""   # no file yet
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$cur" || cur='{}'
  jq -c --arg k "$(($1 + 1))" --arg job "${cmds[$1]}" --argjson rc "$2" --argjson at "$now" \
    '.[$k] = {job: $job, rc: $rc, at: $at, fails: (if $rc == 0 then 0 else ((.[$k].fails // 0) + 1) end)}' <<<"$cur" > "$t" 2>/dev/null \
    && mv -f "$t" "$state" 2>/dev/null || rm -f "$t" 2>/dev/null || true
}
# A job taken out of jobs.conf (or moved) takes its entry with it, or a job that failed there would stay unhealthy.
if [ -f "$state" ]; then
  if jq -c --args 'with_entries(select(.value.job == $ARGS.positional[((.key | tonumber?) // 0) - 1]))' "${cmds[@]}" < "$state" > "$state.$$" 2>/dev/null; then
    mv -f "$state.$$" "$state" 2>/dev/null || true
  fi
  rm -f "$state.$$" 2>/dev/null || true
fi

# Is job i due? every: that long after the last run (the first look runs it). daily/weekly: from the minute on,
# once per day (DEPLOYS_TZ); `lasts` holds the day (YYYYMMDD) for those.
due() {  # due <index> <epoch> <hhmm> <weekday> <day>
  local i="$1"
  case "${kinds[$i]}" in
    every) [ $(($2 - lasts[i])) -ge "${specs[$i]}" ] ;;
    daily) [ "$3" -ge "$((10#${specs[$i]}))" ] && [ "${lasts[$i]}" != "$5" ] ;;
    weekly) [ "$4" = "${specs[$i]%% *}" ] && [ "$3" -ge "$((10#${specs[$i]#* }))" ] && [ "${lasts[$i]}" != "$5" ] ;;
  esac
}

# The heartbeat through a temp file and mv: the healthcheck must never read it half written (empty).
beat() { local t="$hb.$$.${2:-main}"; printf '%s\n' "$1" > "$t" 2>/dev/null && mv -f "$t" "$hb" 2>/dev/null || rm -f "$t" 2>/dev/null || true; }  # beat <epoch> [writer]

# TERM or INT: the running job, the heartbeat ticker and a half-written output go; the exit status is the signal's (143, 130).
cur_job="" cur_tmp="" hb_pid="" nap="" worker=""
running=()   # per job the pid of its run, while it runs next to others (start_job)
# Children first: without `timeout` (which signals its group) a job's own child would live on.
kill_tree() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done; kill -TERM "$1" 2>/dev/null || true; }
cleanup() {
  local p i rc
  for p in "${running[@]}"; do [ -z "$p" ] || kill_tree "$p"; done
  # A job that had ended before the stop keeps its result (its day is marked, so it does not run again); 143 was stopped.
  for i in "${!running[@]}"; do
    p="${running[$i]}"; [ -n "$p" ] || continue
    rc=0; wait "$p" 2>/dev/null || rc=$?
    [ "$rc" = 143 ] || note_run "$i" "$rc"
  done
  running=()
  [ -z "$cur_job" ] || { kill_tree "$cur_job"; wait "$cur_job" 2>/dev/null || true; }
  [ -z "$cur_tmp" ] || rm -f "$cur_tmp"
  [ -z "$hb_pid" ] || kill "$hb_pid" 2>/dev/null || true
  [ -z "$nap" ] || kill "$nap" 2>/dev/null || true
}
# start_job <index>: the job next to the others, in a process of its own that takes its child and its temp file with it.
start_job() {
  ( worker=1 running=() hb_pid="" nap="" cur_job="" cur_tmp=""
    trap 'cleanup; exit 143' TERM INT
    run_job "$1" ) &
  running[$1]=$!
}
hold="" stopped=""
on_stop() { if [ -n "$hold" ]; then stopped="$1"; else cleanup; exit "$1"; fi; }  # on_stop <exit status>
# Jobs that ended: their result goes into the state. Sets busy, the number still running.
reap() {
  local i=0 rc
  busy=0
  while [ "$i" -lt "$n" ]; do
    if [ -n "${running[$i]:-}" ]; then
      if [ "${1:-}" != all ] && kill -0 "${running[$i]}" 2>/dev/null; then busy=$((busy + 1))
      else
        # A stop between taking the result and writing it down waits for the write (on_stop).
        rc=0; [ "${1:-}" = all ] || hold=1
        wait "${running[$i]}" || rc=$?
        hold=1; running[i]=""; note_run "$i" "$rc"; hold=""
        [ -z "$stopped" ] || on_stop "$stopped"
      fi
    fi
    i=$((i + 1))
  done
}
trap 'on_stop 143' TERM
trap 'on_stop 130' INT
trap 'cleanup' EXIT
# daily and weekly jobs keep the day of their last run in a file, so a restart after their time does not run them again
# (notify would post twice). One line per job: the job as written, a tab, the day. Not writable: kept in memory only.
lastfile="${DEPLOYS_SCHEDULER_STATE:-${DEPLOYS_CONFIG:-$(dirname "$jobs")}/scheduler-last}"
job_key() { printf '%s %s %s %s' "${kinds[$1]}" "${specs[$1]}" "${outs[$1]}" "${cmds[$1]}"; }
if [ "$once" = 0 ] && [ -f "$lastfile" ]; then
  i=0
  while [ "$i" -lt "$n" ]; do
    if [ "${kinds[$i]}" != every ]; then
      d="$(K="$(job_key "$i")" awk -F '\t' '$1 == ENVIRON["K"] { d = $2 } END { print d }' "$lastfile" 2>/dev/null || true)"
      case "$d" in ''|*[!0-9]*) ;; *) lasts[i]="$d" ;; esac
    fi
    i=$((i + 1))
  done
fi
save_lasts() {
  local i=0 t="$lastfile.$$"
  { while [ "$i" -lt "$n" ]; do
      [ "${kinds[$i]}" = every ] || [ "${lasts[$i]}" = 0 ] || printf '%s\t%s\n' "$(job_key "$i")" "${lasts[$i]}"
      i=$((i + 1))
    done } 2>/dev/null > "$t" && mv -f "$t" "$lastfile" 2>/dev/null || rm -f "$t" 2>/dev/null || true
}
now="$(clock)"
if [ "$once" = 1 ]; then
  failed=0; i=0
  while [ "$i" -lt "$n" ]; do run_job "$i" || failed=$((failed + 1)); i=$((i + 1)); done
  [ "$failed" = 0 ]; exit $?
fi
echo "[$(stamp "$now")] scheduler: $n job(s) from $jobs ($tz)"
# After a start, the every-jobs do not all run at once (a restart would send them together at GitHub): job 1 at
# once, each next one DEPLOYS_SCHEDULER_STAGGER seconds later (default 60), at most half its interval.
stagger="${DEPLOYS_SCHEDULER_STAGGER:-60}"; case "$stagger" in ''|*[!0-9]*) stagger=60 ;; esac
i=0; k=0
while [ "$i" -lt "$n" ]; do
  if [ "${kinds[$i]}" = every ]; then
    off=$((k * stagger)); [ "$off" -le $((specs[i] / 2)) ] || off=$((specs[i] / 2))
    lasts[i]=$((now - specs[i] + off)); k=$((k + 1))
  fi
  i=$((i + 1))
done
# The heartbeat comes from a ticker of its own: a job that runs for minutes must not make the container look dead.
if [ -z "$virtual" ]; then
  ( while :; do beat "$(date +%s)" ticker; sleep "$((tick > 30 ? 30 : (tick < 1 ? 1 : tick)))"; done ) & hb_pid=$!
fi
# With a fixed clock (tests) the jobs of a look run one after the other unless told otherwise.
par="${DEPLOYS_SCHEDULER_PARALLEL:-}"; case "$par" in ''|*[!0-9]*) par=2; [ -z "$virtual" ] || par=1 ;; esac
par=$((10#$par)); [ "$par" -ge 1 ] || par=1
count=0
# Jobs that are due and wait for a place, the oldest first; waits holds the day each was due on. So a job that repeats
# quickly cannot take every free place, and one due at 23:59 still runs when its turn comes after midnight.
queue=() waits=()
# out_taken <index>: a job that writes the same out= file is running or stands before it. The later one waits, so its
# result is the one that stays.
out_taken() {
  local j
  [ -n "${outs[$1]}" ] || return 1
  for j in "${!running[@]}"; do [ -z "${running[$j]}" ] || [ "${outs[$j]}" != "${outs[$1]}" ] || return 0; done
  for j in "${left[@]}"; do [ "${outs[$j]}" != "${outs[$1]}" ] || return 0; done
  return 1
}
while :; do
  now="$(clock)"
  beat "$now"
  reap; held=0
  read -r hhmm wd day <<<"$(TZ="$tz" jq -nr --argjson t "$now" '$t | strflocaltime("%H%M %u %Y%m%d")')"
  i=0
  while [ "$i" -lt "$n" ]; do
    if [ -z "${running[$i]:-}" ] && [ -z "${waits[$i]:-}" ] && due "$i" "$now" "$((10#$hhmm))" "$wd" "$day"; then
      queue+=("$i"); waits[i]="$day"
    fi
    i=$((i + 1))
  done
  left=()
  for i in "${queue[@]}"; do
    # No place, or its file is being written: it keeps its turn and is looked at again in a second.
    if [ "$par" -gt 1 ] && { [ "$busy" -ge "$par" ] || out_taken "$i"; }; then held=1; left+=("$i"); continue; fi
    case "${kinds[$i]}" in every) lasts[i]="$now" ;; *) lasts[i]="${waits[$i]}"; save_lasts ;; esac
    waits[i]=""
    if [ "$par" -gt 1 ]; then start_job "$i"; busy=$((busy + 1)); else run_job "$i" || true; fi
  done
  queue=("${left[@]}")
  if [ "$held" = 1 ]; then [ -z "$virtual" ] || virtual=$((virtual + ${SCHEDULER_STEP:-1})); sleep 1 & nap=$!; wait "$nap" || true; nap=""; continue; fi
  count=$((count + 1))
  [ "$ticks" = 0 ] || [ "$count" -lt "$ticks" ] || { reap all; break; }
  if [ -n "$virtual" ]; then virtual=$((virtual + ${SCHEDULER_STEP:-$tick})); else
    # Waited for, not in the foreground: bash runs the TERM trap only after a foreground command ends, and a
    # tick of 30 s is longer than the 10 s `docker stop` gives.
    sleep "$tick" & nap=$!
    wait "$nap" || true
    nap=""
  fi
done
