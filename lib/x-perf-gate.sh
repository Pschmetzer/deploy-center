# shellcheck shell=bash
# lib/x-perf-gate.sh — what the load brake did: every heavy command that reached `deploys perf wait` or `perf gate`.
#
#   deploys perf gate-stats [--days 7] [--json]   commands a day, how many waited and how long, starts over a red Mac, time lost today,
#                                                 the line of waiting commands over the day, a suggestion for maxChecks
#
# perf/gate.jsonl, one line per command, 35 days, for this user only: {t arrived, w seconds waited, k light|pool|normal, r how it
# ended, l0 the level the agent saw when it arrived, l the level at the end, q commands already in line}. No command, no folder.
#   r: pass (at once), waited, anyway (the wait was over, the Mac not red), failopen (started on a red Mac), refused (exit 75),
#   paused (brake off by hand). A command killed while it waits (Ctrl-C, the hook's own timeout) leaves no line.
# perf/gate-min.tsv: one line per minute with a line or a paused brake: "epoch<TAB>commands waiting<TAB>brake paused 0|1".
# The Claude Code hook runs lib/perf.sh on its own, which loads this file only for wait and gate: nothing but perf.sh may be
# needed to log. The log never changes what the brake answers: its errors are swallowed, its exit code is the brake's.
# Sourced by deploys after lib/perf.sh; the report uses perfuse_lines, perfuse_days, perfuse_prune (lib/x-perf-usage.sh). Bash 3.2.

PERFGATE_KEEP_DAYS=35

# The brake itself keeps its code in lib/perf.sh; here it gets a new name, and a wrapper that notes the result.
if ! declare -F perf_wait_unlogged >/dev/null && declare -F perf_wait_main >/dev/null; then
  eval "perf_wait_unlogged() $(declare -f perf_wait_main | sed 1d)"
  perf_wait_main() {
    local t0 rc=0 w r=pass k=normal a prev="" maxw="" l0="" q=0 f paused=0
    t0="$(date +%s)"
    if [ "${DEPLOYS_PERF_GATE:-1}" = 0 ]; then perf_wait_unlogged "$@"; return; fi
    for a in "$@"; do
      case "$a" in --light) k=light ;; --pool) k=pool ;; esac
      [ "$prev" != --max-wait ] || maxw="$a"; prev="$a"
    done
    [ "$(perf_brake_until)" -le "$t0" ] || paused=1
    l0="$(jq -r --argjson n "$t0" 'select((.time | type) == "number" and .time > $n - 300) | .level // empty' "$PERF_DIR/status.json" 2>/dev/null)" || l0=""
    for f in "$PERF_DIR/queue"/*; do [ ! -e "$f" ] || q=$((q + 1)); done
    PERF_LAST_LEVEL=""
    perf_wait_unlogged "$@" || rc=$?
    w=$(( $(date +%s) - t0 ))
    [ "$rc" != 2 ] || return 2   # wrong options: no command came
    if [ "$rc" = 75 ]; then r=refused
    elif [ "$paused" = 1 ]; then r=paused
    elif [ "$PERF_LAST_LEVEL" = red ]; then r=failopen   # a red Mac never admits: only --fail-open starts there
    elif [ "$w" -ge 2 ]; then
      r=waited
      [ -n "$maxw" ] || maxw="$(perf_conf 2>/dev/null | jq -r .maxWait 2>/dev/null)" || maxw=""
      maxw="$(perf_dur "$maxw" 2>/dev/null)" || maxw=600
      [ "$w" -lt "$maxw" ] || r=anyway
    fi
    # printf, not jq: numbers, fixed words and one of three levels.
    local lv="$PERF_LAST_LEVEL"
    case "$l0" in green|yellow|red) l0="\"$l0\"" ;; *) l0=null ;; esac
    case "$lv" in green|yellow|red) lv="\"$lv\"" ;; *) lv=null ;; esac
    ( umask 077; mkdir -p "$PERF_DIR" && printf '{"t":%s,"w":%s,"k":"%s","r":"%s","l0":%s,"l":%s,"q":%s}\n' "$t0" "$w" "$k" "$r" "$l0" "$lv" "$q" >> "$PERF_DIR/gate.jsonl" ) 2>/dev/null || true
    return "$rc"
  }
fi

# perfgate_tick: from perfuse_tick, once a minute: how many wait, and whether the brake is paused. Old lines go once a day.
perfgate_tick() {
  local now n=0 f b=0 g="$PERF_DIR/gate-min.tsv"
  now="$(perf_now)"
  for f in "$PERF_DIR/queue"/*; do
    [ -e "$f" ] || continue; f="${f##*/}"
    case "${f#*.}" in ''|*[!0-9]*) continue ;; esac
    ! perf_ticket_live "$f" "${f#*.}" || n=$((n + 1))
  done
  [ "$(perf_brake_until)" -le "$now" ] || b=1
  [ "$n$b" = 00 ] || ( umask 077; printf '%s\t%s\t%s\n' "$now" "$n" "$b" >> "$g" )
  if [ $((now - $(perf_stamp gate-prune.stamp))) -ge 86400 ]; then
    echo "$now" > "$PERF_DIR/gate-prune.stamp"
    perfuse_prune gate.jsonl t $((now - PERFGATE_KEEP_DAYS * 86400))
    if [ -s "$g" ]; then ( umask 077; awk -F'\t' -v c=$((now - PERFGATE_KEEP_DAYS * 86400)) '$1 + 0 >= c' "$g" > "$g.$$" ) && mv -f "$g.$$" "$g"; fi
  fi
  return 0
}

