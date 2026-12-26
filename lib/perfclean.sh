# shellcheck shell=bash
# lib/perfclean.sh — the other half of the performance guard (lib/perf.sh): `deploys perf clean` (orphaned dev
# processes), `perf tick` (what the launchd agent runs every minute: a sample, status.json for the app, a notification
# when red for a while, a cleanup pass every 10 minutes), `perf install|uninstall` (the agent) and `perf hook` (the
# Claude Code hook, printed for the person to add). Bash 3.2.
#
# What counts as orphaned (and nothing else is ever stopped), only processes of this user:
#   A  a short-lived check (tsc, vitest, jest worker, eslint, playwright, next build) whose parent is launchd (pid 1),
#      older than 30 minutes: its session or terminal is gone;
#   B  any node / check / dev server whose working folder is inside a .claude/worktrees/<name> folder that no longer
#      exists, older than 10 minutes, with no live Claude Code session above it.
#   P  a test browser (Playwright's, Chrome for Testing, chrome-headless-shell) whose parent is launchd, older than
#      30 minutes: stopped with its process group (its renderers);
#   C  a dev server (next dev, vite) started without a terminal, older than 2 hours, with no live Claude Code session
#      above it or in its folder: only listed, stopped only with --dev.
#   S  a dev server nobody uses any more (lib/perfshed.sh): only listed here, stopped under memory pressure.
# Never: a process launchd runs as a job, one listening on a TCP port (except C), Claude, Docker, databases, your
# Chrome (/Applications/Google Chrome.app), Xcode.
# The agent only reports (dry run) unless it was installed with --clean; `perf clean --yes` stops them by hand.

PERF_PROTECT_RE='Claude\.app|claude-code/|/\.local/bin/claude|Docker|com\.docker|postgres|mysqld|mariadb|redis|mongod|/Applications/Google Chrome\.app|/Applications/Chromium\.app|Xcode\.app|(^|/)xcodebuild( |$)|launchd'
PERF_LABEL="${DEPLOYS_PERF_LABEL:-app.deploycenter.perf}"

