# shellcheck shell=bash
# lib/x-perf-bench.sh — is this Mac still as fast as it was, and how is its battery?
#
#   deploys perf bench [--pad on|off] [--json]   a fixed load for 50 seconds and its score; only while the Mac is green
#   deploys perf bench history [--json]          the runs so far, the best of 90 days, with and without cooling pad
#   deploys perf bench monthly on|off            the perf agent runs it once a month, on a quiet Mac on mains (off by default)
#   deploys perf battery [--json]                charge cycles and capacity, noted once a week, and whether it drains on mains
#
# The load is the same integer arithmetic every time: 5 seconds on one core, then 45 on all of them (perl, which every Mac has; no
# file is written, no network). score = blocks per second on all cores; single = on one core; keep = the last 10 seconds
# of all cores against the first 10, in %: what heat takes away.
# perf/bench.jsonl {t, score, single, keep, cores, lpc before, ac, lim, os, pad, tc0, tcm, to80, by}: tc0 the temperature before,
# tcm the highest until three minutes after, to80 seconds until 80 °C, from the app's perf/thermal.jsonl. The app logs once
# a minute, so to80 is as coarse; null when it was not reached or not logged. pad: the app's switch, or --pad.
# perf/battery.jsonl {t, cycles, capacityPct}: once a week. Nothing here changes a setting of the Mac.
# Tests: DEPLOYS_PERF_FIXTURE (bench: two lines of blocks per second; iobatt; swvers). Sourced by deploys; uses lib/perf.sh, with_timeout,
# job_lock, perfstore_put, perfwarn_set. Bash 3.2.

# perfbench_load <workers> <seconds>: blocks done in each second by all workers together, in one line.
perfbench_load() {
  with_timeout $(($2 + 10)) perl -MTime::HiRes=time -e '
    my ($n, $s) = @ARGV; my $t0 = time; my (@r, @c);
    for my $i (1 .. $n) { pipe(my $r, my $w) or exit 1; my $p = fork(); defined $p or exit 1;
      if (!$p) { close $r; my (%c, $e); my $x = $i;
          while (($e = time - $t0) < $s) { for (my $k = 0; $k < 20000; $k++) { $x = ($x * 69069 + 12345) & 0x7fffffff } $c{int $e}++ }
          print $w join(" ", map { "$_:$c{$_}" } keys %c), "\n"; close $w; exit 0 }
      close $w; push @r, $r }
    for my $r (@r) { my $l = <$r>; defined $l or exit 1; for (split / /, $l) { my ($a, $b) = split /:/; $c[$a] += $b } }
    1 while wait > 0; print join(" ", map { $_ || 0 } @c), "\n"' "$1" "$2"
}
perfbench_run() {  # perfbench_run <cores>: two lines, one core and all
  if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ]; then cat "$DEPLOYS_PERF_FIXTURE/bench"; return; fi
  perfbench_load 1 5 && perfbench_load "$1" 45
}

# perfbench_score: stdin the two lines: {score, single, keep}. Pure.
perfbench_score() {
  LC_ALL=C awk 'function mean(a, b,   i, s) { s = 0; for (i = a; i <= b; i++) s += $i; return b >= a ? s / (b - a + 1) : 0 }
    NR == 1 && NF { one = mean(1, NF) }
    NR == 2 && NF { all = mean(1, NF); k = NF >= 20 ? 10 : int(NF / 2); f = k ? mean(1, k) : 0; l = k ? mean(NF - k + 1, NF) : 0 }
    END { if (!one || !all) exit 1; printf "{\"score\":%d,\"single\":%d,\"keep\":%s}\n", all + 0.5, one + 0.5, (f ? int(l * 100 / f + 0.5) : "null") }'
}

perfbench_lines() { perfstore_lines "$PERF_DIR/bench.jsonl"; }

