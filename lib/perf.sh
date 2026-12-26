# shellcheck shell=bash
# lib/perf.sh — the performance guard: `deploys perf status|gate|wait`. How full the Mac is (kernel memory pressure,
# swap-out rate, free swap, load, the biggest consumers by group) and an admission gate that lets a heavy command
# (tsc, vitest, next build ...) start only while there is room. Read-only: nothing here stops a process; the cleanup
# is lib/perfclean.sh. Sourced by deploys, or run on its own (`bash lib/perf.sh wait`) by the Claude Code hook, which
# then does not pay for parsing all of deploys. Bash 3.2. Tests set DEPLOYS_PERF_FIXTURE to a folder with the
# outputs of sysctl, vm_stat and ps instead of the real ones.
#
# Signals (docs/PERF.md): kern.memorystatus_vm_pressure_level (1 normal, 2 warn, 4 critical), the rate of the
# cumulative "Swapouts" counter of vm_stat (MB/min between two readings), free swap, load1 per core and the number of
# heavy checks already running. memory_pressure's "free %" (kern.memorystatus_level) counts inactive and compressible
# pages and ignores swap, so it is only a side signal (red under 10 %).

PERF_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/perf"
PERF_CONF="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/perf.json"

perf_src() {  # perf_src <name> <command…>: the fixture file of that name in tests, else the command's output
  local n="$1"; shift
  if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ]; then cat "$DEPLOYS_PERF_FIXTURE/$n" 2>/dev/null; else "$@" 2>/dev/null; fi
}
# perf_stamp <name>: the epoch in $PERF_DIR/<name>, 0 when the file is missing, empty or not a number (a cut-off
# write must not end every later gate with an arithmetic error).
perf_stamp() { local v; v="$(cat "$PERF_DIR/$1" 2>/dev/null)" || v=""; case "$v" in ''|*[!0-9]*) v=0 ;; esac; printf '%s' "$v"; }
perf_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_PERF_NOW:-}" ]; then echo "$DEPLOYS_PERF_NOW"; else date +%s; fi; }

# The thresholds: defaults, overridden by ~/.config/deploys/perf.json. One JSON object.
perf_conf() {
  local f='{}'
  [ ! -f "$PERF_CONF" ] || f="$(cat "$PERF_CONF" 2>/dev/null)"
  # One jq: a file that is no JSON object counts as empty. The gate hook runs this before every heavy command.
  jq -nc --arg f "$f" '{maxLoadPerCore:1.0, redLoadPerCore:4, maxSwapUsedMB:3072, maxSwapoutMBPerMin:20, redSwapoutMBPerMin:50,
    minSwapFreeMB:2048, redSwapFreeMB:1536, maxChecks:0, maxWait:"10m", stagger:20, pollEvery:10, settle:2, clean:false, lowPriority:"busy",
    notifyAfterMin:5, notifyEveryMin:30} + ($f | ltrimstr("\ufeff") | (try fromjson catch {}) | if type == "object" then . else {} end)'
}

# perf_raw: one line `epoch level freepct memMB ncpu load1 load5 load15 swapTotalMB swapUsedMB swapouts pagesize`.
perf_raw() {
  local sc vm
  sc="$(perf_src sysctl sysctl -n kern.memorystatus_vm_pressure_level kern.memorystatus_level hw.memsize hw.ncpu vm.loadavg vm.swapusage || true)"
  vm="$(perf_src vm_stat vm_stat || true)"
  [ -n "$sc" ] || return 1
  { echo "$sc"; echo "@@"; echo "$vm"; } | awk -v now="$(perf_now)" '
    $0 == "@@" { vm = 1; next }
    !vm { n++
      if (n == 1) lvl = $1; else if (n == 2) free = $1; else if (n == 3) mem = int($1 / 1048576); else if (n == 4) cpu = $1
      else if ($1 == "{") { l1 = $2; l5 = $3; l15 = $4 }
      else if ($0 ~ /total =/) { for (i = 1; i <= NF; i++) { v = $(i + 2); sub(/M$/, "", v)
          if ($i == "total") st = v; if ($i == "used") su = v } }
      next }
    /page size of/ { for (i = 1; i <= NF; i++) if ($i == "of") ps = $(i + 1) }
    /^Swapouts:/ { so = $2; sub(/\./, "", so) }
    END { if (lvl == "" || cpu == "") exit 1
      printf "%s %s %s %s %s %s %s %s %d %d %s %s\n", now, lvl, (free == "" ? -1 : free), mem, cpu, l1 + 0, l5 + 0, l15 + 0,
        st + 0, su + 0, (so == "" ? 0 : so), (ps == "" ? 16384 : ps) }'
}

# awk functions shared by perf.sh and perfclean.sh: base(), script() (the program a runner such as node, npm exec,
# npx or rtk runs) and ischeck() (a lint, typecheck, test or build run: the processes the cap counts and reap stops).
PERF_AWK_FN='
    function base(x) { sub(/.*\//, "", x); gsub(/[()]/, "", x); return x }
    function script(a,   t, n, i, w) { n = split(a, t, " ")
      for (i = 2; i <= n && i <= 7; i++) { w = t[i]; if (w ~ /^-/ || w == "exec" || w == "run" || w == "x" || w == "dlx") continue; return base(w) }
      return "" }
    function ischeck(a,   w, s) { w = base(substr(a, 1, index(a " ", " ") - 1))
      if (a ~ /next dev|next-server|vite( |$)|mcp-server|-mcp( |$)|\/mcp\/server|modelcontextprotocol/) return 0
      if (w ~ /^next-build/ || a ~ /jest-worker|processChild\.js|pool_entry|@typescript\/native-preview|typescript-darwin/) return 1
      if (w ~ /^(tsc|tsgo|vitest|jest|eslint|playwright|xcodebuild)$/) return 1
      if (w ~ /^(node|bun|deno|npm|npx|pnpm|yarn|rtk)$/) { s = script(a)
        if (s ~ /^(tsc[0-9]*|tsgo|vitest|jest|eslint|playwright)$/ || (s == "next" && a ~ / build( |$)/)) return 1
        if (w ~ /^(npm|pnpm|yarn|bun|rtk)$/ && s ~ /^(lint|typecheck|type-check|test|verify|build|e2e)(:|$)/) return 1 }
      if (w ~ /^(ba|z)?sh$/ && script(a) ~ /\.sh$/ && a ~ /^[^ ]+ +([^ ]*\/)?(scripts\/(precheck|ci-local)|tests\/(all|[A-Za-z0-9_-]+-tests))\.sh( |$)/) return 1
      return 0 }
'

# perf_session_pids: the pids of ~/.claude/sessions/<pid>.json, the file Claude Code writes for every running session
# (terminal, Claude app, IDE), one line "pid alive" (alive: 1 when the process exists, also when ps cannot see it, as in
# a sandbox where only kill -0 answers "not permitted"; 0 when it is gone). In tests only the fixture's ps counts.
perf_session_pids() {
  local d="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}" f p e
  for f in "$d"/*.json; do
    [ -f "$f" ] || continue
    p="${f##*/}"; p="${p%.json}"; case "$p" in ''|*[!0-9]*) continue ;; esac
    if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ]; then echo "$p 0"; continue; fi
    if e="$(kill -0 "$p" 2>&1)"; then echo "$p 1"
    else case "$e" in *ermitted*) echo "$p 1" ;; *) echo "$p 0" ;; esac; fi
  done
}