perf_log() { mkdir -p "$PERF_DIR" 2>/dev/null; printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$PERF_DIR/clean.log" 2>/dev/null || true; }

# perf_candidates: TSV `pid<TAB>rule<TAB>age s<TAB>args` of the processes rules A and B find. Inputs are fixtures in tests.
perf_candidates() {
  local me jobs listen cwds
  me="$(id -u)"
  jobs="$(perf_src launchctl launchctl list | awk 'NR > 1 && $1 ~ /^[0-9]+$/ {print $1}' | tr '\n' ' ')"
  listen="$(perf_src listen lsof -nP -iTCP -sTCP:LISTEN -a -u "$me" -Fp | sed -n 's/^p//p' | tr '\n' ' ')"
  # One lsof for the working folders of all node processes (and the checks that run as their own binary).
  cwds="$(perf_src cwd lsof -a -d cwd -u "$me" -c node -c tsc -c esbuild -c next-buil -c vitest -Fpn | awk '/^p/ {p = substr($0, 2)} /^n/ {print p "\t" substr($0, 2)}')"
  { echo "$jobs"; echo "@@"; echo "$listen"; echo "@@"; echo "$cwds"; echo "@@"; perf_src psu ps -U "$me" -o pid=,ppid=,etime=,tty=,args=; } | awk -F'\n' \
    -v self="$$" -v paused=" $(perf_relief_pids) " -v prot="$PERF_PROTECT_RE" -v sess="$(perf_session_cwds 2>/dev/null | tr '\n' '\t')" "$PERF_AWK_FN"'
    function secs(e,   d, n, t, s) { d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
      n = split(e, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
    function isdev(a,   w) { w = base(substr(a, 1, index(a " ", " ") - 1))
      return ischeck(a) || a ~ /next dev|vite( |$)/ || w ~ /^(node|esbuild|next-server|next-router-worker)$/ || a ~ /next dev|next-server|vite( |$)/ }
    $0 == "@@" { part++; next }
    part == 0 { n = split($0, t, " "); for (i = 1; i <= n; i++) job[t[i]] = 1; next }
    part == 1 { n = split($0, t, " "); for (i = 1; i <= n; i++) lis[t[i]] = 1; next }
    part == 2 { if ($0 != "") { split($0, c, "\t"); cwd[c[1]] = c[2] } next }
    { line = $0; sub(/^ +/, "", line); split(line, f, " "); pid = f[1]; pp = f[2]; et = f[3]
      a = line; sub(/^[0-9]+ +[0-9]+ +[^ ]+ +[^ ]+ +/, "", a); P[pid] = pp; A[pid] = a; AGE[pid] = secs(et); TTY[pid] = f[4]; order[++np] = pid }
    END {
      for (k = 1; k <= np; k++) { pid = order[k]; a = A[pid]
        if (pid == self || (pid in job) || a ~ prot || index(paused, " " pid " ")) continue
        rule = ""; live = 0; q = P[pid]; hops = 0
        while (q > 1 && hops < 40) { if (A[q] ~ /claude-code\/[^ ]*\/claude( |$)|\/claude\/versions\/[0-9][^ \/]*( |$)|@anthropic-ai\/claude-code\/cli\.js|\/bin\/claude( |$)/) live = 1; q = P[q]; hops++ }
        if (a ~ /next dev|vite( |$)/ && TTY[pid] ~ /^\?+$/ && AGE[pid] > 7200 && !live) {
          ns = split(sess, ss, "\t"); insess = 0
          for (i = 1; i <= ns; i++) if (ss[i] != "" && (pid in cwd) && index(cwd[pid] "/", ss[i] "/") == 1) insess = 1
          if (!insess) { printf "%s\t%s\t%d\t%s\n", pid, "C", AGE[pid], substr(a, 1, 200); continue } }
        if (pid in lis) continue
        if (P[pid] == 1 && AGE[pid] > 1800 && a ~ /ms-playwright|Chrome for Testing|chrome-headless-shell|headless_shell/) rule = "P"
        else if (P[pid] == 1 && AGE[pid] > 1800 && ischeck(a)) rule = "A"
        else if ((pid in cwd) && cwd[pid] ~ /\/\.claude\/worktrees\/[^\/]+/ && AGE[pid] > 600 && isdev(a)) {
          match(cwd[pid], /.*\/\.claude\/worktrees\/[^\/]+/)
          wt = substr(cwd[pid], RSTART, RLENGTH)
          # a live session above it keeps it
          if (!live) rule = "B:" wt }
        if (rule != "") printf "%s\t%s\t%d\t%s\n", pid, rule, AGE[pid], substr(a, 1, 200) } }' \
  | while IFS="$(printf '\t')" read -r pid rule age args; do
      # B needs the worktree folder to be gone; checked here, where the file system is (a fixture names a made-up one).
      case "$rule" in B:*) [ ! -d "${rule#B:}" ] || continue; rule="B" ;; esac
      printf '%s\t%s\t%s\t%s\n' "$pid" "$rule" "$age" "$args"
    done
}

perf_ident() { ps -o lstart=,args= -p "$1" 2>/dev/null; }  # start time + args: the same process, not a reused pid

# perf_clean_main [--dry-run|--yes] [--quiet]: list (default) or stop the orphans; TERM, then KILL after 10 s.
perf_clean_main() {
  local doit=0 quiet=0 dev=0 list pid rule age args n=0 ids="" id tgt pg
  while [ "$#" -gt 0 ]; do
    case "$1" in --yes) doit=1 ;; --dry-run) doit=0 ;; --quiet) quiet=1 ;; --dev) dev=1 ;;
      *) echo "Usage: deploys perf clean [--dry-run|--yes] [--dev] [--json]" >&2; return 2 ;; esac
    shift
  done
  list="$(perf_candidates 2>/dev/null || true)"
  # Rule S (lib/perfshed.sh) is only listed here; it stops under memory pressure through perf shed or the agent.
  local shed="" quit=""; ! declare -F perf_shed_main >/dev/null || { shed="$(perf_shed_main --tsv --snap '{}' 2>/dev/null || true)"; quit="$(perf_quit_plan 2>/dev/null || true)"; }
  if [ "${json:-0}" = 1 ]; then
    printf '%s\n' "$list" | jq -Rsc --argjson y "$doit" --argjson d "$dev" --arg s "$shed" --arg q "$quit" '[split("\n")[] | select(length > 0) | split("\t") | {pid:(.[0] | tonumber), rule:.[1], ageS:(.[2] | tonumber), args:.[3]}] | {stopped:($y == 1), processes:(map(. + {stops:($y == 1 and (.rule != "C" or $d == 1))})
      + [$s | split("\n")[] | select(length > 0) | split("\t") | {pid:(.[0] | tonumber), rule:"S", reason:.[1], ageS:(.[2] | tonumber), mb:(.[3] | tonumber), args:.[4], stops:false}]),
      apps:[$q | split("\n")[] | select(length > 0) | split("\t") | select(.[0] != "#") | {name:.[0], mb:(.[1] | tonumber), idleMin:(.[2] | tonumber)}]}'
  fi
  if [ -n "$shed" ] && [ "$quiet" = 0 ] && [ "${json:-0}" != 1 ]; then
    printf '%s\n' "$shed" | awk -F'\t' '{ printf "would stop  %s  rule S (under memory pressure, with --shed)  %d min  %s MB  %s  %s\n", $1, $3 / 60, $4, $2, $5 }'
  fi
  if [ -n "$quit" ] && [ "$quiet" = 0 ] && [ "${json:-0}" != 1 ]; then
    printf '%s\n' "$quit" | awk -F'\t' '$1 == "#" { print "apps: " $2; next } { printf "would quit app  %s  %s MB  idle %s min  (when red with memory pressure for 5 min, like Cmd-Q, by the Deploy Center app)\n", $1, $2, $3 }'
  fi
  if [ -z "$list" ]; then
    [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "perf clean: no orphaned dev processes."
    perf_log "clean: none"; return 0
  fi
  while IFS="$(printf '\t')" read -r pid rule age args; do
    [ -n "$pid" ] || continue; n=$((n + 1))
    if [ "$doit" = 1 ] && { [ "$rule" != C ] || [ "$dev" = 1 ]; }; then
      id="$(perf_ident "$pid")"; [ -n "$id" ] || continue
      # A test browser goes with its process group (the renderers), when it leads one.
      tgt="$pid"; pg="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')"; [ "$rule" != P ] || [ "$pg" != "$pid" ] || tgt="-$pid"
      kill -TERM -- "$tgt" 2>/dev/null && { ids="$ids$pid"$'\t'"$id"$'\n'; perf_log "clean: TERM $tgt (rule $rule, $((age / 60)) min) $args"; }
      [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "stopped  $pid  rule $rule  $((age / 60)) min  $args"
    else
      perf_log "clean (dry run): would stop $pid (rule $rule, $((age / 60)) min) $args"
      [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "would stop  $pid  rule $rule$( [ "$rule" = C ] && echo " (needs --dev)")  $((age / 60)) min  $args"
    fi
  done <<<"$list"
  if [ -n "$ids" ]; then
    sleep "${DEPLOYS_PERF_KILL_AFTER:-10}"
    while IFS="$(printf '\t')" read -r pid id; do
      [ -n "$pid" ] || continue
      # Only the same process (start time and args unchanged) gets the KILL.
      if [ "$(perf_ident "$pid")" = "$id" ]; then { kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null; } && perf_log "clean: KILL $pid (did not stop on TERM)"; fi
    done <<<"$ids"
  fi
  [ "$doit" = 1 ] || [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "($n found; dry run, nothing was stopped. deploys perf clean --yes stops them.)"
}

# --- reap: every process class that costs memory, with one rule each ---------------------------------------------
# Classes (the topmost process of each tree counts, with everything below it):
#   check        lint, typecheck, test, build runs (ischeck in PERF_AWK_FN), not in watch mode
#   testbrowser  Playwright's browsers, Chrome for Testing, chrome-headless-shell (not --headed / --ui debug runs)
#   mcp          MCP servers
#   npmexec      `npm exec` / `npx` runs that are none of the above
#   devserver    next dev, vite, webpack-dev, nodemon, and checks in watch mode (tsc -w, vitest without run)
# Verdicts, and what the agent does on its own (after the person installed it with --reap):
#   hang     a check older than reap.limitMin (45) with no CPU progress for reap.stallMin (15) and over reap.stallMB
#            (500), or older than reap.hardLimitMin (90) at all: stopped. A test browser that stalls: reported.
#            Hang limits shrink with pressure (yellow x0.6, red x0.35; at least 5 min, 15 for checks).
#   orphan   its parent is launchd (the session is gone): check after 10 min, mcp after 10, npmexec and testbrowser
#            after 30: stopped. These waits never shrink.
#   useless  a dev server without a terminal, with no Claude Code session above it or in its folder, for 2 h:
#            reported, stopped only by a click or --pid.
# Never: Claude, your Chrome, databases, Docker, launchd jobs, a stopped process (state T, a debugger), anything under
# an editor (VS Code, Cursor, Xcode) or a debugger, and deploys itself (PERF_PROTECT_RE and the checks below).
# CPU progress: perf/cpu.tsv (pid, start, cpu seconds, last change), rewritten by every reap with the live processes.

# perf_reap_list <level>: JSON [{pid, class, verdict, auto, reason, ageS, mb, pids, folder, key, args}].
perf_reap_list() {
  local lvl="${1:-green}" conf rows roots now cpu jobs fac=1
  conf="$(perf_conf)"; now="$(perf_now)"
  jobs="$(perf_src launchctl launchctl list | awk 'NR > 1 && $1 ~ /^[0-9]+$/ {print $1}' | tr '\n' ' ')"   # a launchd job is never an orphan
  [ "$lvl" = yellow ] && fac=0.6
  [ "$lvl" = red ] && fac=0.35
  cpu="$PERF_DIR/cpu.tsv"; mkdir -p "$PERF_DIR" 2>/dev/null; [ -f "$cpu" ] || : > "$cpu"
  rows="$( { cat "$cpu"; echo "@@"; perf_src psr ps -U "$(id -u)" -o pid=,ppid=,etime=,rss=,stat=,time=,tty=,args=; } \
    | awk -v prot="$PERF_PROTECT_RE|/deploys( |$)|lib/perf\\.sh" -v now="$now" -v sess="$(perf_session_cwds 2>/dev/null | tr '\n' '\t')" -v jobs=" $jobs" \
      -v c="$(jq -r '(.reap // {}) as $r | [($r.limitMin // 45), ($r.hardLimitMin // 90), ($r.stallMin // 15), ($r.stallMB // 500), ($r.devserverIdleMin // 120)] | map(tostring) | join(" ")' <<<"$conf")" \
      -v per="$(jq -r '((.reap // {}).perCommand // {}) | to_entries | map("\(.key)=\(.value)") | join(",")' <<<"$conf")" \
      -v f="$fac" -v cpuf="$cpu.new" "$PERF_AWK_FN"'
    function secs(e,   d, n, t, s, i) { d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
      n = split(e, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
    function cls(a,   w) { w = base(substr(a, 1, index(a " ", " ") - 1))
      if (a ~ /ms-playwright|Chrome for Testing|chrome-headless-shell|headless_shell/) return "testbrowser"
      if (a ~ /mcp-server|-mcp( |$)|\/mcp\/server|modelcontextprotocol|mcp\.mjs/) return "mcp"
      if (ischeck(a)) return (a ~ / (--watch|-w|watch)( |$)/ || (script(a) == "vitest" || w == "vitest") && a !~ / run( |$)/) ? "devserver" : "check"
      if (a ~ /next dev|vite( |$)|webpack-dev|nodemon/) return "devserver"
      if (w == "npx" || (w == "npm" && a ~ /^[^ ]+ exec /)) return "npmexec"
      return "" }
    $0 == "@@" { part = 1; next }
    part == 0 { split($0, x, "\t"); OS[x[1]] = x[2]; OC[x[1]] = x[3]; OT[x[1]] = x[4]; next }
    { line = $0; sub(/^ +/, "", line); split(line, f6, " "); pid = f6[1]
      a = line; sub(/^[0-9]+ +[0-9]+ +[^ ]+ +[0-9]+ +[^ ]+ +[^ ]+ +[^ ]+ +/, "", a)
      P[pid] = f6[2]; AGE[pid] = secs(f6[3]); R[pid] = f6[4]; ST[pid] = f6[5]; CPU[pid] = secs(f6[6]); TTY[pid] = f6[7]; A[pid] = a
      order[++n] = pid; C[pid] = cls(a); kids[f6[2]] = kids[f6[2]] " " pid }
    function tree(p,   k, m, i) { list = list "," p; mb += R[p]; m = split(kids[p], k, " "); for (i = 1; i <= m; i++) tree(k[i]) }
    function tcpu(p,   k, m, i, s) { s = CPU[p]; m = split(kids[p], k, " "); for (i = 1; i <= m; i++) s += tcpu(k[i]); return s }
    function lim(x, floor) { x = x * f; return x < floor ? floor : x }
    END { split(c, L, " "); lim1 = lim(L[1], 15); np = split(per, pc, ","); for (i = 1; i <= np; i++) { split(pc[i], kv, "="); PER[kv[1]] = kv[2] }
      for (j = 1; j <= n; j++) { p = order[j]; k = C[p]; if (k == "" || A[p] ~ prot || ST[p] ~ /T/ || index(jobs, " " p " ") > 0) continue
        # the topmost of its class; nothing under an editor, a debugger or a protected process
        up = 0; bad = 0; live = 0; q = P[p]; h = 0
        while (q > 1 && h < 40) { if (C[q] == k) up = 1
          if (A[q] ~ /Code Helper|Visual Studio Code|Cursor\.app|Xcode\.app|lldb|--inspect/ || ST[q] ~ /T/) bad = 1
          if (A[q] ~ /claude-code\/[^ ]*\/claude( |$)|\/claude\/versions\/[0-9][^ \/]*( |$)|@anthropic-ai\/claude-code\/cli\.js|\/bin\/claude( |$)/) live = 1; q = P[q]; h++ }
        if (up || bad) continue
        # CPU progress: same process (start within 5 s), cpu seconds unchanged since OT
        # the whole tree: an idle vitest or tsc parent with busy workers still works
        start = now - AGE[p]; last = now; tc = tcpu(p)
        if ((p in OS) && OS[p] - start < 6 && start - OS[p] < 6 && tc - OC[p] < 1 && OC[p] - tc < 1) last = OT[p]
        printf "%s\t%d\t%.2f\t%d\n", p, start, tc, last > cpuf
        stall = (now - last >= L[3] * 60 && R[p] / 1024 >= L[4])
        v = "ok"; auto = 0; why = ""; orph = (P[p] == 1)
        # the command, for reap.perCommand (its hard limit): lint, verify, tsc, eslint, next build ...
        w = base(substr(A[p], 1, index(A[p] " ", " ") - 1)); key = (w ~ /^(node|bun|deno|npx|npm|pnpm|yarn|rtk)$/ && script(A[p]) != "") ? script(A[p]) : w
        sub(/:.*/, "", key); if (A[p] ~ /next build|^next-build/) key = "next build"
        lim2 = lim((key in PER) ? PER[key] : L[2], 15)
        if (k == "check") {
          if (orph && AGE[p] > 600) { v = "orphan"; auto = 1; why = "its session is gone" }
          else if (AGE[p] > lim2 * 60) { v = "hang"; auto = 1; why = "over " int(lim2) " min" }
          else if (AGE[p] > lim1 * 60 && stall) { v = "hang"; auto = 1; why = "over " int(lim1) " min without CPU progress" } }
        else if (k == "testbrowser") {
          if (orph && AGE[p] > 1800) { v = "orphan"; auto = 1; why = "its test run is gone" }
          else if (A[p] !~ /--headed|--ui|PWDEBUG/ && AGE[p] > lim(60, 5) * 60 && stall) { v = "hang"; why = "no CPU progress" } }
        else if (k == "mcp") { if (orph && AGE[p] > 600) { v = "orphan"; auto = 1; why = "its session is gone" } }
        else if (k == "npmexec") { if (orph && AGE[p] > 1800) { v = "orphan"; auto = 1; why = "its session is gone" } }
        else if (k == "devserver" && TTY[p] ~ /^\?+$/ && !live && AGE[p] > L[5] * 60) {
          ins = 0; ns = split(sess, ss, "\t"); for (i = 1; i <= ns; i++) if (ss[i] != "" && index(A[p], ss[i]) > 0) ins = 1
          if (!ins) { v = "useless"; why = "no Claude Code session for " int(L[5] / 60) " h" } }
        list = ""; mb = 0; tree(p)
        printf "%s\t%s\t%s\t%d\t%s\t%d\t%d\t%s\t%s\t%s\n", p, k, v, auto, why, AGE[p], mb / 1024, substr(list, 2), substr(A[p], 1, 200), key } }')"
  [ ! -f "$cpu.new" ] || mv -f "$cpu.new" "$cpu"
  [ -n "$rows" ] || { echo '[]'; return 0; }
  roots="$(printf '%s\n' "$rows" | awk -F'\t' '$3 != "ok" || $2 == "check" {print $1}' | tr '\n' ',' | sed 's/,$//')"
  printf '%s\n' "$rows" | jq -Rsc --arg sess "$(perf_session_cwds 2>/dev/null | tr '\n' '\t')" --arg cwds "$( [ -z "$roots" ] || perf_src reapcwd lsof -a -d cwd -p "$roots" -Fpn | awk '/^p/ {p = substr($0, 2)} /^n/ {print p "\t" substr($0, 2)}')" '
    ($cwds | split("\n") | map(select(length > 0) | split("\t") | {(.[0]): .[1]}) | add // {}) as $cwd
    | [split("\n")[] | select(length > 0) | split("\t")
       | {pid:(.[0] | tonumber), class:.[1], verdict:.[2], auto:(.[3] == "1"), reason:.[4], ageS:(.[5] | tonumber), mb:(.[6] | tonumber),
          pids:(.[7] | split(",") | map(tonumber)), args:.[8], key:.[9]}
       | .folder = ($cwd[.pid | tostring] // null)
       # a session whose folder the process itself works in still wants it, whatever its arguments say
       | .folder as $f | if .verdict == "useless" and $f != null and ($sess | split("\t") | any(. != "" and (($f + "/") | startswith(. + "/")))) then .verdict = "ok" | .reason = "" else . end] | sort_by(-.mb)'
}

# perf_reap_main [--dry-run|--yes] [--pid N] [--all] [--quiet] [--notify]: stop what the agent may stop (verdict with
# auto), or with --pid one listed tree of any verdict (the app's click). --all lists every class member.
perf_reap_main() {
  local doit=0 quiet=0 notify=0 all=0 only="" lvl list sel n=0 freed=0 r pid id ids=""
  while [ "$#" -gt 0 ]; do
    case "$1" in --yes) doit=1 ;; --dry-run) doit=0 ;; --quiet) quiet=1 ;; --notify) notify=1 ;; --all) all=1 ;;
      --pid) only="${2:-}"; shift; case "$only" in ''|*[!0-9]*) echo "perf reap: --pid takes a process id" >&2; return 2 ;; esac ;;
      *) echo "Usage: deploys perf reap [--dry-run|--yes] [--pid N] [--all] [--json]" >&2; return 2 ;; esac
    shift
  done
  lvl="$(perf_snapshot 2>/dev/null | jq -r .level 2>/dev/null || echo green)"
  list="$(perf_reap_list "$lvl")" || return 0
  if [ -n "$only" ]; then
    sel="$(jq -c --argjson p "$only" '[.[] | select(.pid == $p)]' <<<"$list")"
    [ "$sel" != '[]' ] || { echo "perf reap: $only is not a listed check, test browser, MCP server, npm exec or dev server (deploys perf reap --all)" >&2; return 1; }
  else sel="$(jq -c '[.[] | select(.auto)]' <<<"$list")"; fi
  if [ "${json:-0}" = 1 ]; then jq -c --argjson y "$doit" --arg l "$lvl" '{level:$l, stopping:($y == 1), runs:.}' <<<"$( [ "$all" = 1 ] && echo "$list" || jq -c '[.[] | select(.verdict != "ok")]' <<<"$list")"
  elif [ "$quiet" = 0 ]; then
    jq -r --arg h "$HOME" '.[] | "\(.verdict | ascii_upcase | . + "       " | .[:8]) \(.pid)  \(.class)  \(.ageS / 60 | floor) min  \(.mb) MB  \(if .reason != "" then .reason + "  " else "" end)\((.folder // "") | sub("^" + $h; "~"))\(if .verdict != "ok" and (.auto | not) then "  (report only)" else "" end)"' \
      <<<"$( [ "$all" = 1 ] && echo "$list" || jq -c '[.[] | select(.verdict != "ok")]' <<<"$list")"
    [ "$(jq -r '[.[] | select(.verdict != "ok")] | length' <<<"$list")" != 0 ] || echo "perf reap: nothing hangs or is orphaned."
  fi
  [ "$doit" = 1 ] || { [ "$sel" = '[]' ] || [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "(dry run, nothing was stopped. deploys perf reap --yes stops the ones not marked report only.)"; return 0; }
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    for pid in $(jq -r '.pids[]' <<<"$r"); do
      id="$(perf_ident "$pid")"; [ -n "$id" ] || continue
      kill -TERM "$pid" 2>/dev/null && ids="$ids$pid"$'\t'"$id"$'\n'
    done
    n=$((n + 1)); freed=$((freed + $(jq -r .mb <<<"$r")))
    perf_log "reap: stopped $(jq -r '"\(.pid) \(.class) (\(.verdict): \(.reason)) after \(.ageS / 60 | floor) min, \(.mb) MB, \(.pids | length) processes, in \(.folder // "?"): \(.args)"' <<<"$r")"
  done <<<"$(jq -c '.[]' <<<"$sel")"
  if [ -n "$ids" ]; then
    sleep "${DEPLOYS_PERF_KILL_AFTER:-10}"
    while IFS="$(printf '\t')" read -r pid id; do
      [ -n "$pid" ] || continue
      if [ "$(perf_ident "$pid")" = "$id" ]; then kill -KILL "$pid" 2>/dev/null && perf_log "reap: KILL $pid (did not stop on TERM)"; fi
    done <<<"$ids"
  fi
  [ "$n" = 0 ] && return 0
  local gb; gb="$(awk -v m="$freed" 'BEGIN { printf "%.1f", m / 1024 }')"
  [ "$quiet" = 1 ] || [ "${json:-0}" = 1 ] || echo "Stopped $n process tree(s), about $gb GB RSS."
  [ "$notify" != 0 ] || return 0
  if declare -F disk_de >/dev/null && disk_de; then
    perf_notify "$n $([ "$n" = 1 ] && echo "hängender oder verwaister Prozessbaum" || echo "hängende oder verwaiste Prozessbäume") gestoppt" "Etwa ${gb/./,} GB. Details: ~/.config/deploys/perf/clean.log"
  else perf_notify "Stopped $n hung or orphaned process tree$([ "$n" = 1 ] || echo s)" "About $gb GB. Details: ~/.config/deploys/perf/clean.log"; fi
}

perf_notify() {  # perf_notify <title> <text>
  if [ -n "${DEPLOYS_PERF_NOTIFY_CMD:-}" ]; then "$DEPLOYS_PERF_NOTIFY_CMD" "$1" "$2"; return; fi
  command -v osascript >/dev/null 2>&1 || return 0
  osascript -e 'on run a' -e 'display notification (item 2 of a) with title (item 1 of a)' -e 'end run' "$1" "$2" >/dev/null 2>&1 || true
}

# perf_tick: one run of the agent. Writes perf/status.json (the app and the MCP server read it), a sample, the
# red-since time; notifies once red for notifyAfterMin (at most every notifyEveryMin); cleanup every 10 min.
perf_tick_main() {
  local raw procs conf snap now lvl since last top
  conf="$(perf_conf)"; raw="$(perf_raw)" || return 0; procs="$(perf_procs "$(echo "$raw" | awk '{print $5}')")" || return 0
  now="${raw%% *}"
  snap="$(perf_judge "$raw" "$procs" "$conf" "$(perf_prev_sample "$now" 30)")" || return 0
  perf_record "$now" "$(echo "$raw" | awk '{print $11}')"
  snap="$(perf_with_limits "$snap" "$conf" 2>/dev/null || echo "$snap")"
  ! declare -F perflevel_tick >/dev/null || snap="$(perflevel_tick "$snap")"   # lib/x-perf-level.sh: two equal readings
  ! declare -F perfstore_status >/dev/null || snap="$(perfstore_status "$snap")"   # lib/x-perf-store.sh
  perf_history_add "$snap"
  mkdir -p "$PERF_DIR"; echo "$snap" > "$PERF_DIR/status.json.$$" && mv -f "$PERF_DIR/status.json.$$" "$PERF_DIR/status.json"
  lvl="$(jq -r .level <<<"$snap")"
  ! declare -F perfstore_tick >/dev/null || perfstore_tick "$snap" || true   # hourly.jsonl, daily.jsonl
  # A gap (restart, the agent paused): "red since" from before says nothing about now.
  local seen; seen="$(cat "$PERF_DIR/last-tick" 2>/dev/null || true)"; echo "$now" > "$PERF_DIR/last-tick"
  [[ "$seen" =~ ^[0-9]+$ ]] && [ $(( now - seen )) -le 600 ] || rm -f "$PERF_DIR/red-since"
  if [ "$lvl" = red ]; then
    [ -f "$PERF_DIR/red-since" ] || echo "$now" > "$PERF_DIR/red-since"
    since="$(cat "$PERF_DIR/red-since")"; last="$(cat "$PERF_DIR/last-notify" 2>/dev/null || echo 0)"
    if [ $(( now - since )) -ge $(( $(jq -r '.notifyAfterMin | floor' <<<"$conf") * 60 )) ] \
       && [ $(( now - last )) -ge $(( $(jq -r '.notifyEveryMin | floor' <<<"$conf") * 60 )) ]; then
      top="$(jq -r '[.groups[] | select(.key != "other")][:3] | map("\(.label) \(.mb / 1024 * 10 | round / 10) GB") | join(", ")' <<<"$snap")"
      if declare -F disk_de >/dev/null && disk_de; then   # perf_judge's red reasons, in German
        perf_notify "Mac seit $(( (now - since) / 60 )) Min. überlastet" "Größte: $top. $(jq -r '.reasons[0] // ""
          | sub("^kernel memory pressure is critical$"; "Arbeitsspeicher kritisch knapp") | sub("^swap almost full and still growing$"; "Auslagerungsspeicher fast voll und wächst")
          | sub("^load (?<l>\\S+) is over (?<m>\\S+) per core$"; "Last \(.l), mehr als \(.m) pro Kern") | sub("^only (?<f>\\S+) % memory free$"; "nur \(.f) % Arbeitsspeicher frei")' <<<"$snap")"
      else perf_notify "Mac overloaded for $(( (now - since) / 60 )) min" "Biggest: $top. $(jq -r '.reasons[0] // ""' <<<"$snap")"; fi
      echo "$now" > "$PERF_DIR/last-notify"; perf_log "notify: red for $(( (now - since) / 60 )) min ($top)"
    fi
  else
    rm -f "$PERF_DIR/red-since"
  fi
  perf_lower_checks "$lvl" || true
  perf_pause_checks "$snap" || true
  ! declare -F perfuse_tick >/dev/null || perfuse_tick "$snap" || true   # lib/x-perf-usage.sh: CPU time per session, check runs, causes
  ! declare -F perfwarn_tick >/dev/null || perfwarn_tick "$snap" || true   # lib/x-perf-warn.sh: what is about to go wrong
  [ ! -f "$(perf_relief_file)" ] || perf_relief_resume >/dev/null || true
  ! declare -F perfbench_tick >/dev/null || perfbench_tick "$snap" || true   # monthly, only when switched on; before the upkeep, which runs throttled
  # The upkeep takes minutes on a busy Mac. As the agent it is a run of its own, so the next reading is not late.
  if [ "${DEPLOYS_LOG_ROTATE:-}" = 1 ] && [ -n "${SELF:-}" ] && declare -F disk_run_limited >/dev/null; then
    if ! job_locked "$CONFIG_DIR/locks/agent-perf-upkeep"; then disk_run_limited --own --detach perf tick --upkeep </dev/null > "$PERF_DIR/upkeep.log" 2>&1 & fi
  else perf_upkeep "$snap" "$conf"; fi
  ! declare -F perfstore_fast >/dev/null || perfstore_fast "$(jq -r 'if .level == "green" then .levelRaw // .level else .level end' <<<"$snap")" || true   # every 5 s while the Mac is busy: last, it fills the minute
  ! declare -F perfsense_cost >/dev/null || perfsense_cost || true
  return 0
}

# perf_agent_run: launchd counts its minute from the end of a run. One that filled the minute (a busy Mac) would leave out every
# second reading, so the agent then goes on itself, well within the 15 minutes lib/x-single.sh gives it.
perf_agent_run() {
  local all=0
  while :; do
    SECONDS=0; ( perf_tick_main ); all=$((all + SECONDS))
    [ "${DEPLOYS_LOG_ROTATE:-}" = 1 ] && [ "$SECONDS" -ge "${DEPLOYS_PERF_ROUND_SECS:-45}" ] && [ "$all" -lt 480 ] || return 0
  done
}

# perf_upkeep [<status JSON> <perf.json>]: what the agent does beside measuring, one run at a time (lib/x-single.sh).
# Without arguments (`perf tick --upkeep`) from the status the agent has just written; nothing when that is old.
perf_upkeep() {
  local snap="${1:-}" conf="${2:-}" now lvl lastc
  if [ -z "$snap" ]; then
    snap="$(jq -c --argjson n "$(perf_now)" 'select((.time | type) == "number" and .time > $n - 300)' "$PERF_DIR/status.json" 2>/dev/null)" || return 0
    [ -n "$snap" ] || return 0
    conf="$(perf_conf)"
  fi
  IFS=' ' read -r now lvl <<<"$(jq -r '"\(.time) \(.level)"' <<<"$snap")"
  if [ "$(jq -r '(.reap // {}).enabled // false' <<<"$conf")" = true ] && [ $(( now - $(perf_stamp last-reap) )) -ge 300 ]; then
    echo "$now" > "$PERF_DIR/last-reap"; json=0 perf_reap_main --yes --quiet --notify || true
  fi
  if declare -F perfdocker_idle_tick >/dev/null && [ $(( now - $(perf_stamp last-docker) )) -ge 300 ]; then
    echo "$now" > "$PERF_DIR/last-docker"; perfdocker_idle_tick "$lvl" "$(jq -r '.memoryTight // false' <<<"$snap")" || true
  fi
  ! declare -F perf_shed_tick >/dev/null || perf_shed_tick "$snap" || true
  ! declare -F perf_finished_tick >/dev/null || perf_finished_tick || true
  ! declare -F disk_tick >/dev/null || disk_tick || true
  ! declare -F idlearch_tick >/dev/null || idlearch_tick || true   # lib/x-idle-archive.sh
  ! declare -F cloudmove_tick >/dev/null || cloudmove_tick || true   # lib/x-cloud-move.sh
  ! declare -F opussaver_tick >/dev/null || opussaver_tick || true   # lib/x-opus-saver.sh
  ! declare -F pgidle_tick >/dev/null || pgidle_tick || true   # lib/x-pgidle.sh
  ! declare -F cp_auto_tick >/dev/null || cp_auto_tick || true   # lib/claudeprofiles.sh
  ! declare -F memhog_tick >/dev/null || memhog_tick || true   # lib/x-memhog.sh: one notification per memory hog
  ! declare -F cpuhog_tick >/dev/null || cpuhog_tick || true   # lib/x-cpuhog.sh: a core busy for long
  ! declare -F clean_tick >/dev/null || clean_tick "$lvl" || true
  ! declare -F perf_maint_tick >/dev/null || perf_maint_tick || true   # lib/perfmaint.sh: weekly upkeep, lowest priority
  ! declare -F wtdeps_tick >/dev/null || wtdeps_tick || true   # lib/x-worktree-deps.sh: new worktrees get node_modules as a clone
  ! declare -F log_rotate >/dev/null || [ -z "$(find "$PERF_DIR/clean.log" -size +1024k 2>/dev/null)" ] || mv -f "$PERF_DIR/clean.log" "$PERF_DIR/clean.log.1"
  declare -F perf_caches >/dev/null && perf_caches measure >/dev/null 2>&1 &
  lastc="$(cat "$PERF_DIR/last-clean" 2>/dev/null || echo 0)"
  if [ $(( now - lastc )) -ge 600 ]; then
    echo "$now" > "$PERF_DIR/last-clean"
    if [ "$(jq -r .clean <<<"$conf")" = true ]; then json=0 perf_clean_main --yes --quiet; else json=0 perf_clean_main --dry-run --quiet; fi
  fi
  ! declare -F perfstacks_tick >/dev/null || perfstacks_tick "$snap" || true   # lib/x-perf-stacks.sh: memory per Docker stack
  ! declare -F perfbat_tick >/dev/null || perfbat_tick "$snap" || true   # lib/x-perf-bench.sh: battery once a week
  ! declare -F perfsense_tick >/dev/null || perfsense_tick "$snap" || true   # lib/x-perf-sense.sh: sizes once a day
  return 0
}

# perf_check_trees: the processes of this user's running check runs, one line "root<TAB>pid<TAB>stat<TAB>args" per
# process (a run is its topmost check and everything below it, as perf_procs counts it). Never protected processes
# (PERF_PROTECT_RE: Claude, Xcode, databases ...), never deploys itself. Fixture "psl" in tests.
perf_check_trees() {
  perf_src psl ps -axo pid=,ppid=,uid=,stat=,args= | awk -v me="$(id -u)" -v self="$$" -v prot="$PERF_PROTECT_RE|/deploys( |$)|lib/perf[a-z]*\\.sh" "$PERF_AWK_FN"'
    { pid = $1; pp = $2; a = $0; sub(/^ *[0-9]+ +[0-9]+ +[0-9]+ +[^ ]+ +/, "", a)
      par[pid] = pp; U[pid] = $3; S[pid] = $4; A[pid] = a; C[pid] = ischeck(a) }
    END { for (p in par) { r = ""; q = p
        for (d = 0; d < 40 && (q in par); d++) { if (C[q]) r = q; if (par[q] == q) break; q = par[q] }
        if (r == "" || U[p] != me || p == self || A[p] ~ prot || A[r] ~ prot) continue
        printf "%s\t%s\t%s\t%s\n", r, p, S[p], A[p] } }'
}

# perf_lower_checks <level>: the agent moves running check processes to background priority, so the Mac stays usable
# while they run: `taskpolicy -b -p <pid>` (background QoS on a running process: efficiency cores, low disk and network
# priority, no admin needed; it applies to that process, so every process of the tree gets it, and children started
# later inherit it), else `renice -n 10` (cannot be undone without admin). perf.json "lowPriority": "busy" (default)
# lowers while the Mac is yellow or red and gives the background QoS back (`taskpolicy -B -p`) once it is green, so a
# check runs at full speed on an idle Mac; "always" lowers every check run; false lowers nothing and gives back what was
# lowered. perf/lowered.tsv remembers what was done ("pid<TAB>start time<TAB>tp|nice"), only for the same process.
perf_lower_checks() {
  local lvl="$1" mode tp="${DEPLOYS_PERF_TASKPOLICY:-/usr/sbin/taskpolicy}" f="$PERF_DIR/lowered.tsv" want=0 pid how ls cur n=0 back=0
  local trees new=""
  mode="$(perf_conf 2>/dev/null | jq -r '.lowPriority | tostring' 2>/dev/null)"
  case "$mode" in always) want=1 ;; busy) [ "$lvl" = green ] || want=1 ;; esac
  [ "$want" = 1 ] || [ -s "$f" ] || return 0
  mkdir -p "$PERF_DIR" 2>/dev/null || return 0
  # What was lowered before: keep the entries of processes that still run (same start time), give QoS back when wanted.
  if [ -s "$f" ]; then
    while IFS="$(printf '\t')" read -r pid ls how; do
      case "$pid" in ''|*[!0-9]*) continue ;; esac
      cur="$(perf_relief_lstart "$pid")"
      [ -n "$cur" ] && [ "$cur" = "$ls" ] || continue
      if [ "$want" = 0 ] && [ "$how" = tp ] && [ -x "$tp" ]; then
        "$tp" -B -p "$pid" >/dev/null 2>&1 && { back=$((back + 1)); continue; }
      fi
      new="$new$pid	$ls	$how