# perfbench_fill <now>: the temperatures of the runs that are over for three minutes.
perfbench_fill() {
  local f="$PERF_DIR/bench.jsonl" all
  all="$(perfbench_lines)"
  [ "$(jq --argjson n "$1" 'any(.[]; (has("tcm") | not) and .t < $n - 230)' <<<"$all")" = true ] || return 0
  ( umask 077; jq -c --argjson n "$1" --slurpfile th <(tail -n 12000 "$PERF_DIR/thermal.jsonl" 2>/dev/null | jq -cR 'fromjson? | select(type == "object" and (.t | type) == "number" and (.c | type) == "number") | {t, c}') '
    .[] | if has("tcm") or .t >= $n - 230 then . else .t as $a | [$th[] | select(.t >= $a and .t <= $a + 230)] as $x
      | . + {tcm: ($x | map(.c) | max), to80: ([$x[] | select(.c >= 80) | .t] | min | if . == null then null else . - $a | round end)} end' <<<"$all" > "$f.$$" )
  perfstore_mv "$f"
}

# perfbench_once <hand|monthly> <pad: true, false or nothing>: one run. 1 when it was not possible, with the reason on stderr.
perfbench_once() {
  local now snap raw score cores last th pad line
  snap="$(perf_snapshot)" || { echo "perf: could not read the system figures (sysctl)" >&2; return 1; }
  if [ "$(jq -r .level <<<"$snap")" != green ]; then
    echo "perf bench: only while the Mac is green, else the score says nothing. Now: $(jq -r '"\(.level) (\(.reasons | join("; ")))"' <<<"$snap")" >&2; return 1
  fi
  mkdir -p "$PERF_DIR"
  job_lock "$PERF_DIR/bench.lock" || { echo "perf bench: a run is going on already." >&2; return 1; }
  cores="$(jq -r .load.cores <<<"$snap")"; now="$(perf_now)"
  [ "$1" != hand ] || [ "${json:-0}" = 1 ] || echo "Full load for 50 seconds on $cores cores …" >&2
  raw="$(perfbench_run "$cores")" || raw=""
  job_unlock "$PERF_DIR/bench.lock"
  score="$(perfbench_score <<<"$raw")" || { echo "perf bench: the load did not run to its end." >&2; return 1; }
  last="$(tail -n 1 "$PERF_DIR/history.jsonl" 2>/dev/null | jq -c --argjson n "$now" 'select((.t | type) == "number" and .t > $n - 300)' 2>/dev/null)" || last=""
  th="$(tail -n 5 "$PERF_DIR/thermal.jsonl" 2>/dev/null | jq -cRn --argjson n "$now" '[inputs | fromjson? | select((.t | type) == "number" and .t > $n - 300 and .t <= $n)] | last // {}' 2>/dev/null)" || th=""
  [ -n "$th" ] || th='{}'; [ -n "$last" ] || last='{}'
  pad="${2:-}"; [ -n "$pad" ] || pad="$(jq -r '.pad | if type == "boolean" then . else null end' <<<"$th")"
  line="$(jq -nc --argjson t "$now" --argjson s "$score" --argjson snap "$snap" --argjson h "$last" --argjson th "$th" --argjson pad "$pad" --arg by "$1" \
    --arg os "$(perf_src swvers sw_vers -productVersion)" '{t: $t, n: 1} + $s + {cores: $snap.load.cores, lpc: $snap.load.perCore, ac: $h.ac, lim: $h.lim, os: (if $os == "" then null else $os end), pad: $pad, tc0: ($th.c // null), by: $by}')"
  perfstore_put bench.jsonl "[$line]" 500 3650
  printf '%s\n' "$line"
}

# perfbench_report <now>: {runs, last, best90, pctOfBest, pad: {with, without}}.
perfbench_report() {
  perfbench_lines | jq -c --argjson now "$1" '
    def med: sort | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
    def side: {runs: length, score: (map(.score) | med), keep: (map(.keep | numbers) | med), maxC: (map(.tcm | numbers) | med), to80: (map(.to80 | numbers) | med)};
    . as $r | (map(select(.t > $now - 90 * 86400)) | max_by(.score)) as $b
    | {runs: $r, last: $r[-1], best90: $b, pctOfBest: (if $b == null then null else $r[-1].score * 100 / $b.score | round end),
       pad: {with: ($r | map(select(.pad == true)) | side), without: ($r | map(select(.pad == false)) | side)}}'
}

perfbench_print() {  # stdin: perfbench_report
  jq -r '
    def temp: if . == null then "–" else "\(round) °C" end;
    def pad: if .pad == true then "with pad" elif .pad == false then "no pad" else "" end;
    if .last == null then "No run yet. deploys perf bench takes 50 seconds." else
      "Score \(.last.score) (one core \(.last.single)); \(.last.keep // "–") % left at the end of the run" + (if .last.tc0 then ", \(.last.tc0 | temp) before" else "" end),
      (if (.runs | length) < 2 then "The first run: the next ones are compared with it."
       elif .pctOfBest >= 95 then "As fast as the best of 90 days (\(.best90.score), \(.pctOfBest) %)."
       else "\(100 - .pctOfBest) % under the best of 90 days (\(.best90.score) on \(.best90.t | strflocaltime("%Y-%m-%d")))." + (if .last.lpc >= 0.3 then " Other programs were busy during this run." elif .last.ac == 0 then " It ran on battery." elif .last.os != .best90.os then " macOS was \(.best90.os // "?") then, \(.last.os // "?") now." else "" end) end),
      "", "RUNS", (.runs[-12:][] | "  \(.t | strflocaltime("%Y-%m-%d %H:%M"))  \(.score | tostring | . + "        " | .[:8]) keeps \(.keep // "–") %  max \(.tcm | temp)" + (if .to80 then ", 80 °C after about \(.to80) s" else "" end) + (pad | if . == "" then "" else "  \(.)" end)),
      (if .pad.with.runs >= 2 and .pad.without.runs >= 2 then "", "COOLING PAD (medians)",
        "  with:    score \(.pad.with.score), keeps \(.pad.with.keep // "–") %, max \(.pad.with.maxC | temp) (\(.pad.with.runs) runs)", "  without: score \(.pad.without.score), keeps \(.pad.without.keep // "–") %, max \(.pad.without.maxC | temp) (\(.pad.without.runs) runs)"
       else "", "Cooling pad: two runs with it and two without (--pad on, --pad off, or the switch in the app) show whether it helps." end) end'
}

perfbench_main() {
  local usage="Usage: deploys perf bench [--pad on|off] | history | monthly on|off [--json]" pad="" now line rep sub=run
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --pad) case "${2:-}" in on) pad=true ;; off) pad=false ;; *) echo "$usage" >&2; return 2 ;; esac; shift ;;
      history) sub=history ;;
      monthly) case "${2:-}" in on|off) ;; *) echo "$usage" >&2; return 2 ;; esac
        perfbench_set "$([ "$2" = on ] && echo true || echo false)" && echo "Monthly benchmark: $2.$([ "$2" = off ] || echo " The perf agent runs it for 50 seconds, on mains and while little else runs.")"; return ;;
      *) echo "$usage" >&2; return 2 ;;
    esac
    shift
  done
  now="$(perf_now)"
  if [ "$sub" = run ]; then line="$(perfbench_once hand "$pad")" || return 1; fi
  perfbench_fill "$now"
  rep="$(perfbench_report "$now")" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rep"; else perfbench_print <<<"$rep"; fi
}
perfbench_set() {
  local cur='{}'
  json_keep "$PERF_CONF"
  [ ! -s "$PERF_CONF" ] || cur="$(cat "$PERF_CONF")"
  jq --argjson v "$1" '.bench = ((.bench // {}) + {monthly: $v})' <<<"$cur" | atomic_write "$PERF_CONF"
}

