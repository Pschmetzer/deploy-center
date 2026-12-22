# shellcheck shell=bash
# lib/x-perf-balance.sh — what the protection of the Mac brought, and whether its limits fit.
#
#   deploys perf balance [--days 7] [--json]     stopped processes and dev servers, paused and quit apps and what it brought,
#                                                MCP servers nobody uses, processes that kept a core busy, the share of the night
#   deploys perf calibrate [--days 14] [--json]  how much slower check runs were on a yellow or red Mac; limits that would fit
#
# Sources, all in the config folder: perf/clean.log (reap, shed, finished, pause, cpuhog; what was stopped, with its memory;
# shed-stopped.tsv keeps a day only, the log has the same stops for longer), perf/relief-history.json (the app: the last 50
# pauses and quits), perf/mcp-usage.tsv through `perf mcp`, perf/gate-min.tsv (brake), perf/runs.jsonl (check runs).
# relief-history.json has only the load before. Ten minutes after each entry perfbal_tick notes once, in perf/relief-effects.jsonl
# (90 days), the load three to five minutes after it (minute history) and whether the app was started again within 10 minutes.
# Reads and counts only: nothing is stopped, no limit is changed. An effect is what happened afterwards, not proof of the cause.
# Sourced by deploys; uses lib/perf.sh, perfuse_* (lib/x-perf-usage.sh), perf_mcp_report, nq_conf, perfgate_minutes, perfat_stamp. Bash 3.2.