# perf_procs [<cores>]: JSON {groups:[{key,label,count,mb}], top:[{pid,mb,group,name}], sessions, checks, weight,
# runs:[{pid,name,weight,workers,mb}]}. One ps pass. A check run is a tree: its topmost check and everything below it.
# Its weight is what it costs the Mac, in "one ordinary check" units (about 4 busy cores): 1, or workers / 4 for a
# runner with a worker pool (vitest, jest, playwright, next build: the --maxWorkers / --workers / -w flag, else the
# node processes seen below it, else the runner's default: cores - 1, playwright cores / 2), at least 2 for a tsc with
# a heap of 4 GB or more (--max-old-space-size) and for a tree over 4 GB RSS. The cap compares against the sum.
# A process is named after its program's path (a second ps with comm, which keeps spaces: "Google Chrome"; a comm that
# is no path is a title with arguments, "npm exec … --key …": only the first word of args then), with
# " (Simulator)" for one in CoreSimulator and " (Build)" for one in .build or DerivedData; a script under node, npm …
# in runs keeps the script's name.
# A session is a Claude Code process (by its path: the Claude app's claude-code, the native install's versions folder,
# npm's @anthropic-ai/claude-code, a `claude` on the PATH) or the pid of a session file; its own claude children (a
# launcher that starts the real binary) are not counted again. Session files of pids that ps does not show (a sandboxed
# ps) count when the pid is alive.
perf_procs() {
  local cpu="${1:-}"
  case "$cpu" in ''|*[!0-9]*|0) cpu="$(perf_src ncpu sysctl -n hw.ncpu)"; case "$cpu" in ''|*[!0-9]*|0) cpu=8 ;; esac ;; esac
  { perf_session_pids | sed 's/^/@S /'; perf_src ps-comm ps -axwwo pid=,comm= | sed 's/^/@C /'
    perf_src ps ps -axo pid=,ppid=,rss=,args=; } | awk -v cpu="$cpu" "$PERF_AWK_FN"'
    # Compiler, test and type check runs: they fill the cores like any check, so they count against the cap. Only counted: what
    # stops, pauses or lowers processes goes by ischeck alone. An editor'\''s own background builds do not count, nor do
    # watchers and idle build daemons (Gradle, MSBuild).
    function isbuild(a,   t, n, i, w, c, s) { n = split(a, t, " "); w = base(t[1])
      if (a ~ /--message-format[= ]json|-for-indexing/) return 0
      if (w ~ /^(pytest|mypy|pyright|basedpyright|swift-build|swift-test|rspec)$/) return 1
      if (w ~ /^[Pp]ython[0-9.]*$/) return a ~ /^[^ ]+ +(-[A-Za-z]+ +)*(-m +(pytest|mypy|unittest)|[^ -][^ ]*\/(pytest|mypy))( |$)/
      # What the gate hook holds besides these (integrations/claude-code/hooks/perf-gate.sh): its runs count too.
      if (a ~ / --watch(All)?( |=|$)/) return 0
      # Node'\''s own test runner, also through tsx: --test among the options, before the first file.
      if (w ~ /^(node|tsx)$/ && a ~ /^[^ ]+ +((--(import|require|loader|env-file) +|-r +)[^ ]+ +|-[^ ]+ +)*--test( |$)/) return 1
      if (w == "node") { s = script(a); sub(/\.m?js$/, "", s)
        if (s ~ /^((based)?pyright|vue-tsc|svelte-check)$/) return 1
        if (s == "tsx") return a ~ / --test( |$)/
        if (s == "astro" && a ~ / check( |$)/) return 1
        if (s == "ng" && a ~ / test( |$)/) return 1
        if (s == "webpack") return a !~ / serve( |$)/
        return s ~ /^(vite|nuxt|nuxi|astro|ng|react-router)$/ && a ~ / build( |$)/ }
      if (w ~ /^ruby[0-9.]*$/) return a ~ /^[^ ]+ +(-[^ ]+ +)*([^ -][^ ]*\/)?rspec( |$)/
      if (w == "beam.smp") return a ~ / -extra ([^ ]*\/)?mix test( |$)/
      if (w == "dart") return a ~ /flutter_tools\.snapshot( +-[^ ]+)* +(build|test)( |$)/
      if (w == "java") return a ~ /(classworlds\.launcher\.Launcher|GradleWrapperMain|gradle-wrapper\.jar|org\.gradle\.launcher\.GradleMain) (.* )?(:[^ ]*:)?(build|test|check|package|install|verify|assemble[A-Za-z]*)( |$)/
      for (i = 2; i <= n && i <= 5; i++) if (t[i] !~ /^[-+]/) { c = t[i]; break }
      if (w ~ /^cargo(-nextest)?$/) return c ~ /^(build|test|check|clippy|nextest)$/
      if (w == "go") return c ~ /^(build|test|vet)$/
      if (w == "swift") return c ~ /^(build|test)$/
      if (w == "deno") return c == "test"
      if (w == "dotnet") return c ~ /^(build|test|publish)$/
      if (w == "docker") return a ~ /^[^ ]+ +(buildx +|compose +)?(build|bake)( |$)/
      return 0 }
    function grp(a) {
      if (a ~ /Claude\.app\/Contents\/Helpers\/disclaimer/) return "claudeapp"
      if (a ~ /claude-code\/[^ ]*\/claude( |$)|\/claude\/versions\/[0-9][^ \/]*( |$)|@anthropic-ai\/claude-code\/cli\.js|\/bin\/claude( |$)|^claude( |$)|^claude-[0-9][^ ]*( |$)/) return "claude"
      if (a ~ /Claude\.app\//) return "claudeapp"
      if (a ~ /Google Chrome|Chromium/) return "chrome"
      if (a ~ /com\.docker|Docker\.app|OrbStack|orbstack|Virtualization\.VirtualMachine|qemu|colima|limactl/) return "docker"
      if (ischeck(a) || isbuild(a)) return "checks"
      if (a ~ /[Mm][Cc][Pp]/ && a ~ /node|python|uvx?( |$)|npm|npx|bun|deno/) return "mcp"
      if (a ~ /next dev|next-server|vite( |$)|webpack-dev|nodemon|esbuild/) return "dev"
      if (a ~ /Xcode\.app|swiftc|swift-frontend|sourcekit|clang|\/ld( |$)/) return "xcode"
      return "other" }
    function pname(p,   c, s) { c = CM[p]; if (substr(c, 1, 1) != "/") { c = A[p]; sub(/ .*/, "", c) }
      s = (c ~ /\/CoreSimulator\//) ? " (Simulator)" : (c ~ /\/(\.build|DerivedData)\//) ? " (Build)" : ""
      sub(/.*\//, "", c); gsub(/[\\"]/, "", c); return c s }
    $1 == "@S" { sf[$2] = $3 + 0; next }
    $1 == "@C" { c = $0; sub(/^@C +[0-9]+ +/, "", c); CM[$2] = c; next }
    { pid = $1; pp = $2; rss = $3; a = $0; sub(/^ *[0-9]+ +[0-9]+ +[0-9]+ +/, "", a)
      g = grp(a); if ((pid in sf) && g != "claudeapp" && tolower(a) ~ /claude/) g = "claude"
      n[g]++; mb[g] += rss / 1024; par[pid] = pp; G[pid] = g; A[pid] = a; R[pid] = rss }
    END {
      for (p in G) if (G[p] == "claude" && G[par[p]] != "claude") ses++
      for (p in sf) if (!(p in G) && sf[p]) ses++
      lab["claude"] = "Claude Code sessions"; lab["claudeapp"] = "Claude app"; lab["chrome"] = "Chrome"; lab["docker"] = "Docker, OrbStack and VMs"
      lab["mcp"] = "MCP servers"; lab["checks"] = "Checks and builds"; lab["dev"] = "Dev servers"; lab["xcode"] = "Xcode and Swift"; lab["other"] = "Other"
      # A run counts once: the topmost check of its tree (a shell or npm between two checks does not split it).
      for (p in G) { r = ""; q = p; for (d = 0; d < 40 && (q in G); d++) { if (G[q] == "checks") r = q; if (!(q in par) || par[q] == q) break; q = par[q] }
        if (r == "") continue; T[p] = r; if (p == r) { roots++; RM[r] = 0; NW[r] = 0 } }
      for (p in T) { r = T[p]; RM[r] += R[p]; K[r] = K[r] " " A[p]; w = base(substr(A[p], 1, index(A[p] " ", " ") - 1))
        if (p != r && w ~ /^(node|bun)$/ && A[p] !~ /(^|\/)(vitest|jest|playwright|tsc)( |$)/) NW[r]++ }
      for (r in RM) {
        a = K[r]; wk = 0; pool = (a ~ /(^|[ \/])(vitest|jest|playwright)( |$)/ || a ~ /next-build|next build/)
        if (match(a, /--(maxWorkers|workers)[= ][0-9]+%?/) || match(a, /(^| )-[wj] [0-9]+%?( |$)/)) {
          v = substr(a, RSTART, RLENGTH); sub(/^ +/, "", v); sub(/^-[-a-zA-Z]+[= ]/, "", v); sub(/ +$/, "", v)
          wk = (v ~ /%$/) ? cpu * (v + 0) / 100 : v + 0 }
        else if (a ~ /--runInBand|(^| )-i( |$)|--no-file-parallelism|--single-?[Tt]hread/) wk = 1
        else if (NW[r] >= 2) wk = NW[r]
        else if (a ~ /(^|[ \/])(vitest|jest)( |$)/) wk = cpu - 1
        else if (a ~ /(^|[ \/])playwright( |$)/) wk = cpu / 2
        wt = (pool && wk > 4) ? wk / 4 : 1
        if (match(a, /--max-old-space-size=[0-9]+/) && substr(a, RSTART + 21, RLENGTH - 21) + 0 >= 4096 && wt < 2) wt = 2
        if (RM[r] >= 4194304 && wt < 2) wt = 2
        WT[r] = int(wt * 100 + 0.5) / 100; tw += WT[r]; WK[r] = int(wk + 0.5) }
      printf "{\"sessions\":%d,\"checks\":%d,\"weight\":%s,\"runs\":[", ses, roots, int(tw * 100 + 0.5) / 100
      s = ""; for (r in RM) { nm = base(substr(A[r], 1, index(A[r] " ", " ") - 1)); if (nm ~ /^(node|bun|deno|npm|npx|pnpm|yarn|rtk)$/ && script(A[r]) != "") nm = script(A[r]); else nm = pname(r); gsub(/[\\"]/, "", nm)
        printf "%s{\"pid\":%d,\"name\":\"%s\",\"weight\":%s,\"workers\":%d,\"mb\":%d}", s, r, nm, WT[r], WK[r], RM[r] / 1024; s = "," }
      printf "],\"groups\":["
      s = ""; for (g in n) { printf "%s{\"key\":\"%s\",\"label\":\"%s\",\"count\":%d,\"mb\":%d}", s, g, lab[g], n[g], mb[g]; s = "," }
      printf "],\"top\":["
      s = ""; for (k = 0; k < 5; k++) { best = ""; for (p in R) if (!(p in used) && (best == "" || R[p] > R[best])) best = p
        if (best == "") break; used[best] = 1
        printf "%s{\"pid\":%d,\"mb\":%d,\"group\":\"%s\",\"name\":\"%s\"}", s, best, R[best] / 1024, G[best], pname(best); s = "," }
      print "]}" }' | if [ "${PERF_PROCS_UNSORTED:-0}" = 1 ]; then cat; else jq -c '.groups |= sort_by(-.mb) | .runs |= sort_by(-.weight)'; fi
}

# The newest sample at least <min> seconds older than <now> and not older than 10 minutes: "epoch swapouts" or nothing.
perf_prev_sample() {  # perf_prev_sample <now> <min age>
  [ -f "$PERF_DIR/samples.tsv" ] || return 0
  awk -v now="$1" -v min="$2" '$1 <= now - min && $1 >= now - 600 { e = $1; s = $2 } END { if (e != "") print e, s }' "$PERF_DIR/samples.tsv"
}
perf_record() {  # perf_record <epoch> <swapouts>: append, keep the last 300 lines
  mkdir -p "$PERF_DIR" 2>/dev/null || return 0
  printf '%s %s\n' "$1" "$2" >> "$PERF_DIR/samples.tsv" 2>/dev/null || return 0
  if [ "$(wc -l < "$PERF_DIR/samples.tsv")" -gt 400 ]; then
    tail -n 300 "$PERF_DIR/samples.tsv" > "$PERF_DIR/samples.tsv.$$" && mv -f "$PERF_DIR/samples.tsv.$$" "$PERF_DIR/samples.tsv"
  fi
}

# Peaks between two minutes: every status reading (the agent's tick, the app's, a gate's) notes its load and swap in
# perf/peak.tsv; the next history line takes the maximum of them and clears the file, so a spike of twenty seconds is
# not averaged away. Cheap: one short line per reading, the file never holds more than a minute or two.
perf_peak_note() {  # perf_peak_note <status JSON>
  mkdir -p "$PERF_DIR" 2>/dev/null || return 0
  jq -r '[.time, .load.perCore, .swap.usedMB, (.swap.swapoutMBPerMin // 0)] | @tsv' <<<"$1" >> "$PERF_DIR/peak.tsv" 2>/dev/null || true
  if [ "$(wc -l < "$PERF_DIR/peak.tsv" 2>/dev/null | tr -d ' ')" -gt 200 ]; then
    tail -n 100 "$PERF_DIR/peak.tsv" > "$PERF_DIR/peak.tsv.$$" 2>/dev/null && mv -f "$PERF_DIR/peak.tsv.$$" "$PERF_DIR/peak.tsv" || rm -f "$PERF_DIR/peak.tsv.$$"
  fi
  return 0
}

# The last 24 hours for the app's charts: one JSON line a minute in perf/history.jsonl. Keys (all short, a line stays
# well under 700 bytes): t time, lvl level, lpc load per core, swap MB in use, free memory %, checks heavy checks
# running, disk free GB; since 2026-12: pr kernel pressure level, so swap-out MB/min, l1 load, w check weight,
# adm 1 when a heavy command may start, ses Claude Code sessions, pk {l, s, o} peak load per core, swap MB and swap-out
# rate since the last line, g the biggest groups [[key, MB]], top the biggest processes [[name, MB, group]].
# Older lines go when the file has more than a day and an hour.
PERF_HISTORY_MAX_SEC="${DEPLOYS_PERF_HISTORY_SEC:-86400}"
perf_history_add() {  # perf_history_add <status JSON>
  local f="$PERF_DIR/history.jsonl" line n cut peak pf="$PERF_DIR/peak.tsv"
  mkdir -p "$PERF_DIR" 2>/dev/null || return 0
  peak='{}'
  if [ -s "$pf" ]; then
    peak="$(awk -F'\t' 'NF >= 3 { if ($2 + 0 > l) l = $2 + 0; if ($3 + 0 > s) s = $3 + 0; if ($4 + 0 > o) o = $4 + 0 }
      END { printf "{\"l\":%s,\"s\":%d,\"o\":%s}", l + 0, s, o + 0 }' "$pf" 2>/dev/null)" || peak='{}'
    case "$peak" in '{'*) ;; *) peak='{}' ;; esac
    rm -f "$pf" 2>/dev/null
  fi
  line="$(jq -c --argjson pk "$peak" '{t:.time, lvl:.level, lr:(.levelRaw // .level), lpc:.load.perCore, swap:.swap.usedMB, free:(.memory.freePct // null),
    checks:.checks.running, disk:(.disk.freeGB // null),
    pr:(.pressure.level // null), so:(.swap.swapoutMBPerMin // null), l1:.load.one, w:(.checks.weight // null),
    adm:(if .admit then 1 else 0 end), ses:(.claudeSessions // 0),
    pk:(if ($pk | length) > 0 then $pk else null end),
    g:([.groups[:4][]? | [.key, .mb]]), top:([.top[:3][]? | [.name, .mb, .group]])}' <<<"$1" 2>/dev/null)" || return 0
  ! declare -F perfstore_line >/dev/null || line="$(perfstore_line "$line")"   # lib/x-perf-store.sh: time zone, gaps, clock jumps, temperature
  printf '%s\n' "$line" >> "$f" 2>/dev/null || return 0
  n="$(wc -l < "$f" | tr -d ' ')"
  if [ "$n" -gt $(( PERF_HISTORY_MAX_SEC / 60 + 60 )) ]; then
    cut=$(( $(jq -r .t <<<"$line") - PERF_HISTORY_MAX_SEC ))
    jq -cR --argjson c "$cut" 'fromjson? | select(.t? and .t >= $c)' "$f" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" || rm -f "$f.$$"
  fi
  return 0
}

# What the app draws its gauges against: the limits of perf.json and the free disk (the minimum of disk.json, 100 GB).
perf_with_limits() {  # perf_with_limits <status JSON> <conf JSON>: the status with .limits and .disk
  local kb min
  kb="$(df -k "$HOME" 2>/dev/null | awk 'NR==2{print $4+0}')"
  min="$(jq -r '.minFreeGB // empty' "$(dirname "$PERF_DIR")/disk.json" 2>/dev/null)"
  jq -c --argjson c "$2" --argjson kb "${kb:-0}" --argjson min "${min:-100}" \
    '. + {limits:{maxLoadPerCore:$c.maxLoadPerCore, redLoadPerCore:$c.redLoadPerCore, maxSwapUsedMB:$c.maxSwapUsedMB, minFreeDiskGB:$min},
          disk:{freeGB:($kb / 1048576 * 10 | round / 10)}}' <<<"$1"
}

# perf_judge <raw line> <procs JSON> <conf JSON> [<prev "epoch swapouts">] [<jq filter>]: the status JSON with level and
# admit; with a filter, what it makes of that JSON (printed raw; $pool is PERF_POOL), in the same jq.
perf_judge() {
  local prev="${4:-}" t lvl free mem cpu l1 l5 l15 st su so pg out=-c
  [ -z "${5:-}" ] || out=-r
  read -r t lvl free mem cpu l1 l5 l15 st su so pg <<<"$1"
  jq -n "$out" --argjson pool "${PERF_POOL:-0}" --argjson t "$t" --argjson lvl "$lvl" --argjson free "$free" --argjson mem "$mem" --argjson cpu "$cpu" \
    --argjson l1 "$l1" --argjson l5 "$l5" --argjson l15 "$l15" --argjson st "$st" --argjson su "$su" --argjson so "$so" \
    --argjson pg "$pg" --argjson p "$2" --argjson c "$3" --arg prev "$prev" '
    ($prev | split(" ") | map(select(length > 0) | tonumber)) as $pv
    | (if ($pv | length) == 2 and $t > $pv[0] then ((($so - $pv[1]) * $pg / 1048576) * 60 / ($t - $pv[0]) | if . < 0 then 0 else . end | . * 10 | round / 10) else null end) as $rate
    | (if $st == 0 then null else ($st - $su) end) as $sfree
    | (if $c.maxChecks > 0 then $c.maxChecks else ([2, ($cpu / 4 | floor)] | max) end) as $maxc
    | ($l1 / $cpu * 100 | round / 100) as $lpc
    | ($p.weight // $p.checks) as $cw
    | ([ (select($lvl >= 4) | "kernel memory pressure is critical"),
         (select($sfree != null and $sfree < $c.redSwapFreeMB and ($rate // 0) > $c.redSwapoutMBPerMin) | "swap almost full and still growing"),
         (select($lpc > $c.redLoadPerCore) | "load \($l1) is over \($c.redLoadPerCore) per core"),
         (select($free >= 0 and $free < 10) | "only \($free) % memory free") ]) as $red
    | ([ (select($lvl == 2) | "kernel memory pressure is at warn"),
         (select(($rate // 0) >= 1) | "swapping out \($rate) MB/min"),
         (select($l1 >= $cpu) | "load \($l1) on \($cpu) cores"),
         (select($su >= $c.maxSwapUsedMB) | "\($su / 1024 * 10 | round / 10) GB swap in use"),
         (select($cw >= $maxc) | "\($p.checks) heavy check\(if $p.checks == 1 then "" else "s" end) running (weight \($cw), cap \($maxc))") ]) as $warn
    | ([ (select($lvl >= 4) | "pressure critical"),
         (select($lvl == 2 and ($rate == null)) | "pressure at warn, swap rate not known yet"),
         (select($lvl == 2 and $rate != null and $rate >= $c.maxSwapoutMBPerMin) | "pressure at warn and swapping \($rate) MB/min"),
         (select($lvl == 2 and $sfree != null and $sfree < $c.minSwapFreeMB) | "pressure at warn and only \($sfree) MB swap free"),
         (select($lpc >= $c.maxLoadPerCore and ($l5 / $cpu) >= $c.maxLoadPerCore and $lpc <= $c.redLoadPerCore) | "load \($l1) is over \($c.maxLoadPerCore) per core"),
         (select($cw >= $maxc) | "\($p.checks) heavy checks already running (weight \($cw), cap \($maxc))") ]) as $hold
    | { time:$t, level:(if ($red | length) > 0 then "red" elif ($warn | length) == 0 and ($rate == null or $rate < 1) then "green" else "yellow" end),
        reasons:(if ($red | length) > 0 then $red else $warn end),
        admit:(($red | length) == 0 and ($hold | length) == 0), hold:($red + $hold | unique),
        memoryTight:($lvl >= 2 or ($rate // 0) >= 1 or ($free >= 0 and $free < 10) or ($sfree != null and $sfree < $c.minSwapFreeMB and ($lvl >= 2 or ($free >= 0 and $free < 20)))),
        pressure:{level:$lvl, name:({"1":"normal","2":"warn","4":"critical"}[$lvl | tostring] // "unknown")},
        memory:{totalMB:$mem, freePct:(if $free < 0 then null else $free end)},
        swap:{totalMB:$st, usedMB:$su, freeMB:$sfree, swapoutMBPerMin:$rate},
        load:{one:$l1, five:$l5, fifteen:$l15, cores:$cpu, perCore:$lpc},
        checks:{running:$p.checks, weight:$cw, cap:$maxc, runs:($p.runs // [])}, claudeSessions:$p.sessions, groups:$p.groups, top:$p.top }'"${5:+ | $5}"
}

# perf_snapshot [<prev>]: raw + procs + judge. Without <prev>, the newest stored sample ≥ 30 s old is used.
perf_snapshot() {
  local raw procs prev="${1:-}"
  raw="$(perf_raw)" || return 1; procs="$(perf_procs "$(echo "$raw" | awk '{print $5}')")" || return 1
  [ -n "$prev" ] || prev="$(perf_prev_sample "${raw%% *}" 30)"
  perf_judge "$raw" "$procs" "$(perf_conf)" "$prev"
}

perf_print() {  # stdin: status JSON
  jq -r '
    def mb: if . == null then "–" elif . >= 1024 then "\(. / 1024 * 10 | round / 10) GB" else "\(.) MB" end;
    "Performance: \(.level | ascii_upcase)" + (if (.reasons | length) > 0 then " – " + (.reasons | join("; ")) else "" end),
    "  memory pressure \(.pressure.name) · \(.memory.freePct // "–") % free (of \(.memory.totalMB | mb))",
    "  swap \(.swap.usedMB | mb) used, \(.swap.freeMB | mb) free · swapping out \(.swap.swapoutMBPerMin // "–") MB/min",
    "  load \(.load.one) / \(.load.five) / \(.load.fifteen) on \(.load.cores) cores (\(.load.perCore) per core)",
    "  \(.claudeSessions) Claude Code session\(if .claudeSessions == 1 then "" else "s" end) · \(.checks.running) heavy check\(if .checks.running == 1 then "" else "s" end) running (weight \(.checks.weight // .checks.running), cap \(.checks.cap))",
    (if (.cloudFit.fit // 0) > 0 then "  \(.cloudFit.fit) of \(.cloudFit.count) local sessions need nothing of this Mac (\(.cloudFit.mb | mb)): could run in the cloud (deploys cloud-fit)" else empty end),
    (.checks.runs // [] | .[:5][] | "    \(.name) pid \(.pid): weight \(.weight)" + (if .workers > 0 then ", \(.workers) workers" else "" end)),
    "  heavy command now: " + (if .admit then "may start" else "waits (" + (.hold | join("; ")) + ")" end),
    "", "  BIGGEST GROUPS",
    (.groups[:6][] | "    \(.mb | mb | . + "        " | .[:9]) \(.label) (\(.count))"),
    "", "  TOP PROCESSES", (.top[] | "    \(.mb | mb | . + "        " | .[:9]) \(.name) [\(.group)] pid \(.pid)"),
    (if .agents then "", "  Deploy Center: \(.agents.runs) runs, \(.agents.processes) bash processes" else empty end),
    (if (.runaways // [] | length) > 0 then "", "  KEEPING A CORE BUSY", (.runaways[] | "    \(.min) min  \(.name) pid \(.pid)") else empty end)'
}

perf_dur() {  # perf_dur 10m|90s|1h|1.5h|90 → seconds; anything else fails instead of ending deploys in $(( ))
  if [[ "${1:-}" =~ ^[0-9]+\.[0-9]+[smh]$ ]]; then   # 1.5h: a decimal is worked out by awk (bash has no fractions)
    awk -v v="${1%[smh]}" -v u="${1: -1}" 'BEGIN { printf "%d\n", v * (u == "h" ? 3600 : u == "m" ? 60 : 1) }'; return 0
  fi
  [[ "${1:-}" =~ ^[0-9]+[smh]?$ ]] || return 1
  case "$1" in *m) echo $(( ${1%m} * 60 )) ;; *h) echo $(( ${1%h} * 3600 )) ;; *s) echo "${1%s}" ;; *) echo "$1" ;; esac
}

# A process id that lives: kill -0 answers "not permitted" (EPERM) for another user's process, which is alive all the same.
declare -F pid_alive >/dev/null || pid_alive() { kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }
# Seconds since the file changed; 999999 (old) when that cannot be read, so a lock of unknown age is not kept for ever.
perf_age() { local m; m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || { echo 999999; return 0; }; echo $(( $(date +%s) - m )); }
perf_lock() {  # mkdir lock with pid and time; a lock of a dead process, or one without a pid after 30 s, is broken
  local l="$PERF_DIR/admit.lock" i=0 pid age t
  mkdir -p "$PERF_DIR" 2>/dev/null || return 1
  while ! mkdir "$l" 2>/dev/null; do
    pid="$(cat "$l/pid" 2>/dev/null || true)"; age="$(perf_age "$l")"
    if { [ -z "$pid" ] && [ "$age" -gt 30 ]; } || { [ -n "$pid" ] && ! pid_alive "$pid"; }; then
      # Moved away first (one rename wins); if what was moved is not what was judged (a new holder made it in between),
      # it is given back, as lock_clear_stale does.
      t="$l.stale.$$.$RANDOM"
      if mv "$l" "$t" 2>/dev/null; then
        if [ "$(cat "$t/pid" 2>/dev/null || true)" = "$pid" ]; then rm -rf "$t"; else [ -e "$l" ] || mv "$t" "$l" 2>/dev/null || true; rm -rf "$t"; fi
      fi
      continue
    fi
    i=$((i + 1)); [ "$i" -lt 50 ] || return 1; sleep 0.2
  done
  ( set -C; echo "$$" > "$l/pid" ) 2>/dev/null || return 1   # O_EXCL: of two mkdirs that both "succeeded", one holds it
}
# Only our own lock: one that was broken and taken by another process stays theirs.
perf_unlock() { [ "$(cat "$PERF_DIR/admit.lock/pid" 2>/dev/null || true)" = "$$" ] && rm -rf "$PERF_DIR/admit.lock"; return 0; }

# The line of waiting heavy commands: perf/queue/<epoch>.<pid>, one file per command that had to wait. Only the oldest
# live one may start; a newcomer does not jump the line while others wait. A file whose process is gone (a hook that
# timed out, a killed shell) is removed by whoever looks next.
# A ticket is live when its process is, and (a ticket made with a start time) is the same process: a pid that another program got
# since would keep the ticket, and the line, for ever.
perf_ticket_live() {  # perf_ticket_live <ticket name> <pid>
  local st="" now
  pid_alive "$2" || return 1
  IFS= read -r st < "$PERF_DIR/queue/$1" 2>/dev/null || true
  [ -z "$st" ] && return 0
  now="$(ps -o lstart= -p "$2" 2>/dev/null)" || return 0
  [ -z "$now" ] || [ "$now" = "$st" ]
}
perf_queue_head() {  # the oldest live ticket's name, or nothing; removes dead ones
  local f p
  for f in "$PERF_DIR/queue"/*; do
    [ -e "$f" ] || continue; f="${f##*/}"
    p="${f#*.}"; case "$p" in ''|*[!0-9]*) rm -f "$PERF_DIR/queue/$f"; continue ;; esac
    if perf_ticket_live "$f" "$p"; then echo "$f"; return 0; fi
    rm -f "$PERF_DIR/queue/$f"
  done
}
perf_queue_ahead() {  # perf_queue_ahead <my ticket or nothing>: how many live tickets are older than mine
  local f p n=0
  for f in "$PERF_DIR/queue"/*; do
    [ -e "$f" ] || continue; f="${f##*/}"
    [ "$f" != "$1" ] || break
    p="${f#*.}"; case "$p" in ''|*[!0-9]*) continue ;; esac
    ! perf_ticket_live "$f" "$p" || n=$((n + 1))
  done
  echo "$n"
}

# perf_wait_main [--max-wait 10m] [--fail-open] [--quiet] [--light|--pool]: 0 when a heavy command may start, 75 when the Mac stayed red
# for the whole wait (and no --fail-open). Every error of the guard itself is 0: it never stops work on its own fault.
# Herd protection: when the load dips, the waiting commands do not all start at once. They start one after the other,
# oldest first (perf/queue), at least `stagger` seconds apart, and a command that had to wait needs `settle` readings
# in a row (default 2, `pollEvery` apart) with room before it starts, so a short dip lets none of them through.
PERF_TICKET=""
# The three fields a waiting round needs (level, admit, the hold reasons), unit-separated, taken in perf_judge's own jq.
# --pool: the command starts a worker pool (a full test run, a build), about (cores - 1) / 4: it starts only when that
# fits under the cap on top of what runs, or nothing heavy runs. Without it, a command counts as 1 and the cap holds.
PERF_WAIT_PICK='((.checks.weight // .checks.running // 0)) as $w
  | (if $pool == 1 then ([1, (.load.cores - 1) / 4] | max) else 0 end) as $e
  | (if .admit == true and $pool == 1 and $w > 0 and ($w + $e) > .checks.cap
     then {a: false, h: ["a full run (weight \($e * 100 | round / 100)) does not fit next to heavy checks of weight \($w) (cap \(.checks.cap))"]}
     else {a: (.admit == true), h: (.hold // [])} end) as $r
  | [(.level // ""), ($r.a | tostring), ($r.h | join("; "))] | join("\u001f")'
perf_wait_main() {
  local rc
  PERF_TICKET=""
  perf_wait_loop "$@"; rc=$?
  [ -z "$PERF_TICKET" ] || rm -f "$PERF_DIR/queue/$PERF_TICKET"
  PERF_TICKET=""
  return "$rc"
}
perf_wait_loop() {
  local maxw="" failopen=0 quiet=0 light=0 pool=0 conf start now snap prev="" raw last="" lastsay=0 stag poll settle lvl admit hold ok=0 need=1 head ahead
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --max-wait) maxw="${2:-}"; shift ;;
      --fail-open) failopen=1 ;;
      --quiet) quiet=1 ;;
      --light) light=1 ;;
      --pool) pool=1 ;;
      *) echo "Unknown option $1. Usage: deploys perf wait [--max-wait 10m] [--fail-open] [--quiet] [--light|--pool]" >&2; return 2 ;;
    esac
    shift
  done
  [ "${DEPLOYS_PERF_GATE:-1}" != 0 ] || return 0
  # Paused by hand (perf brake pause, the app, Shortcuts): let everything start until then.
  [ "$(perf_brake_until)" -le "$(date +%s)" ] || return 0
  conf="$(perf_conf 2>/dev/null)" || return 0
  local cmaxw=""
  IFS=$'\037' read -r stag poll settle cmaxw <<<"$(jq -r '[(.stagger | floor), (.pollEvery | floor), ((.settle // 2) | floor), .maxWait] | map(tostring) | join("\u001f")' <<<"$conf" 2>/dev/null || printf '20\03710\0372\03710m')"
  [ -n "$maxw" ] || maxw="$cmaxw"
  maxw="$(perf_dur "$maxw")" || maxw=""; case "$maxw" in ''|*[!0-9]*) maxw=600 ;; esac
  case "$settle" in ''|*[!0-9]*|0) settle=1 ;; esac
  start="$(date +%s)"
  while :; do
    raw="$(perf_raw 2>/dev/null)" || return 0
    [ -n "$prev" ] || prev="$(perf_prev_sample "${raw%% *}" 30)"
    snap="$(PERF_POOL="$pool" perf_judge "$raw" "$(PERF_PROCS_UNSORTED=1 perf_procs "$(echo "$raw" | awk '{print $5}')" 2>/dev/null || echo '{"sessions":0,"checks":0,"groups":[],"top":[]}')" "$conf" "$prev" "$PERF_WAIT_PICK" 2>/dev/null)" || return 0
    [ -n "$snap" ] || return 0
    IFS=$'\037' read -r lvl admit hold <<<"$snap"
    PERF_LAST_LEVEL="$lvl"
    # The next reading measures the swap rate against this one (at least 5 s apart).
    prev="${raw%% *} $(echo "$raw" | awk '{print $11}')"
    # --light (a targeted run: one test file, eslint on a few files): it costs about one core for seconds, so it waits
    # only while the Mac is red, not in the line, not for the cap or the stagger.
    if [ "$light" = 1 ] && [ "$lvl" != red ]; then
      [ -z "$last" ] || [ "$quiet" = 1 ] || echo "perf: room now, starting." >&2
      return 0
    fi
    if [ "$admit" = true ]; then ok=$((ok + 1)); else ok=0; need="$settle"; fi
    head="$(perf_queue_head)"
    if [ "$admit" = true ] && [ -n "$head" ] && [ "$head" != "$PERF_TICKET" ]; then
      ahead="$(perf_queue_ahead "$PERF_TICKET")"
      last="in line behind $ahead earlier heavy command(s)"
      [ "$ahead" -gt 0 ] || last="waiting for its turn"
    elif [ "$admit" = true ] && [ "$ok" -lt "$need" ]; then
      last="room again, checking that it lasts ($ok of $need readings)"
    elif [ "$admit" = true ]; then
      perf_lock || return 0
      now="$(date +%s)"
      if [ $(( now - $(perf_stamp last-admit) )) -ge "$stag" ]; then
        echo "$now" > "$PERF_DIR/last-admit"; perf_unlock
        [ -z "$last" ] || [ "$quiet" = 1 ] || echo "perf: room now, starting." >&2
        return 0
      fi
      perf_unlock
      last="another heavy command started just now"
    else
      last="$hold"
    fi
    # Had to wait: take a place in the line (once).
    if [ -z "$PERF_TICKET" ] && mkdir -p "$PERF_DIR/queue" 2>/dev/null; then
      PERF_TICKET="$(printf '%010d.%s' "$start" "$$")"
      { ps -o lstart= -p "$$" 2>/dev/null || true; } > "$PERF_DIR/queue/$PERF_TICKET" 2>/dev/null || PERF_TICKET=""
    fi
    now="$(date +%s)"
    if [ $(( now - start )) -ge "$maxw" ]; then
      if [ "$lvl" = red ] && [ "$failopen" = 0 ]; then
        echo "perf: the Mac is overloaded ($last). Not started after waiting $(( (now - start) / 60 )) min. Do not retry right away: wait some minutes, or run it in a cloud session, or queue it for the night: deploys night-queue add -- <the command>." >&2
        return 75
      fi
      [ "$quiet" = 1 ] || echo "perf: waited $(( (now - start) / 60 )) min ($last); starting anyway." >&2
      return 0
    fi
    if [ "$quiet" = 0 ] && [ $(( now - lastsay )) -ge 60 ]; then
      echo "perf: waiting for room ($last) – $(( now - start ))s of ${maxw}s" >&2; lastsay="$now"
    fi
    sleep "$poll"
  done
}

# The load brake (perf wait/gate and the Claude Code hook) paused by hand until a time: brake-paused-until holds it.
perf_brake_until() { local u; u="$(cat "$PERF_DIR/brake-paused-until" 2>/dev/null)"; case "$u" in ''|*[!0-9]*) echo 0 ;; *) echo "$u" ;; esac; }

# perf_brake_main [status|pause [30m|2h]|on] [--json]: pause the load brake for a while (at most 24 h; 1 h without a
# time) or switch it back on. It switches itself back on when the time is over; nothing is stopped or started here.
perf_brake_main() {
  local sub="${1:-status}" now until dur
  now="$(date +%s)"
  case "$sub" in
    status) ;;
    pause)
      dur="$(perf_dur "${2:-1h}" 2>/dev/null)" || dur=""
      case "$dur" in ''|*[!0-9]*|0) echo "Usage: deploys perf brake pause [30m|2h] (at most 24h)" >&2; return 2 ;; esac
      [ "$dur" -le 86400 ] || dur=86400
      mkdir -p "$PERF_DIR" && echo $(( now + dur )) > "$PERF_DIR/brake-paused-until" || return 1 ;;
    on|resume) rm -f "$PERF_DIR/brake-paused-until" ;;
    *) echo "Usage: deploys perf brake [status|pause [30m|2h]|on] [--json]" >&2; return 2 ;;
  esac
  until="$(perf_brake_until)"
  [ "$until" -gt "$now" ] || { until=0; rm -f "$PERF_DIR/brake-paused-until"; }
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson u "$until" --argjson n "$now" '{paused: ($u > 0), until: (if $u > 0 then $u else null end), minutesLeft: (if $u > 0 then ((($u - $n) + 59) / 60 | floor) else 0 end)}'
  elif [ "$until" -gt 0 ]; then
    echo "perf brake: paused, heavy commands start without waiting. Back on in $(( (until - now + 59) / 60 )) min (deploys perf brake on: now)."
  else
    echo "perf brake: on, heavy commands wait while the Mac is overloaded."
  fi
}

perf_gate_main() {  # perf gate [options] -- <command…>: wait, then run it with its exit code
  local opts=() rc
  # Options first; the command starts at `--` or at the first word that is not an option (deploys itself drops `--`).
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --) shift; break ;;
      --max-wait) opts+=("$1" "${2:-}"); shift ;;
      --fail-open|--quiet|--light|--pool) opts+=("$1") ;;
      *) break ;;
    esac
    shift
  done
  [ "$#" -gt 0 ] || { echo "Usage: deploys perf gate [--max-wait 10m] [--fail-open] [--quiet] [--light|--pool] -- <command…>" >&2; return 2; }
  PERF_LAST_LEVEL=""
  perf_wait_main ${opts[@]+"${opts[@]}"}; rc=$?
  [ "$rc" = 0 ] || return "$rc"
  # Background QoS (efficiency cores, low I/O priority; no admin needed) while the Mac is busy, or always:
  # perf.json "lowPriority": "busy" (default, yellow or red), "always" or false.
  local lp tp="${DEPLOYS_PERF_TASKPOLICY:-/usr/sbin/taskpolicy}"
  lp="$(perf_conf 2>/dev/null | jq -r '.lowPriority | tostring' 2>/dev/null)"
  if [ -x "$tp" ] && { [ "$lp" = always ] || { [ "$lp" = busy ] && { [ "$PERF_LAST_LEVEL" = yellow ] || [ "$PERF_LAST_LEVEL" = red ]; }; }; }; then
    # through bash, so a script without a #! line still runs (taskpolicy itself cannot start one)
    "$tp" -b /bin/bash -c '"$@"' perf-gate "$@"; return
  fi
  "$@"
}

# `perf status --json` is asked by many hooks at once (a gate before every command): within DEPLOYS_PERF_CACHE_SECS (10, 0 in test runs; 0 =
# off) they share the answer of the one that measured, instead of each reading sysctl, ps and the sessions.
perf_status_main() {
  local raw procs snap cf_file="$PERF_DIR/status-json.cache" ttl="${DEPLOYS_PERF_CACHE_SECS:-$([ -n "${DEPLOYS_TESTING:-}" ] && echo 0 || echo 10)}" mt
  if [ "${json:-0}" = 1 ] && [[ "$ttl" =~ ^[1-9][0-9]*$ ]] && [ -s "$cf_file" ]; then
    mt="$(stat -c %Y "$cf_file" 2>/dev/null || stat -f %m "$cf_file" 2>/dev/null || echo 0)"
    if [ $(( $(date +%s) - mt )) -lt "$ttl" ]; then cat "$cf_file"; rmdir "$PERF_DIR/status-json.lock" 2>/dev/null || true; return 0; fi   # the lock: lib/perffast.sh
  fi
  raw="$(perf_raw)" || { echo "perf: could not read the system figures (sysctl)" >&2; return 1; }
  procs="$(perf_procs "$(echo "$raw" | awk '{print $5}')")" || return 1
  snap="$(perf_judge "$raw" "$procs" "$(perf_conf)" "$(perf_prev_sample "${raw%% *}" 30)")" || return 1
  [ "${DEPLOYS_PERF_NORECORD:-0}" = 1 ] || { perf_record "${raw%% *}" "$(echo "$raw" | awk '{print $11}')"; perf_peak_note "$snap"; }
  ! declare -F perflevel_view >/dev/null || snap="$(perflevel_view "$snap")"   # lib/x-perf-level.sh: one odd reading does not change the level
  # Which local sessions could run in the cloud (lib/x-cloud-fit.sh; only through deploys).
  local cf; if declare -F cloudfit_summary >/dev/null && cf="$(cloudfit_summary)" && [ -n "$cf" ]; then
    snap="$(jq -c --argjson cf "$cf" '. + {cloudFit: $cf}' <<<"$snap")"; fi
  # Processes that keep a core busy for long, and the deploys runs going on (lib/x-cpuhog.sh).
  if declare -F cpuhog_json >/dev/null; then
    snap="$(jq -c --argjson h "$(cpuhog_json)" --argjson a "$(cpuhog_agents)" '. + {runaways: $h, agents: $a}' <<<"$snap" 2>/dev/null || echo "$snap")"; fi
  if [ "${json:-0}" = 1 ]; then
    echo "$snap"
    if [[ "$ttl" =~ ^[1-9][0-9]*$ ]] && mkdir -p "$PERF_DIR" 2>/dev/null; then echo "$snap" > "$cf_file.$$" && mv -f "$cf_file.$$" "$cf_file" || rm -f "$cf_file.$$"; rmdir "$PERF_DIR/status-json.lock" 2>/dev/null || true; fi
  else perf_print <<<"$snap"; ! declare -F perfwarn_note >/dev/null || perfwarn_note; fi   # lib/x-perf-warn.sh: the agent stopped
}

# The brake's log (lib/x-perf-gate.sh): deploys has loaded it, the hook's `bash lib/perf.sh wait` loads it here.
perf_gate_log() {
  declare -F perfgate_tick >/dev/null && return 0
  # shellcheck source=lib/x-perf-gate.sh
  . "$(dirname "${BASH_SOURCE[0]}")/x-perf-gate.sh" 2>/dev/null || true
}

perf_main() {
  local sub="${1:-status}"; [ "$#" -eq 0 ] || shift
  local a rest=()
  # --json belongs to perf itself, not to the command a gate runs.
  if [ "$sub" = gate ]; then rest=("$@"); else for a in "$@"; do case "$a" in --json) json=1 ;; *) rest+=("$a") ;; esac; done; fi
  case "$sub" in
    status) perf_status_main ;;
    wait) perf_gate_log; perf_wait_main ${rest[@]+"${rest[@]}"} ;;
    gate) perf_gate_log; perf_gate_main ${rest[@]+"${rest[@]}"} ;;
    brake) perf_brake_main ${rest[@]+"${rest[@]}"} ;;
    docker|consumers|stop|wake)
      declare -F perfdocker_main >/dev/null || { echo "perf $sub needs lib/perfdocker.sh next to perf.sh" >&2; return 1; }
      perfdocker_main "$sub" ${rest[@]+"${rest[@]}"} ;;
    mcp)
      declare -F perf_mcp_main >/dev/null || { echo "perf mcp needs lib/perfmcp.sh next to perf.sh" >&2; return 1; }
      perf_mcp_main ${rest[@]+"${rest[@]}"} ;;
    maint)
      declare -F perf_maint_main >/dev/null || { echo "perf maint needs lib/perfmaint.sh next to perf.sh" >&2; return 1; }
      perf_maint_main ${rest[@]+"${rest[@]}"} ;;
    finished)
      declare -F perf_finished_main >/dev/null || { echo "perf finished needs lib/perffinished.sh next to perf.sh" >&2; return 1; }
      perf_finished_main ${rest[@]+"${rest[@]}"} ;;
    shed)
      declare -F perf_shed_main >/dev/null || { echo "perf shed needs lib/perfshed.sh next to perf.sh" >&2; return 1; }
      perf_shed_main ${rest[@]+"${rest[@]}"} ;;
    history|export|usage|commands|causes|at|builds|gate-stats|balance|calibrate|metrics|advice|selftest|warn|bench|battery|stacks|cloud) declare -F perf_report_main >/dev/null || { echo "perf $sub runs through deploys (lib/x-perf-report.sh)" >&2; return 1; }; perf_report_main "$sub" ${rest[@]+"${rest[@]}"} ;;
    clean|reap|tick|resume|install|uninstall|hook)
      declare -F perfclean_main >/dev/null || { echo "perf $sub needs lib/perfclean.sh next to perf.sh" >&2; return 1; }
      perfclean_main "$sub" ${rest[@]+"${rest[@]}"} ;;
    *) echo "Usage: deploys perf status|wait|gate|brake|clean|reap|shed|finished|maint|mcp|consumers|docker|stop|wake|resume|history|export|usage|commands|causes|at|builds|gate-stats|balance|calibrate|metrics|advice|selftest|warn|bench|battery|stacks|cloud|install|uninstall|hook [--json]" >&2; return 2 ;;
  esac
}

# Run on its own: `bash lib/perf.sh wait --max-wait 10m` (the hook) or `bash lib/perf.sh status --json`.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  json=0
  _pd="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=lib/perfclean.sh
  [ -f "$_pd/perfclean.sh" ] && . "$_pd/perfclean.sh"
  # shellcheck source=lib/perfdocker.sh
  [ -f "$_pd/perfdocker.sh" ] && . "$_pd/perfdocker.sh"
  # shellcheck source=lib/perfshed.sh
  [ -f "$_pd/perfshed.sh" ] && . "$_pd/perfshed.sh"
  # shellcheck source=lib/perfmcp.sh
  [ -f "$_pd/perfmcp.sh" ] && . "$_pd/perfmcp.sh"
  # shellcheck source=lib/perffinished.sh
  [ -f "$_pd/perffinished.sh" ] && . "$_pd/perffinished.sh"
  # shellcheck source=lib/desktopsessions.sh
  [ -f "$_pd/desktopsessions.sh" ] && . "$_pd/desktopsessions.sh"
  perf_main "$@"; exit $?
fi
