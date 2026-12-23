# shellcheck shell=bash
# lib/x-perf-usage.sh — who uses the Mac: CPU time, memory and check runs per Claude Code session, project and app.
#
#   deploys perf usage [--days 1] [--json]      sessions, projects and apps with the most Mac time; what is not Claude
#   deploys perf commands [--days 7] [--json]   per kind of command (tsc, vitest, next build …): how long, how much
#
# The perf agent samples once a minute (perfuse_tick, from perf_tick_main): one ps pass with the CPU time of every process.
# The CPU time a process used since the last look goes to the Claude Code session above it (~/.claude/sessions/<pid>.json),
# else to Deploy Center, the Claude app or the app it belongs to. Kept in the config folder under perf/, for this user only:
#   usage/<day>.json   {cpu: {claude, deploycenter, other} s, sessions: {id: {title, dir, cpu, gbh, tests}}, apps: {name: s},
#                      min: {green, yellow, red}}: the minutes looked at, by level
#   usage-live.json    the check runs going on; when one is gone it becomes a line of
#   runs.jsonl         {k kind, s start, d seconds, cpu s, mb peak, w predicted weight, dir, sid, lvl at the start, lpc average}
# What a minute sampler cannot see: a process that starts and ends between two looks. So short commands are missing, and a
# duration is right to about half a minute. The CPU of a Docker build is spent in Docker's VM, not in the `docker` command.
# Folders are kept as their last part (a worktree as its repo), never as a path.
# Sourced by deploys; uses PERF_DIR, PERF_AWK_FN, perf_src, perf_now, perf_conf (lib/perf.sh), lsess_files (lib/localsessions.sh),
# cloudfit_snapshot (lib/x-cloud-fit.sh), perfcause_from and perfbuilds_tick (lib/x-perf-causes.sh). Bash 3.2.

PERFUSE_KEEP_DAYS=35
PERFUSE_JQ='
  def proj: tostring | sub("/\\.claude/worktrees/.*$"; "") | sub("/+$"; "") | split("/") | last // "";
  def istest: . == "vitest" or . == "jest" or . == "playwright" or . == "test" or . == "e2e" or . == "verify";
  def r1: . * 10 | round / 10;
  def r2: . * 100 | round / 100;
  def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
  def p95: sort | if length == 0 then null else .[((length * 0.95) | ceil) - 1] end;
  def mins: if . >= 6000 then "\(. / 360 | round / 10) h" elif . >= 60 then "\(. / 60 | round) min" else "\(round) s" end;
'
perfuse_day() { date -r "$1" +%Y-%m-%d 2>/dev/null || date -d "@$1" +%Y-%m-%d; }