perfbal_tick() {
  local now f="$PERF_DIR/relief-history.json" out="$PERF_DIR/relief-effects.jsonl" new ps
  now="$(perf_now)"
  [ -s "$f" ] || return 0
  new="$(perfuse_lines relief-effects.jsonl at 0 | jq -c --slurpfile r "$f" --argjson n "$now" '(map({key: "\(.at)|\(.name)", value: true}) | from_entries) as $d
    | [$r[0][]? | select((.at | type) == "number" and .at <= $n - 600 and .at > $n - 86400) | select($d["\(.at)|\(.name)"] | not)]' 2>/dev/null)" || return 0
  case "$new" in ''|'[]') return 0 ;; esac
  # When every program that runs now was started: "epoch<TAB>command". Only for this look, nothing of it is kept.
  ps="$(perf_src ps-usage ps -axo pid=,ppid=,rss=,time=,etime=,args= | awk -v now="$now" '
    function secs(t,   d, n, a, i, s) { d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
      n = split(t, a, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + a[i]; return s + d * 86400 }
    { e = secs($5); a = $0; for (i = 1; i <= 5; i++) sub(/^[ \t]*[^ \t]+/, "", a); if (match(a, /\/[^\/]*\.app\//)) printf "%d\t%s\n", now - e, substr(a, RSTART + 1, RLENGTH - 6) }')" || ps=""
  ( umask 077; perf_history_lines $((now - 90000)) "$now" | jq -sc --argjson r "$new" --arg ps "$ps" '
    . as $h | ($ps | split("\n") | map(split("\t") | select(length == 2) | {s: (.[0] | tonumber), n: .[1]})) as $p
    | $r[] | . as $e | ([$h[] | select(.t >= $e.at + 180 and .t <= $e.at + 300 and .lpc != null)] | first) as $a
    | {at, action, kind, name, mb, lb: .loadBefore, la: ($a.lpc? // null), fb: (.freeBefore // null), fa: ($a.free? // null),
       again: (if .action == "quitApp" then any($p[]; .n == $e.name and .s > $e.at and .s <= $e.at + 600) else null end)}' >> "$out" )
  perfuse_prune relief-effects.jsonl at $((now - 90 * 86400))
}

# perfbal_log <from>: the stops in clean.log since then, one JSON line each: {what, mb} or, for a busy core, {what, name, min}.
perfbal_log() {
  cat "$PERF_DIR/clean.log.1" "$PERF_DIR/clean.log" 2>/dev/null \
    | awk -v a="$(perfat_stamp "$1")" 'substr($0, 1, 19) >= a && ($3 == "reap:" || $3 == "shed:" || $3 == "finished:" || $3 == "cpuhog:" || $3 == "pause:")' \
    | jq -cR 'capture("^[0-9-]{10} [0-9:]{8} (?<w>[a-z]+): (?<x>.*)$") | . as $l | {what: .w} as $o
      # Everything before the folder and the command: a command may hold a figure of its own.
      | ($l.x | split(", in ")[0]) as $x
      | if .w == "cpuhog" then $o + {name: ($x | sub(" \\([0-9]+\\) has used .*$"; "")), min: ($x | capture("for (?<m>[0-9]+) min").m | tonumber)}
        elif .w == "pause" then ($x | select(startswith("STOP")) | $o + {})
        else ($x | select(startswith("stopped ")) | $o + {mb: ([scan("([0-9]+) MB")[0] | tonumber] | last // 0), what: (if $l.w == "reap" and ($l.x | test("^stopped [0-9]+ [^(]*\\(orphan")) then "orphan" else $l.w end)}) end' 2>/dev/null
}

perfbal_json() {  # perfbal_json <days>
  local now from mcp win
  now="$(perf_now)"; from=$((now - $1 * 86400))
  mcp="$(perf_mcp_report "$1" 2>/dev/null | jq -c '[.servers[] | select(.calls == 0) | {name, mb, sessions, processes}]' 2>/dev/null)" || mcp='[]'
  win="$(nq_conf 2>/dev/null | jq -r .window)" || win="01:00-06:00"
  { perfbal_log "$from" | jq -sc .; perfuse_lines relief-effects.jsonl at "$from"; perfgate_minutes "$from"; perfuse_lines runs.jsonl s "$from"; } \
    | jq -sc --argjson days "$1" --argjson mcp "${mcp:-[]}" --arg win "${win:-01:00-06:00}" "$PERFUSE_JQ"'
    .[0] as $l | .[1] as $e | .[2] as $m | (.[3] | map(select((.part | not) and (.cpu | type) == "number"))) as $r
    | def stops($w): $l | map(select(.what == $w)) | {stopped: length, gb: ((map(.mb // 0) | add // 0) / 1024 | r1)};
      def avg(f): map(f) | map(numbers) | if length == 0 then null else (add / length | r2) end;
      ($win | split("-") | map(split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber))) as [$a, $b]
    | def night: localtime | (.[3] * 60 + .[4]) | if $a <= $b then . >= $a and . < $b else . >= $a or . < $b end;
      {days: $days, reap: stops("reap"), orphans: stops("orphan"), shed: stops("shed"), finished: stops("finished"),
       pausedRuns: ($l | map(select(.what == "pause")) | length), brakePausedMin: ($m | map(select(.b == 1)) | length),
       cpuHogs: ($l | map(select(.what == "cpuhog")) | group_by(.name) | map({name: .[0].name, times: length, longestMin: (map(.min) | max)}) | sort_by(-.times, .name)),
       relief: {actions: ($e | length), gb: (($e | map(.mb // 0) | add // 0) / 1024 | r1),
         apps: ($e | group_by(.name) | map({name: .[0].name, times: length, meanMB: (avg(.mb) | if . == null then null else round end),
             loadChange: avg(if .lb != null and .la != null then .la - .lb else null end), freePctChange: avg(if .fb != null and .fa != null then .fa - .fb else null end),
             reopened: (map(select(.again == true)) | length)}) | sort_by(-.times, .name))},
       unusedMcp: ($mcp | sort_by(-.mb)),
       night: {window: $win, runs: ($r | map(select(.s | night)) | length), ofRuns: ($r | length),
         cpuPct: (($r | map(.cpu) | add // 0) as $all | if $all == 0 then null else (($r | map(select(.s | night) | .cpu) | add // 0) * 100 / $all | round) end)}}'
}

perfbal_main() {
  local days=7 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(perfuse_days "${2:-}" 35)" || { echo "--days takes 1 to 35" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf balance [--days 7] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  perfbal_tick || true
  out="$(perfbal_json "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'
    def sg: if . == null then "–" elif . > 0 then "+\(.)" else tostring end;
    def st($l): "  \($l): \(.stopped)" + (if .stopped > 0 then ", about \(.gb) GB" else "" end);
    "WHAT THE PROTECTION DID, \(.days) DAYS",
    (.reap | st("hung check runs stopped")), (.orphans | st("left-over process trees stopped")), (.shed | st("dev servers stopped under pressure")), (.finished | st("dev servers of finished work stopped")),
    "  check runs paused: \(.pausedRuns) times; load brake off by hand: \(.brakePausedMin) min",
    (if .relief.actions > 0 then "", "  RELIEF: \(.relief.actions) times, about \(.relief.gb) GB (what happened afterwards, not proof of the cause)",
      (.relief.apps[:10][] | "    \(.name): \(.times)x, \(.meanMB // "–") MB, load \(.loadChange | sg) per core, free memory \(.freePctChange | sg) points"
        + (if .reopened > 0 then ", opened again within 10 min \(.reopened)x" else "" end)) else empty end),
    (if (.cpuHogs | length) > 0 then "", "  KEPT A CORE BUSY", (.cpuHogs[:5][] | "    \(.name): \(.times)x, up to \(.longestMin) min") else empty end),
    (if (.unusedMcp | length) > 0 then "", "  MCP SERVERS RUNNING, NOT USED IN \(.days) DAYS (deploys perf mcp)", (.unusedMcp[:8][] | "    \(.name): \(.mb) MB in \(.sessions) session\(if .sessions == 1 then "" else "s" end)") else empty end),
    "", "  night window \(.night.window): \(.night.runs) of \(.night.ofRuns) check runs" + (if .night.cpuPct == null then "" else ", \(.night.cpuPct) % of their CPU time" end)' <<<"$out"
}

# perfcal_json <days>: every run against the median of the green runs of the same kind in the same folder (3 or more of them).
# Slow is over 1.5 times that. The limit suggested is the lowest load at which, and above which, at least half of the runs were slow.
perfcal_json() {
  local now; now="$(perf_now)"
  perfuse_lines runs.jsonl s $((now - $1 * 86400)) | jq -c --argjson days "$1" --argjson c "$(perf_conf)" "$PERFUSE_JQ"'
    map(select((.part | not) and (.d | type) == "number" and .d > 0 and .lvl != null)) as $r
    | [$r | group_by([.k, .dir])[] | (map(select(.lvl == "green") | .d) | select(length >= 3) | med) as $b | .[] | {lvl, lpc, x: (.d / $b)}] as $x
    | def slow($f): if length == 0 then null else ((map(select(.x > $f)) | length) * 100 / length | round) end;
      # In steps of half a load per core: 3 runs at that load (up to 1 more) and 5 from there on, both at least half slow. Without
      # the first, the slow runs at a high load would drag the limit down to loads that slowed nothing.
      def limit($f): [range(1; 13) | . / 2] | map(. as $l | ($x | map(select(.lpc != null and .lpc >= $l))) as $o | ($o | map(select(.lpc < $l + 1))) as $here
          | select(($here | length) >= 3 and ($here | slow($f)) >= 50 and ($o | length) >= 5 and ($o | slow($f)) >= 50) | $l) | first // null;
      limit(1.5) as $y | limit(3) as $red
    | {days: $days, runs: ($r | length), compared: ($x | length),
       levels: (["green", "yellow", "red"] | map(. as $l | ($x | map(select(.lvl == $l))) as $o | {level: $l, runs: ($o | length), slowPct: ($o | slow(1.5)), medianFactor: ($o | map(.x) | med | if . == null then null else r2 end)})),
       limits: {maxLoadPerCore: $c.maxLoadPerCore, redLoadPerCore: $c.redLoadPerCore},
       suggest: {maxLoadPerCore: (if $y != null and $y != $c.maxLoadPerCore then $y else null end),
                 redLoadPerCore: (if $red != null and $red != $c.redLoadPerCore and $red > ($y // 0) then $red else null end)}}'
}

perfcal_main() {
  local days=14 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(perfuse_days "${2:-}" "$PERFUSE_KEEP_DAYS")" || { echo "--days takes 1 to $PERFUSE_KEEP_DAYS" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf calibrate [--days 14] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  out="$(perfcal_json "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r '
    if .compared == 0 then "Not enough check runs yet: a kind of command needs three runs in the same folder on a green Mac to compare with (\(.runs) runs seen in \(.days) days)." else
    "DO THE LIMITS FIT? \(.compared) check runs of \(.days) days, against the usual time of the same command in the same folder",
    (.levels[] | select(.runs > 0) | "  started on \(.level): \(.runs) runs, \(.slowPct) % slow (over 1.5 times), median x\(.medianFactor)"),
    (if .suggest.maxLoadPerCore then "  suggestion: maxLoadPerCore \(.suggest.maxLoadPerCore) (now \(.limits.maxLoadPerCore)): from there on at least half of the runs were slow" else "  maxLoadPerCore \(.limits.maxLoadPerCore): no other value suggested" end),
    (if .suggest.redLoadPerCore then "  suggestion: redLoadPerCore \(.suggest.redLoadPerCore) (now \(.limits.redLoadPerCore)): from there on half took three times as long" else empty end),
    (if .suggest.maxLoadPerCore or .suggest.redLoadPerCore then "  Only a suggestion: the limits are yours to set in ~/.config/deploys/perf.json." else empty end) end' <<<"$out"
}