# perfbench_tick <status JSON>: the monthly run, when it was switched on: 30 days after the last one, on a Mac that was quiet for ten minutes
# and is on mains (or has no battery). A try that fails is made again a day later.
perfbench_tick() {
  local now
  [ "$(jq -r '(.bench // {}).monthly == true' "$PERF_CONF" 2>/dev/null)" = true ] || return 0
  now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  [ $((now - $(perf_stamp bench.stamp))) -ge 86400 ] || return 0
  [ "$(perfbench_lines | jq --argjson n "$now" '(.[-1].t // 0) < $n - 30 * 86400')" = true ] || return 0
  tail -n 10 "$PERF_DIR/history.jsonl" 2>/dev/null | jq -se --argjson n "$now" 'length == 10 and all(.[]; .t > $n - 780 and .lvl == "green" and .lpc < 0.3 and .ac != 0)' >/dev/null 2>&1 || return 0
  ! job_locked "$CONFIG_DIR/locks/agent-perf-upkeep" || return 0   # the upkeep beside it would cost points; the next minute tries again
  echo "$now" > "$PERF_DIR/bench.stamp"
  if perfbench_once monthly "" >/dev/null 2>&1; then perf_log "bench: monthly run"; else perf_log "bench: the monthly run was not possible"; fi
}

