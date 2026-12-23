# shellcheck shell=bash
# lib/x-perf-level.sh — a level that does not flicker, and a check of our figures against top.
#
#   deploys perf selftest [--json]   our load, CPU, compressor, swap-outs, processes and memory next to what top says; exit 1 when one is off
#
# The level of perf/status.json, of the history and of `deploys perf status` changes only after two equal readings of the agent
# (a minute apart), so one build's spike does not turn the menu bar yellow and back. Red caused by memory (kernel pressure, swap,
# under 10 % free) counts at once. When two readings in a row are off the shown level on the same side but not equal (yellow, then
# red), the nearer one of the two is shown. status.json keeps the reading itself: levelRaw and reasonsRaw; the minute line: lr.
# The load brake, `admit` and `hold` go by the reading alone and are not touched here (perf_snapshot).
# perf/level.json {t, level, reasons, raw}: what is shown and the reading before. Older than three minutes it says nothing.
# Sourced by deploys; uses lib/perf.sh, perfsense_read and perfsense_parse (lib/x-perf-sense.sh), with_timeout. Bash 3.2.

# perflevel_apply <status JSON> <level.json or {}> [view]: the status with the shown level. view: not a reading of the agent, so it
# never counts as the second one. Pure.
perflevel_apply() {
  local p="${2:-}"; [ -n "$p" ] || p="{}"
  jq -c --argjson p "$p" --arg v "${3:-}" '
    def n: {green: 0, yellow: 1, red: 2}[. // ""] // null;
    .level as $raw | .reasons as $why | ($raw | n) as $r | ($p.level | n) as $s | ($p.raw | n) as $b
    | ($r == null or $s == null or $b == null or (($p.t | type) != "number") or .time - $p.t > 180 or .time < $p.t) as $fresh
    | ($raw == "red" and any($why[]; startswith("load ") | not)) as $memory
    | (if $fresh or $memory or $r == $s then $raw
       elif $v != "" then $p.level
       elif $r > $s and $b > $s then (if $b < $r then $p.raw else $raw end)
       elif $r < $s and $b < $s then (if $b > $r then $p.raw else $raw end)
       else $p.level end) as $lvl
    | . + {level: $lvl, levelRaw: $raw, reasonsRaw: $why,
           reasons: (if $lvl == $raw then $why elif $lvl == "green" then [] elif $lvl == $p.level then ($p.reasons // []) else $why end)}' <<<"$1"
}
perflevel_read() { jq -c 'if type == "object" then . else {} end' "$PERF_DIR/level.json" 2>/dev/null || echo '{}'; }

# perflevel_view <status JSON>: for `perf status`: the level as shown now; the agent alone moves it on.
perflevel_view() { perflevel_apply "$1" "$(perflevel_read)" view 2>/dev/null || printf '%s\n' "$1"; }

# perflevel_tick <status JSON>: the same for the agent, and this reading is remembered.
perflevel_tick() {
  local out; out="$(perflevel_apply "$1" "$(perflevel_read)" 2>/dev/null)" || out=""
  [ -n "$out" ] || { printf '%s\n' "$1"; return 0; }
  mkdir -p "$PERF_DIR"
  if jq -c '{t: .time, level, reasons, raw: .levelRaw}' <<<"$out" > "$PERF_DIR/level.json.$$" 2>/dev/null; then mv -f "$PERF_DIR/level.json.$$" "$PERF_DIR/level.json"; else rm -f "$PERF_DIR/level.json.$$"; fi
  printf '%s\n' "$out"
}

# perfself_top: stdin `top -l 2`: {cu, cs, ci, load, np, cmp, mem, so} of its second sample (the first counts CPU since the start). Pure.
perfself_top() {
  LC_ALL=C awk '
    function mb(v,   n) { n = v + 0; return v ~ /T/ ? n * 1048576 : v ~ /G/ ? n * 1024 : v ~ /K/ ? n / 1024 : v ~ /M/ ? n : n / 1048576 }
    /^Processes:/ { np = $2 }
    /^Load Avg:/ { l = $3 + 0 }
    /^CPU usage:/ { u = $3 + 0; s = $5 + 0; i = $7 + 0; c++ }
    /^PhysMem:/ { m = mb($2); t = $0; if (match(t, /[0-9.]+[KMGT] unused/)) m += mb(substr(t, RSTART, RLENGTH)); if (match(t, /[0-9.]+[KMGT] compressor/)) k = mb(substr(t, RSTART, RLENGTH)); else k = "null" }
    /^VM:/ { t = $0; if (match(t, /[0-9]+\([0-9-]*\) swapouts/)) o = substr(t, RSTART, RLENGTH) + 0 }
    function j(v) { return v == "" ? "null" : v }
    END { if (c < 1) exit 1; printf "{\"cu\":%s,\"cs\":%s,\"ci\":%s,\"load\":%s,\"np\":%s,\"cmp\":%s,\"mem\":%s,\"so\":%s}\n", u, s, i, j(l), j(np), j(k), j(m), j(o) }'
}

perfself_main() {
  local now raw top f ours sense out rc=0
  [ "$#" = 0 ] || { echo "Usage: deploys perf selftest [--json]" >&2; return 2; }
  now="$(perf_now)"
  # top and our own look at the same seconds, else a build that starts between them reads as a mistake.
  f="$(mktemp)" || return 1
  { perf_src top2 with_timeout 20 top -l 2 -n 0 -s 1 -F -R | perfself_top > "$f"; } 2>/dev/null &
  raw="$(perf_raw)" || raw=""
  sense="$(perfsense_read | perfsense_parse "$now" "" | jq -Rnc '[inputs | split(" ") | select(length == 2) | {key: .[0], value: (.[1] | tonumber? // null)}] | from_entries')" || sense='{}'
  wait "$!" 2>/dev/null || true
  top="$(cat "$f")"; rm -f "$f"
  [ -n "$raw" ] || { echo "perf: could not read the system figures (sysctl)" >&2; return 1; }
  [ -n "$top" ] || { echo "perf selftest: top gave nothing to compare with" >&2; return 1; }
  # epoch level freepct memMB ncpu load1 load5 load15 swapTotalMB swapUsedMB swapouts pagesize
  ours="$(awk '{ printf "{\"load\":%s,\"mem\":%s,\"so\":%s}", $6, $4, $11 }' <<<"$raw")"
  [ -n "$sense" ] || sense="{}"
  out="$(jq -nc --argjson o "$ours" --argjson s "$sense" --argjson t "$top" --argjson now "$now" --slurpfile st <(cat "$PERF_DIR/status.json" 2>/dev/null) --slurpfile h <(tail -n 1 "$PERF_DIR/history.jsonl" 2>/dev/null) '
    def row($k; $n; $unit; $a; $b; $tol): {key: $k, name: $n, unit: $unit, ours: $a, top: $b, allowed: ($tol * 100 | round / 100),
      ok: (if $a == null or $b == null then null else (($a - $b | fabs) <= $tol) end)};
    def part($b; $p; $min): [($b // 0) * $p, $min] | max;
    ($st[0].time | numbers // null) as $last
    | {time: $now, rows: [
        row("load"; "load, 1 minute"; ""; $o.load; $t.load; part($t.load; 0.15; 0.5)),
        row("cpuUser"; "CPU of programs"; "%"; $s.cu; $t.cu; 15), row("cpuSystem"; "CPU of the system"; "%"; $s.cs; $t.cs; 15), row("cpuIdle"; "CPU idle"; "%"; $s.ci; $t.ci; 20),
        row("memory"; "memory of the Mac"; "MB"; $o.mem; $t.mem; part($o.mem; 0.05; 1100)),
        row("compressor"; "memory compressor"; "MB"; $s.cmp; $t.cmp; part($t.cmp; 0.1; 256)),
        row("swapouts"; "pages swapped out"; ""; $o.so; $t.so; part($t.so; 0.02; 5000)),
        row("processes"; "processes"; ""; $s.np; $t.np; part($t.np; 0.05; 15))],
       agent: {lastRun: $last, ageSec: (if $last == null then null else $now - $last end), ok: ($last != null and $now - $last <= 180), cpuMs: ($h[0].own? // null)}}
    | .ok = (all(.rows[]; .ok != false))')" || return 1
  [ "$(jq -r .ok <<<"$out")" = true ] || rc=1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return "$rc"; fi
  jq -r '
    def pad($n): . + "                    " | .[:$n];
    def v($u): if . == null then "no value" else "\(. * 10 | round / 10)" + (if $u == "" then "" else " " + $u end) end;
    "Our figures against top: " + (if .ok then "they agree" else "\([.rows[] | select(.ok == false)] | length) differ more than allowed" end),
    (.rows[] | . as $r | "  \(if .ok == null then "–   " elif .ok then "ok  " else "OFF " end)\(.name | pad(20)) \(.ours | v($r.unit) | pad(12)) top \(.top | v($r.unit) | pad(12)) allowed ± \(.allowed | v($r.unit))"),
    (.agent | if .ok then "  The perf agent ran \(.ageSec) s ago" + (if .cpuMs then "; the run before used \(.cpuMs) ms of CPU" else "" end) + "."
      elif .lastRun == null then "  The perf agent has not run yet: deploys perf install --yes"
      else "  The perf agent last ran \(.ageSec / 60 | floor) min ago. Start it again: deploys perf install --yes" end)' <<<"$out"
  return "$rc"
}
