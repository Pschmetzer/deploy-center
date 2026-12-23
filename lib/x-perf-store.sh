# shellcheck shell=bash
# lib/x-perf-store.sh — what the perf agent keeps for longer than a day: perf/hourly.jsonl and perf/daily.jsonl, gaps and clock
# jumps in the minute line, the temperature the app logged, a look every 5 seconds while the Mac is busy, and a copy of the history
# before the agent is removed.
#
# The minute line (perf/history.jsonl, lib/perf.sh perf_history_add) gets, besides its own keys:
#   tz    minutes east of UTC at that minute; t itself is UTC
#   gap   seconds without a line before this one, gw why: sleep, restart, or agent (the Mac was awake, the agent did not run)
#   clk   seconds the clock was moved since the line before (a step, not the passing time)
#   tc, fan, th   hottest CPU sensor in °C, fan RPM, macOS's thermal state 0 to 3, as the app wrote them to perf/thermal.jsonl
#         in the last 150 seconds. null: no reading, never 0.
# hourly.jsonl: one line per finished hour (UTC hours), 90 days. Its keys are read by app/PerfStats.swift and lib/x-perf-report.sh:
#   t n y r (start, minutes measured, yellow, red), lpc swap (mean), pk {l,s,o} (peaks), free (lowest), checks (most), g (mean MB);
#   and v (schema), tz, miss (minutes without a line), why {sleep, restart, agent} of these, st {key: [min, mean, max, p95]}.
# daily.jsonl: the same per day of this Mac's calendar, with d "YYYY-MM-DD"; two years. Counted from the minutes, so p95 is exact;
#   when these are gone, from the hours, and p95 is null.
# Whole numbers where the app reads whole numbers. Written through a new file and mv, so a reader never sees half a file.
# Nothing is dropped by age alone: a clock that is wrong for a minute must not empty the history.
# Sourced by deploys; uses lib/perf.sh, perf_log, perfuse_day, perf_day_start. macOS sources go through perf_src. Bash 3.2.

PERFSTORE_SCHEMA=2       # status.json .schema: 1 (no key) before 2026-12-23; 2: hourly.jsonl and daily.jsonl, tz, gap and clk
PERFSTORE_HOURS=2160     # 90 days
PERFSTORE_DAYS=730
PERFSTORE_KEYS='["lpc","swap","free","checks","so","tc","fan","ci","gpu","dr","dw","sw","bat","lim"]'