# --- the battery ---

# perfbat_read: {cycles, capacityPct, chargePct, mains, watts} or nothing on a Mac without a battery.
perfbat_read() {
  perf_src iobatt ioreg -r -d 1 -w 0 -c AppleSmartBattery | LC_ALL=C awk '
    match($0, /^[ |]*"[A-Za-z]+" = /) { k = $0; sub(/^[ |]*"/, "", k); sub(/".*/, "", k); B[k] = substr($0, RSTART + RLENGTH) }
    function n(v) { return v ~ /^[0-9]+$/ ? v + 0 : "" }
    END { if (n(B["CurrentCapacity"]) == "") exit
      # MaxCapacity is a percentage on Apple silicon and mAh on Intel; AppleRawMaxCapacity is mAh on both.
      m = n(B["AppleRawMaxCapacity"]); if (m == "" && n(B["MaxCapacity"]) > 100) m = n(B["MaxCapacity"])
      d = n(B["DesignCapacity"]); mx = n(B["MaxCapacity"]) > 0 ? B["MaxCapacity"] : 100
      printf "{\"cycles\":%s,\"capacityPct\":%s,\"chargePct\":%d,\"mains\":%s}\n", (n(B["CycleCount"]) == "" ? "null" : B["CycleCount"]), (m != "" && d > 0 ? int(m * 100 / d + 0.5) : "null"), B["CurrentCapacity"] * 100 / mx, (B["ExternalConnected"] == "Yes" ? "true" : "false") }'
}

perfbat_tick() {  # perfbat_tick <status JSON>: once a week
  local now b; now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  [ $((now - $(perf_stamp battery.stamp))) -ge 604800 ] || return 0
  echo "$now" > "$PERF_DIR/battery.stamp"
  b="$(perfbat_read)"; [ -n "$b" ] || return 0
  perfstore_put battery.jsonl "[$(jq -c --argjson t "$now" '{t: $t, n: 1, cycles, capacityPct}' <<<"$b")]" 520 3650
}

perfbat_main() {
  local b out now
  [ "$#" = 0 ] || { echo "Usage: deploys perf battery [--json]" >&2; return 2; }
  b="$(perfbat_read)"; now="$(perf_now)"
  if [ -z "$b" ]; then if [ "${json:-0}" = 1 ]; then echo '{"battery":null}'; else echo "This Mac has no battery."; fi; return 0; fi
  out="$(jq -nc --argjson b "$b" --argjson h "$(perfstore_lines "$PERF_DIR/battery.jsonl")" --argjson l "$(tail -n 15 "$PERF_DIR/history.jsonl" 2>/dev/null | jq -cRn --argjson n "$now" '[inputs | fromjson? | select((.t | type) == "number" and .t > $n - 1200)]')" '
    {battery: $b, drainsOnMains: ($l | map(select((.bw | type) == "number" and .ac != null)) | if length < 10 then null else (map(select(.ac == 1 and .bw <= -2)) | length) >= length * 0.8 end), weeks: $h}
    | .perYear = (if ($h | length) >= 2 and $h[-1].t - $h[0].t >= 28 * 86400 and $h[0].capacityPct != null and $h[-1].capacityPct != null then (($h[-1].capacityPct - $h[0].capacityPct) * 365 * 86400 / ($h[-1].t - $h[0].t) | round) else null end)')" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '"Battery: \(.battery.cycles // "–") charge cycles, \(.battery.capacityPct // "–") % of its first capacity left; now \(.battery.chargePct) %, \(if .battery.mains then "on mains" else "on battery" end)",
    (if .drainsOnMains then "It drains although the Mac is on mains: the charger or cable gives too little for this load." else empty end),
    (if .perYear != null then "At the pace so far about \(.perYear) points of capacity a year (estimate)." else empty end),
    (if (.weeks | length) > 1 then "", "EACH WEEK", (.weeks[-12:][] | "  \(.t | strflocaltime("%Y-%m-%d"))  \(.cycles // "–") cycles  \(.capacityPct // "–") %") else empty end)' <<<"$out"
}