# perfuse_sample <now> <sessions JSON>: one look. Prints tab lines: "B bucket s", "S session s MB", "A app s",
# "R root start s MB kind session" and keeps the CPU times in usage-ps.tsv (pid, CPU s, start) for the next look.
perfuse_sample() {
  local now="$1" st="$PERF_DIR/usage-ps.tsv" ps
  ps="$(perf_src ps-usage ps -axo pid=,ppid=,rss=,time=,etime=,args=)"; [ -n "$ps" ] || return 1
  [ -f "$st" ] || : > "$st"
  { jq -r '.[] | "@S\t\(.pid)\t\(.sessionId)"' <<<"$2"; sed "s/^/@P$(printf '\t')/" "$st"; printf '%s\n' "$ps"; } \
    | awk -v now="$now" -v OFS='\t' -v new="$st.$$" "$PERF_AWK_FN"'
    function secs(t,   d, n, a, i, s) { d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
      n = split(t, a, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + a[i]; return s + d * 86400 }
    # The app a process belongs to (the outermost .app), else the program; never an argument.
    function app(c,   n) { if (match(c, /\/[^\/]*\.app\//)) n = substr(c, RSTART + 1, RLENGTH - 6); else { n = c; sub(/ .*/, "", n); sub(/.*\//, "", n) }
      gsub(/[\t\\"]/, "", n); return substr(n, 1, 60) }
    function isdocker(a) { return a ~ /(^|\/)docker(-buildx)? .*build( |$)/ || a ~ /(^|\/)docker(-compose| compose) .*up .*--build/ }
    # What a check run is: the tool it runs, "" for a wrapper (npm run test) that does not say.
    function tool(a,   w, s) { if (isdocker(a)) return "docker build"
      w = base(substr(a, 1, index(a " ", " ") - 1)); s = (w ~ /^(node|bun|deno|npm|npx|pnpm|yarn|rtk)$/) ? script(a) : w
      if (w ~ /^next-build/ || (s == "next" && a ~ / build( |$)/)) return "next build"
      sub(/\.(m?js|cjs)$/, "", s); if (s == "tsgo") s = "tsc"
      return (s ~ /^(tsc|vitest|jest|eslint|playwright|xcodebuild)$/) ? s : "" }
    function named(a,   s) { s = script(a); sub(/:.*/, "", s); return (s ~ /^(lint|typecheck|type-check|test|verify|build|e2e)$/) ? s : "check" }
    $1 == "@S" { split($0, f, "\t"); SID[f[2]] = f[3]; next }
    $1 == "@P" { split($0, f, "\t"); oc[f[2]] = f[3]; os[f[2]] = f[4]; if (f[5] + 0 > last) last = f[5] + 0; next }
    { pid = $1; par[pid] = $2; R[pid] = $3 / 1024; c = secs($4); age = secs($5); a = $0; for (i = 1; i <= 5; i++) sub(/^[ \t]*[^ \t]+/, "", a); sub(/^[ \t]+/, "", a)
      A[pid] = a; born[pid] = now - age; d = 0
      if ((pid in oc) && c >= oc[pid] && born[pid] - os[pid] <= 3 && os[pid] - born[pid] <= 3) d = c - oc[pid]
      else if (last && born[pid] >= last - 5) d = c      # started since the last look: all of its CPU time is new
      D[pid] = d; print pid, c, born[pid], now > new; C[pid] = (ischeck(a) || isdocker(a)); order[++n] = pid }
    END {
      for (i = 1; i <= n; i++) { p = order[i]; q = p; sid = ""; dc = 0; cl = 0; root = ""
        for (k = 0; k < 64 && (q in A); k++) {
          if (sid == "" && (q in SID)) sid = SID[q]
          if (A[q] ~ /Deploy Center\.app\/|\/deploys( |$)|\/lib\/perf\.sh/) dc = 1
          if (A[q] ~ /Claude\.app\/|claude-code\/|\/claude\/versions\/|(^|\/)claude( |$)/) cl = 1
          if (C[q]) root = q
          if (par[q] == q) break; q = par[q] }
        b = (sid != "") ? "claude" : dc ? "deploycenter" : cl ? "claude" : "other"; B[b] += D[p]
        if (sid != "") { SC[sid] += D[p]; SM[sid] += R[p] }
        if (root != "") { RC[root] += D[p]; RM[root] += R[p]; RSES[root] = sid; t = tool(A[p]); if (t != "") { if (!(root in RK)) RK[root] = t; else if (index("+" RK[root] "+", "+" t "+") == 0) RK[root] = RK[root] "+" t } }
        else if (b == "other") AP[app(A[p])] += D[p] }
      for (b in B) print "B", b, B[b]
      for (s in SC) print "S", s, SC[s], int(SM[s])
      for (x in AP) if (AP[x] >= 0.5) print "A", x, AP[x]
      for (r in RC) print "R", r, born[r], RC[r], int(RM[r]), ((r in RK) ? RK[r] : named(A[r])), (RSES[r] == "" ? "-" : RSES[r]) }' \
    && mv -f "$st.$$" "$st" || { rm -f "$st.$$"; return 1; }
}

# perfuse_step <now> <last> <sample lines> <sessions> <status> <live> <day> <cwds TSV>: {live, day, done: [run …]}. Pure.
perfuse_step() {
  jq -nc --argjson now "$1" --argjson last "$2" --arg s "$3" --argjson ses "$4" --argjson snap "$5" --argjson live "$6" --argjson day "$7" --arg cwd "$8" "$PERFUSE_JQ"'
    ($s | split("\n") | map(select(length > 0) | split("\t"))) as $r
    | ($cwd | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[1] | proj)}) | from_entries) as $dir
    | ($ses | map({key: .sessionId, value: {title: (.title | .[0:120]), dir: (.cwd | proj)}}) | from_entries) as $info
    | ($snap.checks.runs // [] | map({key: (.pid | tostring), value: .weight}) | from_entries) as $w
    # The time this look stands for: a minute, never the hours the Mac slept.
    | (if $last > 0 then [$now - $last, 120] | min else 60 end) as $dt
    | (reduce ($r[] | select(.[0] == "R")) as $x ({};
        ($x[1] + ":" + $x[2]) as $id
        | ([$live | to_entries[] | select((.key | split(":")[0]) == $x[1] and (.value.s - ($x[2] | tonumber) | fabs) <= 3)][0]) as $o
        | ($o.value // {k: $x[5], s: ($x[2] | tonumber), cpu: 0, mb: 0, w: null, lvl: $snap.level, sum: 0, n: 0, part: ($now - ($x[2] | tonumber) > 180),
             sid: (if $x[6] == "-" then null else $x[6] end), dir: ($dir[$x[1]] // $info[$x[6]].dir // "")}) as $v
        | .[$o.key // $id] = ($v + {cpu: ($v.cpu + ($x[3] | tonumber)), mb: ([$v.mb, ($x[4] | tonumber)] | max), w: ([$v.w, $w[$x[1]]] | max),
             k: (([$v.k, $x[5]] | map(split("+")[]) | map(select(. != "check")) | unique) as $u | if ($u | length) == 0 then "check" elif ($v.k == $x[5]) then $v.k else ($u | join("+")) end),
             sum: ($v.sum + ($snap.load.perCore // 0)), n: ($v.n + 1), seen: $now}))) as $new
    | [$live | to_entries[] | select(.key as $k | $new | has($k) | not) | .value
        | {k, s, d: ([.seen - .s + $dt / 2, 1] | max | floor), cpu: (.cpu | r1), mb, w, dir, sid, lvl, lpc: (if .n > 0 then .sum / .n | r2 else null end)}
          + (if .part then {part: true} else {} end)] as $done
    | {live: $new, done: $done, day: (reduce $r[] as $x ($day | .min[$snap.levelShown // $snap.level // "green"] += 1;
          if $x[0] == "B" then .cpu[$x[1]] = ((.cpu[$x[1]] // 0) + ($x[2] | tonumber) | r1)
          elif $x[0] == "A" then .apps[$x[1]] = ((.apps[$x[1]] // 0) + ($x[2] | tonumber) | r1)
          elif $x[0] == "S" then .sessions[$x[1]] |= ((. // {cpu: 0, gbh: 0, tests: 0}) + ($info[$x[1]] // {}) | .cpu = (.cpu + ($x[2] | tonumber) | r1)
            | .gbh = ((.gbh + ($x[3] | tonumber) / 1024 * $dt / 3600) * 10000 | round / 10000))
          else . end)
        | reduce ($done[] | select(.sid != null and (.k | split("+") | any(istest)))) as $d (.; if .sessions[$d.sid] then .sessions[$d.sid].tests += 1 else . end)
        # Many short-lived programs: the 40 biggest stay by name.
        | if (.apps // {} | length) > 80 then .apps = (.apps | to_entries | sort_by(-.value) | .[:40] | from_entries) else . end)}'
}

# perfuse_tick <status JSON>: from perf_tick_main, once a minute. Never fails the agent.
perfuse_tick() {
  local snap="$1" now last ses rows live day dayf out roots cwds
  declare -F lsess_files >/dev/null || return 0
  now="$(jq -r '.time // empty' <<<"$snap")"; [ -n "$now" ] || return 0
  # Runs and causes go by the reading itself, not by the level that waits for a second one (lib/x-perf-level.sh).
  snap="$(jq -c '. + {levelShown: .level, level: (.levelRaw // .level)}' <<<"$snap")"
  ( umask 077; mkdir -p "$PERF_DIR/usage" ) || return 0
  last="$(perf_stamp usage.stamp)"; [ $((now - last)) -ge 30 ] || return 0
  ! declare -F perfgate_tick >/dev/null || perfgate_tick || true
  ! declare -F perfbal_tick >/dev/null || perfbal_tick || true
  ses="$(lsess_files)"; [ -n "$ses" ] || ses='[]'
  rows="$(umask 077; perfuse_sample "$now" "$ses")" || return 0
  echo "$now" > "$PERF_DIR/usage.stamp"
  live="$(jq -c 'if type == "object" then . else {} end' "$PERF_DIR/usage-live.json" 2>/dev/null)" || live=""; [ -n "$live" ] || live='{}'
  dayf="$PERF_DIR/usage/$(perfuse_day "$now").json"
  day="$(jq -c 'if type == "object" then . else {} end' "$dayf" 2>/dev/null)" || day=""; [ -n "$day" ] || day='{"cpu":{},"sessions":{},"apps":{}}'
  # The folder of a run is read once, when it is new.
  roots="$(awk -F'\t' '$1 == "R" { print $2 }' <<<"$rows" | while IFS= read -r r; do [[ "$live" == *"\"$r:"* ]] || printf '%s,' "$r"; done)" || roots=""; roots="${roots%,}"
  cwds="$( [ -z "$roots" ] || perf_src usagecwd lsof -a -d cwd -p "$roots" -Fpn | awk '/^p/ {p = substr($0, 2)} /^n/ {print p "\t" substr($0, 2)}')"
  out="$(perfuse_step "$now" "$last" "$rows" "$ses" "$snap" "$live" "$day" "$cwds")" || return 0
  ( umask 077
    jq -c .live <<<"$out" > "$PERF_DIR/usage-live.json.$$" && mv -f "$PERF_DIR/usage-live.json.$$" "$PERF_DIR/usage-live.json"
    jq -c .day <<<"$out" > "$dayf.$$" && mv -f "$dayf.$$" "$dayf"
    jq -c '.done[]' <<<"$out" >> "$PERF_DIR/runs.jsonl" )
  ! declare -F perfcause_tick >/dev/null || perfcause_tick "$snap" "$rows" "$(jq -c .live <<<"$out")" "$ses" || true
  # Once a day: what is older than PERFUSE_KEEP_DAYS goes.
  if [ $((now - $(perf_stamp usage-prune.stamp))) -ge 86400 ]; then
    echo "$now" > "$PERF_DIR/usage-prune.stamp"
    find "$PERF_DIR/usage" -name '*.json' -mtime +"$PERFUSE_KEEP_DAYS" -exec rm -f {} + 2>/dev/null
    perfuse_prune runs.jsonl s "$((now - PERFUSE_KEEP_DAYS * 86400))"
    ! declare -F perfcause_prune >/dev/null || perfcause_prune "$now"
  fi
  return 0
}

# perfuse_prune <file under perf/> <time key> <epoch>: drops the lines before that time (and broken ones).
perfuse_prune() {
  local f="$PERF_DIR/$1"
  [ -s "$f" ] || return 0
  if ( umask 077; jq -cR --arg k "$2" --argjson c "$3" 'fromjson? | select(type == "object" and (.[$k] | type) == "number" and .[$k] >= $c)' "$f" > "$f.$$" 2>/dev/null ); then mv -f "$f.$$" "$f"; else rm -f "$f.$$"; fi
}

# perfuse_lines <file under perf/> <time key> <from>: its lines since then as one JSON array.
perfuse_lines() {
  [ -s "$PERF_DIR/$1" ] || { echo '[]'; return 0; }
  jq -cRn --arg k "$2" --argjson c "$3" '[inputs | fromjson? | select(type == "object" and (.[$k] | type) == "number" and .[$k] >= $c)]' "$PERF_DIR/$1"
}

# perfuse_json <days>: the days added up. Today and the days before it, by this Mac's calendar.
perfuse_json() {
  local days="$1" now i files=() f fit='[]' noon
  now="$(perf_now)"; noon=$(( $(perf_day_start "$(perfuse_day "$now")") + 43200 ))
  i=0; while [ "$i" -lt "$days" ]; do f="$PERF_DIR/usage/$(perfuse_day $((noon - i * 86400))).json"; [ ! -s "$f" ] || files+=("$f"); i=$((i + 1)); done
  # Which of the running ones could be cloud sessions: known only while they run (deploys cloud-fit).
  if [ "${#files[@]}" -gt 0 ] && declare -F cloudfit_snapshot >/dev/null; then fit="$(cloudfit_snapshot 2>/dev/null | jq -c '[.sessions[] | {title, cwd, fit}]' 2>/dev/null)" || fit='[]'; fi
  [ -n "$fit" ] || fit='[]'
  { [ "${#files[@]}" = 0 ] || cat "${files[@]}"; } | jq -sc --argjson days "$days" --argjson fit "$fit" "$PERFUSE_JQ"'
    map(select(type == "object")) as $d
    | def total($k): [$d[] | .cpu[$k]? // 0] | add // 0;
      (total("claude")) as $c | (total("deploycenter")) as $dc | (total("other")) as $o | ($c + $dc + $o) as $all
    | ([$d[] | .sessions // {} | to_entries[]] | group_by(.key) | map(. as $e | {id: $e[0].key, title: ($e | map(.value.title // empty) | last // ""), folder: ($e | map(.value.dir // empty) | last // ""),
          cpuMin: (map(.value.cpu) | add / 60 | r1), gbHours: (map(.value.gbh) | add | r2), tests: (map(.value.tests) | add)})
        | map(. as $s | . + {cloudFit: ([$fit[] | select(.title == $s.title and (.cwd | proj) == $s.folder) | .fit] | if length == 0 then null else all end)}) | sort_by(-.cpuMin, .id)) as $ses
    | {days: $days, daysWithData: ($d | length), cpuMin: {all: ($all / 60 | r1), claude: ($c / 60 | r1), deployCenter: ($dc / 60 | r1), other: ($o / 60 | r1)},
       otherSharePct: (if $all == 0 then null else ($o * 100 / $all | round) end),
       sessions: $ses,
       projects: ($ses | group_by(.folder) | map({folder: .[0].folder, sessions: length, cpuMin: (map(.cpuMin) | add | r1), gbHours: (map(.gbHours) | add | r2), tests: (map(.tests) | add)}) | sort_by(-.cpuMin, .folder)),
       apps: ([$d[] | .apps // {} | to_entries[]] | group_by(.key) | map({name: .[0].key, cpuMin: (map(.value) | add / 60 | r1)}) | sort_by(-.cpuMin, .name) | .[:10])}'
}

perfuse_days() {  # perfuse_days <word> <max>: a number of days, or fails
  case "$1" in ''|*[!0-9]*|????*) return 1 ;; esac
  [ "$((10#$1))" -ge 1 ] && [ "$((10#$1))" -le "$2" ] && echo "$((10#$1))"
}

perfuse_main() {
  local days=1 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --today) days=1 ;;
      --days) days="$(perfuse_days "${2:-}" "$PERFUSE_KEEP_DAYS")" || { echo "--days takes 1 to $PERFUSE_KEEP_DAYS" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf usage [--today|--days 7] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  out="$(perfuse_json "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'
    def pad($n): tostring | . + (" " * ([$n - length, 0] | max));
    def m: . * 60 | mins;
    if .daysWithData == 0 then "No figures yet. The perf agent collects them (deploys perf install --yes)." else
    "MOST MAC TIME \(if .days == 1 then "TODAY" else "IN \(.days) DAYS" end) (CPU time; \(.cpuMin.all | m) in all)",
    (.sessions | map(select(.cpuMin > 0 or .tests > 0)) | .[:10][] | "  \(.cpuMin | m | pad(9)) \(if .title == "" then "(no title)" else .title end) — \(.folder)  \(.gbHours) GB h"
      + (if .tests > 0 then ", \(.tests) test run\(if .tests == 1 then "" else "s" end)" else "" end) + (if .cloudFit then "  cloud-fit" else "" end)),
    (if (.projects | length) > 0 then "", "PER PROJECT", (.projects[:10][] | "  \(.cpuMin | m | pad(9)) \(if .folder == "" then "?" else .folder end)  \(.sessions) session\(if .sessions == 1 then "" else "s" end), \(.gbHours) GB h, \(.tests) test runs") else empty end),
    "", "NOT CLAUDE OR DEPLOY CENTER: \(.otherSharePct // 0) % (\(.cpuMin.other | m); Claude \(.cpuMin.claude | m), Deploy Center \(.cpuMin.deployCenter | m))",
    (.apps[:5][] | "  \(.cpuMin | m | pad(9)) \(.name)"),
    (if any(.sessions[]; .cloudFit) then "", "cloud-fit: needs nothing of this Mac and could run as a cloud session (deploys cloud-fit)." else empty end) end' <<<"$out"
}

# perfuse_commands <days>: per kind. measured is what a run cost in the unit of the gate's weight: four busy cores are 1, and a
# run over 4 GB counts at least 2 (lib/perf.sh perf_procs). factor = measured / predicted; suggested only from 5 runs on.
perfuse_commands() {
  local now; now="$(perf_now)"
  perfuse_lines runs.jsonl s $((now - $1 * 86400)) | jq -c --argjson days "$1" "$PERFUSE_JQ"'
    map(select((.part | not) and (.d | type) == "number" and .d > 0)) as $r
    | {days: $days, runs: ($r | length), kinds: ($r | group_by(.k) | map(. as $g
        | ($g | map(select(.w != null)) | map({w, m: ([.cpu / .d / 4, (if .mb >= 4096 then 2 else 0 end)] | max)})) as $m
        | {kind: $g[0].k, runs: ($g | length), medianS: ($g | map(.d) | med | round), p95S: ($g | map(.d) | p95), medianCpuS: ($g | map(.cpu) | med | round), peakMB: ($g | map(.mb) | max), medianMB: ($g | map(.mb) | med | round),
           predicted: ($m | map(.w) | med), measured: ($m | map(.m) | med | if . == null then null else r2 end)}
        | .factor = (if (.predicted // 0) > 0 then .measured / .predicted | r2 else null end)
        | .suggest = (if ($m | length) >= 5 and .factor != null and (.factor < 0.7 or .factor > 1.3) then .factor else null end)) | sort_by(-.runs, .kind))}'
}

perfuse_commands_main() {
  local days=7 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(perfuse_days "${2:-}" "$PERFUSE_KEEP_DAYS")" || { echo "--days takes 1 to $PERFUSE_KEEP_DAYS" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf commands [--days 7] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  out="$(perfuse_commands "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'
    def pad($n): tostring | . + (" " * ([$n - length, 0] | max));
    def gb: if . >= 1024 then "\(. / 1024 | r1) GB" else "\(.) MB" end;
    if .runs == 0 then "No check run seen in \(.days) days. The perf agent collects them (deploys perf install --yes)." else
    "HEAVY COMMANDS, \(.days) DAYS (seen once a minute: runs under a minute are mostly missing)",
    "  \("command" | pad(18))\("runs" | pad(6))\("median" | pad(9))\("P95" | pad(9))\("CPU" | pad(9))\("peak RAM" | pad(10))gate weight: predicted, measured",
    (.kinds[] | "  \(.kind | pad(18))\(.runs | pad(6))\(.medianS | mins | pad(9))\(.p95S | mins | pad(9))\(.medianCpuS | mins | pad(9))\(.peakMB | gb | pad(10))\(.predicted // "–"), \(.measured // "–")"
      + (if .suggest then "  suggestion: count it x\(.suggest)" else "" end)),
    (if any(.kinds[]; .suggest) then "", "Only a suggestion: the gate weighs as before." else empty end) end' <<<"$out"
}
