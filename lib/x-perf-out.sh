# shellcheck shell=bash
# lib/x-perf-out.sh — the load of the Mac for others: Prometheus, Claude Code sessions, the evening and the weekly report.
#
#   deploys perf metrics            the figures in Prometheus' text format (node_exporter's textfile collector)
#   deploys perf advice [--json]    a full test run now or later, and why
#
# metrics has fixed names and labels only (level, owner): no session, project, app or folder. It reads the files the perf agent
# writes and measures nothing itself; without the agent there is only deploycenter_mac_up 0.
# perfout_day (three lines in `deploys evening`) and perfout_week (one part of `deploys report`) print nothing without figures.
# The minutes per level come from perf/usage/<day>.json (.min, counted by the agent): the minute history ends after a day.
# Sourced by deploys; uses lib/perf.sh, perf_history_lines, perfuse_* and perfgate_json. Reads only. Bash 3.2.

perfout_metrics() {
  local now st h g u
  now="$(perf_now)"
  st="$(jq -c 'select(type == "object" and (.time | type) == "number")' "$PERF_DIR/status.json" 2>/dev/null)" || st=""
  [ -n "$st" ] || st=null
  h="$(perf_history_lines $((now - 86400)) "$now" | jq -sc 'group_by(.lvl) | map({key: .[0].lvl, value: length}) | from_entries')" || h=""
  g="$(perfuse_lines gate.jsonl t $((now - 86400)))" || g=""
  u="$(jq -c '.cpu // {}' "$PERF_DIR/usage/$(perfuse_day "$now").json" 2>/dev/null)" || u=""
  [ -n "$h" ] || h='{}'; [ -n "$g" ] || g='[]'; [ -n "$u" ] || u='{}'
  jq -nr --argjson now "$now" --argjson s "$st" --argjson h "$h" --argjson g "$g" --argjson u "$u" '
    def m($n; $help; $rows): ($rows | map(select(.[1] != null))) as $r | if ($r | length) == 0 then empty else
      "# HELP deploycenter_mac_\($n) \($help)", "# TYPE deploycenter_mac_\($n) gauge", ($r[] | "deploycenter_mac_\($n)\(.[0]) \(.[1])") end;
    def one($n; $help; $v): m($n; $help; [["", $v]]);
    def b: if . == null then null elif . then 1 else 0 end;
    def bytes: if . == null then null else . * 1048576 end;
    one("up"; "1 when the perf agent wrote its status in the last 5 minutes."; ($s != null and $s.time > $now - 300) | b),
    (if $s == null then empty else
      one("status_timestamp_seconds"; "When the status was written, in Unix time."; $s.time),
      m("level"; "1 for the level the Mac is at, 0 for the others."; ["green", "yellow", "red"] | map(["{level=\"\(.)\"}", (. == $s.level | b)])),
      one("load_per_core"; "Load average of one minute per core."; $s.load.perCore?),
      one("memory_free_percent"; "Free memory as the kernel counts it."; $s.memory.freePct?),
      one("swap_used_bytes"; "Swap in use."; $s.swap.usedMB? | bytes),
      one("swapout_bytes_per_minute"; "Written to swap per minute."; $s.swap.swapoutMBPerMin? | bytes),
      one("disk_free_bytes"; "Free disk of the home folder."; $s.disk.freeGB? | if . == null then null else . * 1073741824 | round end),
      one("claude_sessions"; "Open Claude Code sessions."; $s.claudeSessions?),
      one("checks_running"; "Heavy checks running."; $s.checks.running?),
      one("checks_weight"; "Their weight for the load brake."; $s.checks.weight?),
      one("checks_cap"; "The cap of the load brake."; $s.checks.cap?),
      one("may_start"; "1 when a heavy command may start now."; $s.admit | b) end),
    (if ($h | length) == 0 then empty else m("minutes_24h"; "Minutes at each level in the last 24 hours."; ["green", "yellow", "red"] | map(["{level=\"\(.)\"}", ($h[.] // 0)])) end),
    (if ($u | length) == 0 then empty else m("cpu_today_seconds"; "CPU time today by owner."; ["claude", "deploycenter", "other"] | map(["{owner=\"\(.)\"}", ($u[.] // 0)])) end),
    (if ($g | length) == 0 then empty else
      one("gate_commands_24h"; "Heavy commands that reached the load brake in 24 hours."; $g | length),
      one("gate_waited_24h"; "Of these, how many waited."; $g | map(select(.w >= 2)) | length),
      one("gate_refused_24h"; "Of these, how many did not start (exit 75)."; $g | map(select(.r == "refused")) | length),
      one("gate_wait_seconds_24h"; "Time they waited, added up."; $g | map(.w | numbers) | add // 0) end)'
}

# perfout_advice_from <status JSON> <runs JSON array> <gate JSON array>: pure. Full tests start a pool of (cores - 1) / 4, as `perf wait --pool`.
perfout_advice_from() {
  jq -nc --argjson s "$1" --argjson r "$2" --argjson g "$3" "$PERFUSE_JQ"'
    ($s.checks.weight // $s.checks.running // 0) as $w | ([1, ($s.load.cores - 1) / 4] | max) as $e
    | ($w == 0 or $w + $e <= $s.checks.cap) as $fits
    | ($r | map(select((.part | not) and (.k | split("+") | any(istest))) | .d) | med) as $test
    | ($g | map(select(.k == "pool" and .w >= 2) | .w) | med) as $wait
    | {fullTests: (if $s.admit and $fits then "now" else "later" end), level: $s.level, loadPerCore: $s.load.perCore,
       why: (if $s.admit | not then ($s.hold | join("; ")) elif $fits | not then "\($s.checks.running) heavy checks run already (weight \($w | r2) of \($s.checks.cap)), a full run does not fit next to them"
         else "the Mac has room" + (if $s.level != "green" then ", though it is \($s.level)" else "" end) end),
       oneTestFile: (if $s.level == "red" then "later" else "now" end),
       usualTestRunS: (if $test then ($test | round) else null end), usualWaitS: (if $wait then ($wait | round) else null end),
       instead: (if $s.admit and $fits then [] elif $s.level == "red" then ["wait some minutes, do not retry at once", "run it in a cloud session", "queue it for the night: deploys night-queue add -- <command>"]
         else ["run only the test files you touched", "or let it wait for room: deploys perf gate --pool -- <command>"] end)}'
}

perfout_advice_main() {
  local now s out
  [ "$#" = 0 ] || { echo "Usage: deploys perf advice [--json]" >&2; return 2; }
  now="$(perf_now)"
  s="$(perf_snapshot)" && [ -n "$s" ] || { echo "perf: could not read the system figures (sysctl)" >&2; return 1; }
  out="$(perfout_advice_from "$s" "$(perfuse_lines runs.jsonl s $((now - 14 * 86400)))" "$(perfuse_lines gate.jsonl t $((now - 14 * 86400)))")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'"Full tests: \(.fullTests) (\(.why)).", (if .oneTestFile == "now" and .fullTests == "later" then "One test file: now." else empty end),
    (if .usualTestRunS then "A test run usually takes \(.usualTestRunS | mins)." else empty end), (if .fullTests == "later" and .usualWaitS then "The wait is usually \(.usualWaitS | mins)." else empty end),
    (.instead[] | "  - \(.)")' <<<"$out"
}

# perfout_day_json: today for the evening report; "null" without figures.
perfout_day_json() {
  local now day0 u g c
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else perf_now; fi)"
  u="$(jq -c 'select(type == "object")' "$PERF_DIR/usage/$(perfuse_day "$now").json" 2>/dev/null)" || u=""
  [ -n "$u" ] || { echo null; return 0; }
  day0="$(perf_day_start "$(perfuse_day "$now")")" || { echo null; return 0; }
  g="$(perfuse_lines gate.jsonl t "$day0")" || g='[]'; c="$(perfuse_lines causes.jsonl t "$day0")" || c='[]'
  jq -nc --argjson u "$u" --argjson g "$g" --argjson c "$c" '
    ($u.cpu // {} | map(. // 0) | add // 0) as $all
    | {redMin: ($u.min.red // 0), yellowMin: ($u.min.yellow // 0), greenMin: ($u.min.green // 0),
       cause: ($c | group_by(.key) | max_by(length) | if . == null then null else .[-1].what end),
       gate: {commands: ($g | length), waited: ($g | map(select(.w >= 2)) | length), lostMin: ($g | map(.w | numbers) | add // 0 | . / 60 | round), refused: ($g | map(select(.r == "refused")) | length)},
       cpuMin: ($all / 60 | round), otherSharePct: (if $all == 0 then null else (($u.cpu.other // 0) * 100 / $all | round) end),
       top: ([$u.sessions // {} | .[] | select(.cpu > 0)] | max_by(.cpu) | if . == null then null else {title: (.title // "" | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80]), folder: (.dir // ""), cpuMin: (.cpu / 60 | round)} end)}'
}

# perfout_day: stdin is the evening JSON; its three lines about the Mac, or nothing.
perfout_day() {
  jq -r '.mac // empty | "  This Mac: \(.redMin) min red, \(.yellowMin) min yellow" + (if .cause then ", mostly \(.cause)" else "" end),
    "  Load brake: \(.gate.waited) of \(.gate.commands) heavy commands waited, \(.gate.lostMin) min in all" + (if .gate.refused > 0 then ", \(.gate.refused) not started" else "" end),
    "  Most Mac time: " + (if .top then "\(if .top.title == "" then "(no title)" else .top.title end) (\(.top.folder), \(.top.cpuMin) min CPU)" else "no Claude Code session" end) + (if .otherSharePct != null then "; \(.otherSharePct) % was neither Claude nor Deploy Center" else "" end)'
}

# perfout_week_json <days>: per day of the last week and the week before it (the day files are kept 35 days); "null" without
# figures. Always whole weeks: a month's report shows its last one. Figures only, a report is passed on.
perfout_week_json() {
  local now noon i f rows="" d
  now="$(perf_now)"; noon=$(( $(perf_day_start "$(perfuse_day "$now")") + 43200 ))
  i=13; while [ "$i" -ge 0 ]; do
    d="$(perfuse_day $((noon - i * 86400)))"; f="$PERF_DIR/usage/$d.json"
    [ ! -s "$f" ] || rows="$rows$(jq -c --arg d "$d" --argjson i "$i" 'select(type == "object") | {i: $i, day: $d, red: (.min.red // 0), yellow: (.min.yellow // 0), cpu: ((.cpu // {} | map(. // 0) | add // 0) / 60 | round)}' "$f" 2>/dev/null)"$'\n'
    i=$((i - 1))
  done
  jq -sc 'def sum: {days: length, redMin: (map(.red) | add // 0), yellowMin: (map(.yellow) | add // 0), cpuMin: (map(.cpu) | add // 0)};
    if length == 0 then null else (map(select(.i < 7)) | sum) + {perDay: map(select(.i < 7) | {day, redMin: .red, yellowMin: .yellow, cpuMin: .cpu}), previous: (map(select(.i >= 7)) | sum)} end' <<<"$rows"
}

# perfout_week <text|md>: stdin is the report JSON; its part about the Mac, or nothing.
perfout_week() {
  jq -r --arg f "$1" '.mac // empty
    | def h: "\(. / 60 * 10 | round / 10) h";
      def before(g): if .previous.days == 0 then "" else " (\(.previous | g) the week before)" end;
      "\(.redMin) min red\(before(.redMin)), \(.yellowMin) min yellow\(before(.yellowMin)), \(.cpuMin | h) CPU time\(before(.cpuMin | h))" as $s
    | if $f == "md" then "", "Load of this Mac, last 7 days: \($s)."
      else "  This Mac, last 7 days — \($s)", "    red minutes per day: " + (.perDay | map("\(.day[8:10])/\(.day[5:7]) \(.redMin)") | join(" · ")) end'
}