"
    done < "$f"
  fi
  if [ "$want" = 1 ]; then
    trees="$(perf_check_trees 2>/dev/null)"
    while IFS="$(printf '\t')" read -r _ pid _ _; do
      case "$pid" in ''|*[!0-9]*) continue ;; esac
      case "$new" in "$pid	"*|*"
$pid	"*) continue ;; esac
      ls="$(perf_relief_lstart "$pid")"; [ -n "$ls" ] || continue
      if [ -x "$tp" ] && "$tp" -b -p "$pid" >/dev/null 2>&1; then how=tp
      elif renice -n 10 -p "$pid" >/dev/null 2>&1; then how="nice"
      else continue; fi
      new="$new$pid	$ls	$how
"; n=$((n + 1))
    done <<EOF3
$trees
EOF3
  fi
  if [ -n "$new" ]; then printf '%s' "$new" > "$f.$$" && mv -f "$f.$$" "$f"; else rm -f "$f"; fi
  [ "$n" = 0 ] || perf_log "priority: $n check process(es) moved to background priority (level $lvl)"
  [ "$back" = 0 ] || perf_log "priority: $back check process(es) back to normal priority (level $lvl)"
  return 0
}

# perf_pause_checks <status JSON>: when the load is over redLoadPerCore (red, 4 per core), the agent pauses check runs
# (SIGSTOP for every process of the tree) and continues them (SIGCONT) when the load has fallen: one run a minute while
# it is under 3/4 of that, all at once under maxLoadPerCore. The oldest run keeps going, so work still finishes. A run
# is always continued after pauseChecks.maxMin (10) minutes, whatever the load; that goes to the journal, and so does
# each pause; a run continued that way is not paused again. Only with perf.json "pauseChecks": {"enabled": true} (`deploys perf install --pause-checks --yes`): a
# paused check also holds the Claude Code session that waits for it. perf/checks-paused.tsv holds
# "root<TAB>pid<TAB>start time<TAB>paused at"; only the same process (start time) gets its SIGCONT. A process that was
# already stopped (a debugger, the app's "Relieve") is left as it is. `deploys perf resume --yes` continues all.
# Every append and rewrite of that file runs under job_lock, and a row is written before its SIGSTOP: a `perf resume`
# beside the tick, or a tick killed in between, must not leave a stopped process that no file names.
# `deploys` defines plural; lib/perf.sh run alone (the tests, the agent) needs it too.
declare -F plural >/dev/null || plural() { if [ "$1" = 1 ]; then echo "$1 $2"; else echo "$1 $3"; fi; }
perf_paused_file() { echo "$PERF_DIR/checks-paused.tsv"; }
# shellcheck source=lib/x-joblock.sh
declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
perf_pause_journal() { declare -F journal_add >/dev/null || return 0; journal_add local "$1" "$2" "$3" 2>/dev/null || true; }
perf_pause_cont() {  # perf_pause_cont <root> <reason>: SIGCONT for that run's paused processes, drop them from the file
  local f r="$1" pid ls n=0
  f="$(perf_paused_file)"; [ -f "$f" ] || { echo 0; return 0; }
  # A lock that stays busy: continue anyway and leave the file, so that no row is lost.
  local locked=0; ! job_lock_wait "$f.lock" 10 || locked=1
  # the workers first, the root last
  while IFS="$(printf '\t')" read -r _ pid ls _; do
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    [ "$(perf_relief_lstart "$pid")" = "$ls" ] && kill -CONT "$pid" 2>/dev/null && n=$((n + 1))
  done < <(awk -F'\t' -v r="$r" '$1 == r { print ($2 == r ? 1 : 0) "\t" $0 }' "$f" | sort -n | cut -f2-)
  if [ "$locked" = 1 ]; then
    awk -F'\t' -v r="$r" '$1 != r' "$f" > "$f.$$" 2>/dev/null
    if [ -s "$f.$$" ]; then mv -f "$f.$$" "$f"; else rm -f "$f" "$f.$$"; fi
    job_unlock "$f.lock"
  fi
  perf_log "pause: CONT run $r ($n processes, $2)"
  echo "$n"
}
perf_pause_checks() {
  local snap="$1" conf on maxmin red lpc maxl f now r pid st a ls since name n oldest roots resumed=0
  conf="$(perf_conf)"; f="$(perf_paused_file)"
  IFS=' ' read -r on maxmin red maxl <<<"$(jq -r '"\((.pauseChecks // {}).enabled == true) \(((.pauseChecks // {}).maxMin // 10) | floor) \(.redLoadPerCore) \(.maxLoadPerCore)"' <<<"$conf")"
  lpc="$(jq -r '.load.perCore // 0' <<<"$snap")"; now="$(perf_now)"
  [ "$on" = true ] || [ -f "$f" ] || return 0
  # 1. Continue: past maxMin always (journal), all when off or the load is low, one run a minute while it falls.
  if [ -f "$f" ]; then
    for r in $(awk -F'\t' -v now="$now" -v m="$maxmin" '$4 <= now - m * 60 { print $1 }' "$f" | sort -u); do
      name="$(awk -F'\t' -v r="$r" '$1 == r { print $5; exit }' "$f")"
      n="$(perf_pause_cont "$r" "past the $maxmin min limit")"; resumed=1
      # once is enough: this run is not paused again
      printf '%s\t%s\n' "$r" "$(perf_relief_lstart "$r")" >> "$PERF_DIR/checks-nopause.tsv"
      perf_pause_journal "${name:-check}" note "Continued a check run (pid $r, $n processes) paused for $maxmin min under load; the limit is $maxmin min"
    done
    if [ -f "$f" ]; then
      if [ "$on" != true ] || awk -v l="$lpc" -v m="$maxl" 'BEGIN { exit !(l < m) }'; then
        for r in $(cut -f1 "$f" | sort -u); do perf_pause_cont "$r" "load $lpc per core" >/dev/null; resumed=1; done
      elif awk -v l="$lpc" -v x="$red" 'BEGIN { exit !(l < x * 0.75) }'; then
        r="$(sort -t "$(printf '\t')" -k4,4n "$f" | head -n 1 | cut -f1)"
        [ -z "$r" ] || { perf_pause_cont "$r" "load $lpc per core" >/dev/null; resumed=1; }
      fi
    fi
  fi
  [ "$on" = true ] && [ "$resumed" = 0 ] || return 0
  awk -v l="$lpc" -v x="$red" 'BEGIN { exit !(l > x) }' || return 0
  # 2. Pause: every run but the oldest one, unless it is paused already or was paused for maxMin once.
  roots="$(perf_check_trees 2>/dev/null)"; [ -n "$roots" ] || return 0
  if [ -f "$PERF_DIR/checks-nopause.tsv" ]; then
    while IFS="$(printf '\t')" read -r r ls; do [ "$(perf_relief_lstart "$r")" != "$ls" ] || printf '%s\t%s\n' "$r" "$ls"; done < "$PERF_DIR/checks-nopause.tsv" > "$PERF_DIR/checks-nopause.tsv.$$"
    mv -f "$PERF_DIR/checks-nopause.tsv.$$" "$PERF_DIR/checks-nopause.tsv"; [ -s "$PERF_DIR/checks-nopause.tsv" ] || rm -f "$PERF_DIR/checks-nopause.tsv"
  fi
  oldest="$(perf_pause_oldest "$(cut -f1 <<<"$roots" | sort -un | paste -sd, -)")"
  mkdir -p "$PERF_DIR" 2>/dev/null || return 0
  for r in $(cut -f1 <<<"$roots" | sort -u); do
    [ "$r" != "$oldest" ] || continue
    ! grep -q "^$r	" "$f" 2>/dev/null || continue
    ! grep -qxF "$r	$(perf_relief_lstart "$r")" "$PERF_DIR/checks-nopause.tsv" 2>/dev/null || continue
    n=0; name=""
    job_lock_wait "$f.lock" 10 || continue
    # the root first, so it starts no new worker, then the rest
    while IFS="$(printf '\t')" read -r _ pid st a; do
      case "$st" in T*) continue ;; esac
      ls="$(perf_relief_lstart "$pid")"; [ -n "$ls" ] || continue
      [ -n "$name" ] || name="$(printf '%s' "$a" | awk '{ n = split($0, w, " "); for (i = 1; i <= n && i <= 4; i++) if (w[i] ~ /(tsc|vitest|jest|eslint|playwright|next|npm|pnpm|yarn|bun)/) { x = w[i]; sub(/.*\//, "", x); print x; exit } }')"
      printf '%s\t%s\t%s\t%s\t%s\n' "$r" "$pid" "$ls" "$now" "${name:-check}" >> "$f" || continue
      kill -STOP "$pid" 2>/dev/null || continue
      n=$((n + 1))
    done < <(awk -F'\t' -v r="$r" '$1 == r' <<<"$roots" | awk -F'\t' -v r="$r" '{ print ($2 == r ? 0 : 1) "\t" $0 }' | sort -n | cut -f2-)
    job_unlock "$f.lock"
    [ "$n" = 0 ] && continue
    perf_log "pause: STOP run $r ($n processes, ${name:-check}), load $lpc per core"
    perf_pause_journal "${name:-check}" shed "Paused a check run (pid $r, $n processes) while the load was $lpc per core; continues when it falls, at the latest in $maxmin min"
  done
  return 0
}
# perf_pause_oldest <pid,pid,...>: the one that runs longest. All ages from one ps: read one after the other on a busy Mac,
# a run that was looked at seconds later seemed older than it is.
perf_pause_oldest() { ps -o pid=,etime= -p "$1" 2>/dev/null | sort -n | awk 'BEGIN { m = -1 } { n = split($2, p, /[-:]/); s = 0
  if (n == 4) s = p[1] * 86400 + p[2] * 3600 + p[3] * 60 + p[4]; else if (n == 3) s = p[1] * 3600 + p[2] * 60 + p[3]; else if (n == 2) s = p[1] * 60 + p[2]
  if (s > m) { m = s; o = $1 } } END { if (o != "") print o }'; }

# What the app paused ("Relieve the Mac", app/Relief.swift): perf/relief-paused.json, [{target, name, deadline,
# procs: [{pid, start, lstart}]}]. The cleanup passes leave those pids alone; the tick sends SIGCONT once a deadline
# (30 min after the pause) is past, so a crashed or force-quit app never leaves anything frozen. Only the same process:
# `ps -o lstart=` must still be the start time the app wrote, a reused pid is skipped.
perf_relief_file() { echo "$PERF_DIR/relief-paused.json"; }
perf_relief_pids() { jq -r '[.[].procs[].pid] | map(tostring) | join(" ")' "$(perf_relief_file)" 2>/dev/null || true; }
perf_relief_lstart() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed 's/  */ /g; s/^ //; s/ $//'; }