PERFSTORE_JQ='
  def nums($k): map(.[$k] | numbers);
  def r2: . * 100 | round / 100;
  def stat: sort | if length == 0 then null else [.[0], (add / length), .[-1], .[(length * 0.95 | ceil) - 1]] | map(r2) end;
  # The minutes of [$a, $b) without a line, by reason: a line says how long there was none before it.
  def why($a; $b): [.[] | select((.gap | type) == "number" and .gap > 0) | {w: (.gw // "agent"), s: (([.t, $b] | min) - ([.t - .gap, $a] | max))} | select(.s >= 90)]
    | group_by(.w) | map({key: .[0].w, value: (map(.s) | add / 60 | floor)}) | from_entries;
  def groups: [.[] | select((.g | type) == "array" and (.g | length) > 0)] as $w | ($w | map(.w8 // 1) | add) as $n
    | [$w[] | (.w8 // 1) as $f | .g[] | select(type == "array" and (.[1] | type) == "number") | {k: .[0], m: (.[1] * $f)}]
    | group_by(.k) | map([.[0].k, (map(.m) | add / $n | floor)]) | sort_by(-.[1]) | .[:9];
  # Minute lines of [$a, $b) to one line. $all: every line there is, for the reasons of the gaps.
  def sum($a; $b; $all; $keys): (map(select(.t >= $a and .t < $b)) | group_by(.t / 60 | floor) | map(last)) as $l | $l
    | {t: $a, v: 1, tz: ($l[-1].tz // null), n: length, y: (map(select(.lvl == "yellow")) | length), r: (map(select(.lvl == "red")) | length),
       lpc: (nums("lpc") | if length == 0 then null else add / length | r2 end),
       pk: {l: ([.[] | .lpc, .pk.l?] | map(numbers) | max), s: ([.[] | .swap, .pk.s?] | map(numbers) | max | if . == null then null else floor end),
            o: ([.[] | .so, .pk.o?] | map(numbers) | max)},
       swap: (nums("swap") | if length == 0 then null else add / length | round end), free: (nums("free") | min),
       checks: (nums("checks") | max | if . == null then null else floor end), g: groups,
       miss: ([(($b - $a) / 60 | round) - length, 0] | max), why: ($all | why($a; $b)),
       st: (. as $m | reduce $keys[] as $k ({}; .[$k] = ($m | nums($k) | stat)))};
'

# perfstore_clock: "boot sleep wake" of the kernel in epoch seconds, 0 for what it does not say.
perfstore_clock() {
  { perf_src clock sysctl kern.boottime kern.sleeptime kern.waketime || true; } | awk '
    { v = 0; for (i = 1; i < NF; i++) if ($i == "sec" && $(i + 1) == "=") { v = $(i + 2); sub(/,.*/, "", v); break }
      if ($0 ~ /boottime/) b = v; else if ($0 ~ /sleeptime/) s = v; else if ($0 ~ /waketime/) w = v }
    END { printf "%d %d %d\n", b, s, w }'
}
perfstore_tz() {  # perfstore_tz <epoch>: minutes east of UTC
  local z; z="$(date -r "$1" +%z 2>/dev/null || date -d "@$1" +%z 2>/dev/null)"
  case "$z" in [+-][0-9][0-9][0-9][0-9]) echo $(( ${z%????}1 * (10#${z:1:2} * 60 + 10#${z:3:2}) )) ;; *) echo null ;; esac
}
perfstore_mv() { if [ -s "$1.$$" ]; then mv -f "$1.$$" "$1"; else rm -f "$1.$$"; fi; }

# The app's newest thermal line, when it is of this minute: {tc, fan, th}, null for what it lacks.
perfstore_thermal() {  # perfstore_thermal <now>
  local l=""
  [ ! -s "$PERF_DIR/thermal.jsonl" ] || l="$(tail -n 3 "$PERF_DIR/thermal.jsonl" | jq -cRn --argjson now "$1" '
    [inputs | fromjson? | select(type == "object" and (.t | type) == "number" and (.t - $now | fabs) <= 150)] | last
    | {tc: (.c | numbers // null | if . == null then null else . * 10 | round / 10 end), fan: (.fan | numbers // null | if . == null then null else round end), th: (.st | numbers // null)}' 2>/dev/null)" || l=""
  case "$l" in '{'*) echo "$l" ;; *) echo '{"tc":null,"fan":null,"th":null}' ;; esac
}

# perfstore_step <now> <seconds the clock was moved>: the clock was moved by an hour or more. Forward: the history is copied, since
# the 24-hour window may now drop it. Back again: that copy returns, and what was written at the wrong time goes.
perfstore_step() {
  local now="$1" h="$PERF_DIR/history.jsonl" k made f
  if [ "$2" -ge 3600 ]; then
    rm -f "${PERF_DIR:?}"/clock-keep.*; [ ! -s "$h" ] || ( umask 077; cp "$h" "$PERF_DIR/clock-keep.$now" )
  elif [ "$2" -le -3600 ]; then
    for k in "$PERF_DIR"/clock-keep.*; do
      made="${k##*.}"; case "$made" in ''|*[!0-9]*) continue ;; esac
      if [ "$made" -gt "$now" ]; then
        mv -f "$k" "$h"
        for f in hourly daily; do
          f="$PERF_DIR/$f.jsonl"; [ -s "$f" ] || continue
          jq -cR --argjson n "$now" 'fromjson? | select((.t | type) == "number" and .t <= $n)' "$f" > "$f.$$" 2>/dev/null; perfstore_mv "$f"
        done
      else rm -f "$k"; fi
    done
  fi
  perf_log "clock: moved by $2 s"
}

# perfstore_line <history line>: the line with tz, gap, clk and the thermal keys. On any error the line as it was.
perfstore_line() {
  local line="$1" now last=0 boot slept woke pnow=0 pboot=0 clk=0 gap=0 gw="" out
  now="$(jq -r '.t // empty' <<<"$line")"; case "$now" in ''|*[!0-9]*) printf '%s\n' "$line"; return 0 ;; esac
  [ ! -s "$PERF_DIR/history.jsonl" ] || last="$(tail -n 1 "$PERF_DIR/history.jsonl" | sed -n 's/^{"t":\([0-9][0-9]*\)[,}].*/\1/p')"
  last="${last:-0}"
  IFS=' ' read -r boot slept woke <<<"$(perfstore_clock)"
  IFS=' ' read -r pnow pboot 2>/dev/null < "$PERF_DIR/clock.tsv" || true
  case "$pnow$pboot" in ''|*[!0-9]*) pnow=0; pboot=0 ;; esac
  # The time of the last start moves with the clock. The same start with a later uptime, but another time: the clock was moved.
  if [ "$boot" -gt 0 ] && [ "$pboot" -gt 0 ] && [ $((now - boot + 5)) -ge $((pnow - pboot)) ]; then clk=$((boot - pboot))
  elif [ "$boot" = 0 ] && [ "$last" -gt $((now + 90)) ]; then clk=$((now - last)); fi
  [ "$clk" -ge 90 ] || [ "$clk" -le -90 ] || clk=0
  [ "$boot" = 0 ] || echo "$now $boot" > "$PERF_DIR/clock.tsv"
  if [ "$last" -gt 0 ]; then gap=$((now - last - clk)); fi
  if [ "$gap" -ge 150 ]; then
    # Times of the kernel are in the new clock, the last line in the old one.
    if [ "$boot" -gt $((last + clk)) ]; then gw="restart"
    elif [ "$woke" -gt $((last + clk)) ] || [ "$slept" -gt $((last + clk)) ]; then gw="sleep"
    else gw="agent"; fi
  else gap=0; fi
  [ "$clk" = 0 ] || perfstore_step "$now" "$clk"
  out="$(jq -c --argjson tz "$(perfstore_tz "$now")" --argjson gap "$gap" --arg gw "$gw" --argjson clk "$clk" --argjson th "$(perfstore_thermal "$now")" '
    . + {tz: $tz} + (if $gap > 0 then {gap: $gap, gw: $gw} else {} end) + (if $clk != 0 then {clk: $clk} else {} end) + $th' <<<"$line" 2>/dev/null)" || out=""
  out="${out:-$line}"
  if declare -F perfsense_line >/dev/null; then perfsense_line "$out"; else printf '%s\n' "$out"; fi   # lib/x-perf-sense.sh
}

perfstore_status() { jq -c --argjson v "$PERFSTORE_SCHEMA" '. + {schema: $v}' <<<"$1" 2>/dev/null || printf '%s\n' "$1"; }

# perfstore_lines <file>: its valid lines with a time, one JSON array.
perfstore_lines() {
  if [ -s "$1" ]; then jq -cRn '[inputs | fromjson? | select(type == "object" and (.t | type) == "number")]' "$1"; else echo '[]'; fi
}

# perfstore_put <file under perf/> <lines JSON array> <most lines> <days>: adds them. Of two lines with the same t the one with more minutes
# stays. A line goes only when it is too old and there are enough others.
perfstore_put() {
  local f="$PERF_DIR/$1"
  [ "$2" != '[]' ] || return 0
  ( umask 077; { perfstore_lines "$f"; printf '%s\n' "$2"; } | jq -cn --argjson max "$3" --argjson old "$4" '[inputs[]] | group_by(.t) | map(max_by(.n)) | .[-1].t as $new
      | length as $all | to_entries[] | select(.key >= $all - $max or .value.t > $new - $old * 86400) | .value' > "$f.$$" ) 2>/dev/null
  perfstore_mv "$f"
}

# perfstore_hours <now>: every finished hour of history.jsonl that hourly.jsonl does not have in full.
perfstore_hours() {
  local h=$(( $1 - $1 % 3600 )) new
  [ "$(perf_stamp hourly.stamp)" != "$h" ] || return 0
  new="$(jq -nc --slurpfile m <(perfstore_lines "$PERF_DIR/history.jsonl") --slurpfile o <(perfstore_lines "$PERF_DIR/hourly.jsonl") --argjson h "$h" --argjson keys "$PERFSTORE_KEYS" "$PERFSTORE_JQ"'
    ($o[0] | map({key: (.t | tostring), value: .n}) | from_entries) as $have
    | $m[0] as $all | ($all | map(select(.t < $h and (.lvl | . == "green" or . == "yellow" or . == "red")))) as $l
    | [$l | group_by(.t / 3600 | floor)[] | (.[0].t / 3600 | floor * 3600) as $a | sum($a; $a + 3600; $all; $keys) | select(.n > ($have[$a | tostring] // 0))]')" || return 0
  perfstore_put hourly.jsonl "$new" "$PERFSTORE_HOURS" 90
  echo "$h" > "$PERF_DIR/hourly.stamp"
}

# perfstore_days <now>: the days before today that daily.jsonl does not have.
perfstore_days() {
  local today d a b line out="" days
  today="$(perfuse_day "$1")"
  [ "$(cat "$PERF_DIR/daily.stamp" 2>/dev/null)" != "$today" ] || return 0
  days="$(jq -nr --slurpfile o <(perfstore_lines "$PERF_DIR/daily.jsonl") --slurpfile h <(perfstore_lines "$PERF_DIR/hourly.jsonl") --arg today "$today" '
    ($o[0] | map({key: (.d // ""), value: 1}) | from_entries) as $have
    | [$h[0][] | .t, (.t + 3599) | strflocaltime("%Y-%m-%d")] | unique[] | select(. < $today and ($have[.] | not))')" || return 0
  for d in $days; do
    a="$(perf_day_start "$d")" && b="$(perf_day_start "$(perfuse_day $((a + 100800)))")" || continue   # a day with a clock change has 23 or 25 hours
    line="$(jq -nc --slurpfile m <(perfstore_lines "$PERF_DIR/history.jsonl") --slurpfile h <(perfstore_lines "$PERF_DIR/hourly.jsonl") \
      --argjson a "$a" --argjson b "$b" --arg d "$d" --argjson keys "$PERFSTORE_KEYS" "$PERFSTORE_JQ"'
      def wmean(f): map(select(f != null)) | if length == 0 then null else (map(f * .n) | add) / (map(.n) | add) end;
      ($h[0] | map(select(.t >= $a and .t < $b))) as $hs
      | ($m[0] | map(select(.lvl | . == "green" or . == "yellow" or . == "red")) | sum($a; $b; $m[0]; $keys)) as $day
      | (if $day.n >= ($hs | map(.n) | add // 0) then $day else
          {t: $a, v: 1, tz: $hs[-1].tz, n: ($hs | map(.n) | add), y: ($hs | map(.y) | add), r: ($hs | map(.r) | add),
           lpc: ($hs | wmean(.lpc) | if . == null then null else r2 end), pk: {l: ($hs | map(.pk.l | numbers) | max), s: ($hs | map(.pk.s | numbers) | max), o: ($hs | map(.pk.o | numbers) | max)},
           swap: ($hs | wmean(.swap) | if . == null then null else round end), free: ($hs | nums("free") | min), checks: ($hs | nums("checks") | max),
           g: ($hs | map(. + {w8: .n}) | groups), miss: ([(($b - $a) / 60 | round) - ($hs | map(.n) | add), 0] | max),
           why: ([$hs[].why // {} | to_entries[]] | group_by(.key) | map({key: .[0].key, value: (map(.value) | add)}) | from_entries),
           st: (reduce $keys[] as $k ({}; .[$k] = ($hs | map(select(.st[$k]? != null) | {n, s: .st[$k]}) | if length == 0 then null
             else [(map(.s[0]) | min), (wmean(.s[1]) | r2), (map(.s[2]) | max), null] end)))} end)
      | select(.n > 0) | {t, d: $d} + .' 2>/dev/null)" || line=""
    [ -z "$line" ] || out="$out$line"$'\n'
  done
  perfstore_put daily.jsonl "$(jq -sc . <<<"$out")" "$PERFSTORE_DAYS" "$PERFSTORE_DAYS"
  echo "$today" > "$PERF_DIR/daily.stamp"
}

# perfstore_tick <status JSON>: from perf_tick_main, after the minute line. Reads whole files only once an hour and once a day.
perfstore_tick() {
  local now; now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  perfstore_hours "$now"; perfstore_days "$now"
}

# perfstore_fast <level> <seconds>: while the Mac is not green, a look every 5 seconds until the next run of the agent is due: load and swap
# go to perf/peak.tsv, where the next minute line takes its peaks from. No process list, no jq: a few milliseconds a look.
# DEPLOYS_PERF_FAST_SECS: for how long at most, counted from the start of this run (50; 0 = off, as in test runs).
perfstore_fast() {
  local lvl="$1" secs="${DEPLOYS_PERF_FAST_SECS:-$([ "${DEPLOYS_TESTING:-}" = 1 ] && echo 0 || echo 50)}" every="${DEPLOYS_PERF_FAST_EVERY:-5}" raw prev=""
  [ "$lvl" = yellow ] || [ "$lvl" = red ] || return 0
  case "$secs$every" in *[!0-9]*) return 0 ;; esac; [ "$every" -gt 0 ] || return 0
  while [ $((SECONDS + every)) -le "$secs" ]; do
    sleep "$every"
    raw="$(perf_raw)" || return 0
    # epoch level freepct memMB ncpu load1 load5 load15 swapTotalMB swapUsedMB swapouts pagesize
    awk -v p="$prev" '{ split(p, o, " "); r = (p != "" && $1 > o[1] && $11 >= o[2]) ? ($11 - o[2]) * $12 / 1048576 * 60 / ($1 - o[1]) : 0
      printf "%s\t%.2f\t%d\t%.1f\n", $1, $6 / $5, $10, r }' <<<"$raw" >> "$PERF_DIR/peak.tsv"
    [ -n "$prev" ] || prev="$(awk '{ print $1, $11 }' <<<"$raw")"
  done
}

# perfstore_archive: a copy of what the agent measured, before it is removed. The five newest copies are kept.
perfstore_archive() {
  local d f n=0 old
  d="$PERF_DIR/archive/$(date '+%Y-%m-%d-%H%M%S')"
  ( umask 077; mkdir -p "$d" ) || return 0
  for f in history hourly daily thermal sizes bench battery stacks buildcache causes gate runs journal-load relief-effects; do
    [ ! -s "$PERF_DIR/$f.jsonl" ] || { cp -p "$PERF_DIR/$f.jsonl" "$d/" && n=$((n + 1)); }
  done
  [ ! -d "$PERF_DIR/usage" ] || { cp -Rp "$PERF_DIR/usage" "$d/" && n=$((n + 1)); }
  if [ "$n" = 0 ]; then rmdir "$d" 2>/dev/null; return 0; fi
  for f in "$PERF_DIR/archive"/20*; do [ ! -d "$f" ] || echo "$f"; done | sort -r | sed -n '6,$p' | while IFS= read -r old; do rm -rf "$old"; done
  echo "The measured history is kept: $d"
}