perfgate_minutes() {  # perfgate_minutes <from>: gate-min.tsv as a JSON array
  [ -s "$PERF_DIR/gate-min.tsv" ] || { echo '[]'; return 0; }
  jq -cRn --argjson c "$1" '[inputs | split("\t") | select(length == 3) | map(tonumber? // -1) | select(.[0] >= $c) | {t: .[0], n: .[1], b: .[2]}]' "$PERF_DIR/gate-min.tsv"
}

# perfgate_suggest: the cap against the minutes of the history that ran at it (24 h): pure, stdin the history lines.
# One more when the Mac had room at the cap and commands waited; one less when it was red or over the limit in a third of them.
PERFGATE_SUGGEST_JQ='
  def suggest($cap; $max; $waited): map(select((.w // .checks // 0) >= $cap and (.lpc | type) == "number")) as $at
    | ($at | length) as $n
    | (if $n == 0 then 0 else ($at | map(select(.lvl == "red" or .lpc > $max)) | length) * 100 / $n | round end) as $bad
    | ($at | map(.lpc) | med) as $m
    | {cap: $cap, minutesAtCap: $n, medianLoadPerCore: $m, overloadedPct: $bad}
      + (if $cap <= 0 or $n < 20 then {maxChecks: null, why: "not enough minutes at the cap yet (\($n) of 20)"}
         elif $bad >= 33 and $cap > 1 then {maxChecks: ($cap - 1), why: "at the cap the Mac was overloaded in \($bad) % of the minutes"}
         elif $bad <= 5 and $m < $max * 0.6 and $waited > 0 then {maxChecks: ($cap + 1), why: "at the cap the median load was only \($m) per core, and commands waited"}
         else {maxChecks: null, why: "the cap fits"} end);
'

perfgate_json() {  # perfgate_json <days>
  local now day0 cap max from
  now="$(perf_now)"; day0="$(perf_day_start "$(perfuse_day "$now")")" || day0=$((now - 86400)); from=$((now - $1 * 86400))
  max="$(perf_conf | jq -r .maxLoadPerCore)"
  cap="$(perf_conf | jq -r .maxChecks)"
  [ "$cap" != 0 ] || cap="$(jq -r '.checks.cap // 0' "$PERF_DIR/status.json" 2>/dev/null)" || cap=0
  { perfuse_lines gate.jsonl t "$from"; perfgate_minutes "$from"; perf_history_lines $((now - 86400)) "$now" | jq -sc .; } \
    | jq -sc --argjson days "$1" --argjson now "$now" --argjson day0 "$day0" --argjson cap "${cap:-0}" --argjson max "$max" "$PERFUSE_JQ$PERFGATE_SUGGEST_JQ"'
    .[0] as $g | .[1] as $m | (.[2] // []) as $h
    | ($g | map(select(.w >= 2))) as $w
    | ([1, (($now - ($g | map(.t) | min // $now)) / 86400)] | max) as $span
    | def n($r): $g | map(select(.r == $r)) | length;
      {days: $days, commands: ($g | length), perDay: (($g | length) / $span | r1),
       waited: ($w | length), waitedPct: (if ($g | length) == 0 then null else ($w | length) * 100 / ($g | length) | round end),
       wait: {meanS: (if ($w | length) == 0 then null else ($w | map(.w) | add / length | round) end), medianS: ($w | map(.w) | med | if . == null then null else round end), maxS: ($w | map(.w) | max), totalS: ($w | map(.w) | add // 0)},
       lostTodayS: ($w | map(select(.t >= $day0) | .w) | add // 0),
       refused: n("refused"), failOpen: n("failopen"), startedAnyway: n("anyway"), whilePaused: n("paused"),
       heldWhileRed: ($g | map(select((.l0 == "red" and .w >= 2) or .r == "refused")) | length),
       histogram: ([[0, 2, "at once"], [2, 30, "under 30 s"], [30, 120, "30 s to 2 min"], [120, 300, "2 to 5 min"], [300, 600, "5 to 10 min"], [600, 1e9, "10 min and more"]]
         | map(. as $b | {label: $b[2], fromS: $b[0], commands: ($g | map(select(.w >= $b[0] and .w < $b[1])) | length)})),
       kinds: ($g | group_by(.k) | map({kind: .[0].k, commands: length, waited: (map(select(.w >= 2)) | length)})),
       queue: {longest: ($m | map(.n) | max // 0), minutes: ($m | map(select(.n > 0)) | length),
         byHour: ($m | map(select(.n > 0)) | group_by(.t | localtime | .[3]) | map({hour: (.[0].t | localtime | .[3]), minutes: length, longest: (map(.n) | max), mean: (map(.n) | add / length | r1)}))},
       brakePausedMin: ($m | map(select(.b == 1)) | length),
       suggestion: ($h | suggest($cap; $max; ($w | length)))}'
}

perfgate_main() {
  local days=7 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(perfuse_days "${2:-}" "$PERFGATE_KEEP_DAYS")" || { echo "--days takes 1 to $PERFGATE_KEEP_DAYS" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf gate-stats [--days 7] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  out="$(perfgate_json "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'
    def pad($n): tostring | . + (" " * ([$n - length, 0] | max));
    def s($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    if .commands == 0 then "No heavy command reached the load brake in \(.days) days (deploys perf gate -- <command>, or the hook: deploys perf hook)." else
    "THE LOAD BRAKE, \(.days) DAYS",
    "  \(s(.commands; "heavy command")), \(.perDay) a day; \(.waited) waited (\(.waitedPct) %)" + (if .waited > 0 then ": \(.wait.meanS | mins) on average, \(.wait.maxS | mins) at most" else "" end),
    "  time lost waiting: \(.lostTodayS | mins) today, \(.wait.totalS | mins) in \(.days) days",
    "  held back while the Mac was red: \(.heldWhileRed); of these not started at all (exit 75): \(.refused)",
    "  started on a red Mac (--fail-open): \(.failOpen); started when the wait was over: \(.startedAnyway); while the brake was paused: \(.whilePaused) (\(.brakePausedMin) min paused)",
    "", "  HOW LONG THEY WAITED",
    (([.histogram[].commands] | max) as $m | .histogram[] | "    \(.label | pad(16)) \(.commands | pad(5)) " + ("#" * (if .commands == 0 then 0 else ([1, (.commands * 30 / $m | round)] | max) end))),
    (if .queue.minutes > 0 then "", "  THE LINE: at most \(.queue.longest) waiting, \(.queue.minutes) min with somebody in it",
      (.queue.byHour[] | "    \(if .hour < 10 then "0" else "" end)\(.hour):00  \(.mean) on average, \(.longest) at most, \(.minutes) min") else empty end),
    "", "  maxChecks (now \(.suggestion.cap)): " + (if .suggestion.maxChecks then "suggestion \(.suggestion.maxChecks), because \(.suggestion.why). Only a suggestion: set it in perf.json." else .suggestion.why end) end' <<<"$out"
}