# The file is shared with the app: both change it only under perf/relief-paused.json.lock (a folder; mkdir is atomic,
# with the owner's pid in it), so neither drops what the other just added. A lock is taken over only when it is older
# than a minute and its owner is gone (a crashed writer), never while the owner lives, even if it was suspended.
perf_relief_lock() {
  local d i=0 o; d="$(perf_relief_file).lock"
  while ! mkdir "$d" 2>/dev/null; do
    if [ -n "$(find "$d" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      o="$(cat "$d/pid" 2>/dev/null)"
      if [ -z "$o" ] || ! kill -0 "$o" 2>/dev/null; then rm -rf "$d"; continue; fi
    fi
    i=$((i + 1)); [ "$i" -lt 60 ] || return 1
    sleep 0.05
  done
  echo "$$" > "$d/pid"
}
perf_relief_unlock() { rm -rf "$(perf_relief_file).lock" 2>/dev/null || true; }

# perf_relief_resume [all]: SIGCONT for the entries past their deadline (all: every entry). An entry leaves the file only
# when each of its processes was continued, is gone or is another process now (start time changed); one whose state
# could not be read (ps failed, kill failed) stays for the next try. Prints how many were continued.
perf_relief_resume() {
  local f now cut n=0 t pid ls cur bad=""
  f="$(perf_relief_file)"; [ -f "$f" ] || { echo 0; return 0; }
  now="$(perf_now)"; cut="$now"; [ "${1:-}" = all ] && cut=99999999999
  perf_relief_lock || { echo 0; return 0; }
  while IFS="$(printf '\t')" read -r t pid ls; do
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    cur="$(perf_relief_lstart "$pid")"
    if [ -z "$cur" ]; then
      ! kill -0 "$pid" 2>/dev/null || bad="$bad$t
"
    elif [ "$cur" = "$ls" ]; then
      if kill -CONT "$pid" 2>/dev/null; then n=$((n + 1)); perf_log "relief: CONT $pid (paused from the app, $( [ "${1:-}" = all ] && echo "resumed by hand" || echo "past its 30 min limit" ))"
      else bad="$bad$t
"; fi
    fi
  done <<EOF2
$(jq -r --argjson n "$cut" '.[] | select((.deadline // 0) <= $n) | .target as $t | .procs[] | "\($t)\t\(.pid)\t\(.lstart // "")"' "$f" 2>/dev/null)
EOF2
  if ( umask 077; jq -c --argjson n "$cut" --arg bad "$bad" '($bad | split("\n")) as $b | [.[] | select((.deadline // 0) > $n or (.target as $t | any($b[]; . == $t)))]' "$f" > "$f.$$" 2>/dev/null ); then
    if [ "$(cat "$f.$$")" = "[]" ]; then rm -f "$f" "$f.$$"; else mv -f "$f.$$" "$f"; fi
  else rm -f "$f.$$"; fi
  perf_relief_unlock
  echo "$n"
}

# perf_resume_main [--yes]: lists what the app paused; with --yes resumes all of it now.
perf_resume_main() {
  local f n r c; f="$(perf_relief_file)"
  if [ -f "$(perf_paused_file)" ]; then
    if [ "${1:-}" = --yes ]; then
      c=0; for r in $(cut -f1 "$(perf_paused_file)" | sort -u); do c=$((c + $(perf_pause_cont "$r" "resumed by hand"))); done
      echo "perf resume: $c check processes continued."
    else
      awk -F'\t' -v now="$(perf_now)" '!s[$1]++ { printf "paused  check run %s (%s) by the load brake, for %d min\n", $1, $5, (now - $4) / 60 }' "$(perf_paused_file)"
    fi
  fi
  if [ ! -f "$f" ] || [ "$(jq -r 'length' "$f" 2>/dev/null || echo 0)" = 0 ]; then [ -f "$(perf_paused_file)" ] && [ "${1:-}" != --yes ] && echo "deploys perf resume --yes continues them now."; [ -f "$(perf_paused_file)" ] || [ "${1:-}" = --yes ] || echo "perf resume: nothing is paused."; return 0; fi
  if [ "${1:-}" != --yes ]; then
    jq -r --argjson n "$(perf_now)" '.[] | "paused  \(.name)  (\(.procs | length) processes, resumes by itself in \(((.deadline // 0) - $n) / 60 | if . < 0 then 0 else floor end) min)"' "$f"
    echo "deploys perf resume --yes resumes them now."; return 0
  fi
  n="$(perf_relief_resume all)"; echo "perf resume: $(plural "$n" process processes) resumed."
}

perf_hook_json() {  # the PreToolUse entry for ~/.claude/settings.json
  jq -n --arg c "$HOME/.claude/hooks/perf-gate.sh" '{matcher:"Bash", hooks:[{type:"command", command:$c, timeout:660, statusMessage:"Waiting for room on the Mac (perf gate) …"}]}'
}

perfclean_main() {
  local sub="$1" c r; shift
  case "$sub" in
    clean) perf_clean_main "$@" ;;
    reap) perf_reap_main "$@" ;;
    tick) if [ "${1:-}" = --upkeep ]; then perf_upkeep; else perf_agent_run; fi ;;
    resume) perf_resume_main "$@" ;;
    hook)
      echo "The Claude Code hook (integrations/claude-code/hooks/perf-gate.sh): copy it to ~/.claude/hooks/perf-gate.sh"
      echo "and add this entry to \"hooks\".\"PreToolUse\" in ~/.claude/settings.json (nothing is changed here):"
      perf_hook_json ;;
    install)
      local yes=0 clean=0 dock=0 reap=0 shed=0 fin=0 pch=0 a
      for a in "$@"; do case "$a" in --yes) yes=1 ;; --clean) clean=1 ;; --docker) dock=1 ;; --reap) reap=1 ;; --shed) shed=1 ;; --stop-finished) fin=1 ;; --pause-checks) pch=1 ;; *) echo "Usage: deploys perf install [--reap] [--clean] [--docker] [--shed] [--stop-finished] [--pause-checks] --yes" >&2; return 2 ;; esac; done
      [ "$yes" = 1 ] || { echo "perf install writes a launchd agent ($PERF_LABEL, every minute: status, notification, cleanup report). Once a week, while the Mac is green, it also runs the upkeep, which deletes unused Docker images from a registry, old Xcode DerivedData, package caches and old Claude Code /rewind checkpoints, and sets Time Machine exclusions (off: \"maintenance\": {\"enabled\": false} in perf.json). Add --yes to do it; --reap lets it stop hung check runs, --clean orphaned dev processes, --docker idle Docker stacks, --shed unused dev servers and idle Docker stacks under memory pressure, --stop-finished dev servers of finished work, --pause-checks pauses check runs while the load is over 4 per core." >&2; return 2; }
      declare -F job_on >/dev/null || { echo "perf install runs through deploys (deploys perf install --yes)." >&2; return 1; }
      mkdir -p "$(dirname "$PERF_CONF")"
      [ -f "$PERF_CONF" ] || echo '{}' > "$PERF_CONF"
      # Installing again without any of these keeps what was switched on before.
      [ $((clean + dock + reap + shed + fin + pch)) -gt 0 ] || read -r clean dock reap shed fin pch <<<"$(jq -r '[.clean == true, .docker.autoStop == true, .reap.enabled == true, .shed.enabled == true, .stopFinished.enabled == true, .pauseChecks.enabled == true] | map(if . then 1 else 0 end) | join(" ")' "$PERF_CONF" 2>/dev/null || echo "0 0 0 0 0 0")"
      jq -c --argjson c "$clean" --argjson d "$dock" --argjson r "$reap" --argjson s "$shed" --argjson f "$fin" --argjson p "$pch" '.clean = ($c == 1) | .docker = ((.docker // {}) + {autoStop:($d == 1)}) | .reap = ((.reap // {}) + {enabled:($r == 1)}) | .shed = ((.shed // {}) + {enabled:($s == 1)}) | .stopFinished = ((.stopFinished // {}) + {enabled:($f == 1)}) | .pauseChecks = ((.pauseChecks // {}) + {enabled:($p == 1)})' "$PERF_CONF" > "$PERF_CONF.new" && mv -f "$PERF_CONF.new" "$PERF_CONF"
      JOB_NORMAL=1 job_on "$PERF_LABEL" 60 deploys-perf perf tick
      echo "Installed $PERF_LABEL: every minute status and samples, a notification when red for a while, cleanup every 10 min ($( [ "$clean" = 1 ] && echo "stops orphans" || echo "report only" )), Docker idle stop $( [ "$dock" = 1 ] && echo on || echo off ), hung check runs stopped every 5 min $( [ "$reap" = 1 ] && echo on || echo off ), shedding under memory pressure $( [ "$shed" = 1 ] && echo on || echo off ), dev servers of finished work stopped $( [ "$fin" = 1 ] && echo on || echo off ), check runs paused over 4 per core $( [ "$pch" = 1 ] && echo on || echo off ), weekly upkeep (deletes unused Docker images, DerivedData, caches and /rewind checkpoints, sets Time Machine exclusions) $(jq -r 'if .maintenance.enabled == false then "off" else "on, off with \"maintenance\": {\"enabled\": false} in perf.json" end' "$PERF_CONF" 2>/dev/null || echo on). Log: $PERF_DIR/clean.log" ;;
    uninstall)
      declare -F job_off >/dev/null || { echo "perf uninstall runs through deploys." >&2; return 1; }
      ! declare -F perfstore_archive >/dev/null || perfstore_archive
      # The agent's tick is what continues check runs the load brake stopped; without it they stay frozen for good.
      c=0; if [ -f "$(perf_paused_file)" ]; then for r in $(cut -f1 "$(perf_paused_file)" | sort -u); do c=$((c + $(perf_pause_cont "$r" "perf uninstall"))); done; fi
      job_off "$PERF_LABEL"; echo "Removed $PERF_LABEL."; [ "$c" = 0 ] || echo "Continued $(plural "$c" "paused check process" "paused check processes")." ;;
  esac
}
