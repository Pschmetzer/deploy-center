# shellcheck shell=bash
# lib/x-stuck-checks.sh — `deploys stuck-checks`: test, type-check and browser runs that have run for too long.
#
#   deploys stuck-checks [--json] [--min N] [--pid N] [--yes]
#
# Looks for vitest, jest, tsc, eslint and playwright (and the names in "names") that run longer than the limit AND
# were started under one of your Claude Code or Claude desktop sessions. Only processes of your own user: other
# users' processes, and anything not started from a Claude session (your terminal, an editor, a service), are never
# listed and never touched. Without --yes it only lists. With --yes it ends the listed runs (TERM, then KILL after
# 5 seconds when the same process is still there); --pid N narrows that to one of them. Command lines are not shown:
# they can hold a token, so the list names the tool, the process id and the times.
# A run that is meant to stay (--watch, -w of tsc and vitest, --ui, playwright show-report or test-server) is marked
# "watch": --yes leaves it, only --yes --pid N ends it.
# The limit, in minutes: --min N, else ~/.config/deploys/stuck-checks.json {"limitMin": 30, "perName": {"playwright": 60},
# "names": ["bazel"]}, else 30. `deploys perf reap` is the automatic version for a Mac with the performance guard.
# Tests: DEPLOYS_STUCK_FIXTURE = a folder with ps (pid ppid uid etime time rss command) and uid; the kills go to its file calls.
# Sourced by deploys; uses die_usage and CONFIG_DIR.
# x-command: stuck-checks | test, type-check and browser runs of your Claude sessions that run too long; ends them only with --yes | deploys stuck-checks [--json] [--min N] [--pid N] [--yes]

STUCK_TOOLS="vitest jest tsc eslint playwright"

stuck_conf() {
  local f="$CONFIG_DIR/stuck-checks.json" c='{}'
  [ -f "$f" ] && c="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')"
  jq -nc --argjson c "$c" '{limitMin:30, perName:{}, names:[]} + $c'
}

stuck_uid() { if [ -n "${DEPLOYS_STUCK_FIXTURE:-}" ]; then cat "$DEPLOYS_STUCK_FIXTURE/uid" 2>/dev/null || echo 501; else id -u; fi; }

stuck_ps() {
  if [ -n "${DEPLOYS_STUCK_FIXTURE:-}" ]; then cat "$DEPLOYS_STUCK_FIXTURE/ps" 2>/dev/null
  else ps -axo pid=,ppid=,uid=,etime=,time=,rss=,command= 2>/dev/null; fi
}

# stuck_list <default limit min> <per-name "name=min,…"> <extra names, space separated>: one line per run:
# pid<TAB>tool<TAB>age seconds<TAB>cpu seconds<TAB>rss MB<TAB>processes in its tree<TAB>pid list of the tree<TAB>watch 0|1
stuck_list() {
  stuck_ps | awk -v me="$(stuck_uid)" -v lim="$1" -v per="$2" -v extra="$STUCK_TOOLS $3" '
    function secs(s,   d, n, a, t, i) { d = 0
      if (index(s, "-")) { split(s, a, "-"); d = a[1]; s = a[2] }
      n = split(s, a, ":"); t = 0; for (i = 1; i <= n; i++) t = t * 60 + a[i]
      return t + d * 86400 }
    function base(x) { sub(/.*\//, "", x); return x }
    # a run that stays on purpose: only the words after the tool count (npm -w names a workspace; jest -w, the workers)
    function watches(cmd, name,   t, n, i) {
      n = split(cmd, t, " ")
      for (i = AT + 1; i <= n; i++) {
        if (t[i] ~ /^(--watch|--watchAll|--ui)(=true)?$/ || t[i] == "show-report" || t[i] == "test-server") return 1
        if (t[i] == "-w" && (name == "tsc" || name == "vitest")) return 1 }
      return 0 }
    function tool(cmd,   t, n, i, b, k, p) {
      n = split(cmd, t, " "); b = base(t[1]); AT = 1
      if (b in T) return b
      if (b !~ /^(node|npx|npm|pnpm|yarn|bun|bunx|tsx|ts-node|env|time|nice)$/) return ""
      for (i = 2; i <= n && i <= 6; i++) {
        p = t[i]; if (p ~ /^-/) continue
        AT = i
        k = base(p); sub(/\.(c|m)?js$/, "", k)
        if (k in T) return k
        if (p ~ /\/node_modules\/(@playwright\/test|playwright|playwright-core)\//) return "playwright"
        if (p ~ /\/node_modules\/(vitest|jest|eslint)\//) { k = p; sub(/.*\/node_modules\//, "", k); sub(/\/.*/, "", k); return k }
        if (p ~ /\/typescript\/(bin|lib)\/tsc/) return "tsc"
      }
      return "" }
    BEGIN { n = split(extra, e, " "); for (i = 1; i <= n; i++) T[e[i]] = 1
      n = split(per, e, ","); for (i = 1; i <= n; i++) { split(e[i], kv, "="); if (kv[1] != "") L[kv[1]] = kv[2] } }
    NF >= 7 { pid = $1; P[pid] = $2; U[pid] = $3; AGE[pid] = secs($4); CPU[pid] = secs($5); RSS[pid] = $6
      c = $0; for (i = 1; i <= 6; i++) sub(/^[ \t]*[^ \t]+/, "", c); sub(/^[ \t]+/, "", c); CMD[pid] = c; ids[++np] = pid }
    END {
      for (j = 1; j <= np; j++) { pid = ids[j]
        if (U[pid] != me) continue
        t = tool(CMD[pid]); if (t == "") continue
        l = (t in L) ? L[t] : lim
        if (AGE[pid] < l * 60) continue
        q = P[pid]; h = 0; live = 0
        while ((q in P) && h < 40) { if (CMD[q] ~ /claude-code\/[^ ]*\/claude( |$)|\/claude\/versions\/[0-9][^ \/]*( |$)|@anthropic-ai\/claude-code\/cli\.js|\/bin\/claude( |$)|Claude\.app\/[^ ]*\/claude( |$)|^claude( |$)/ && U[q] == me) live = 1
          q = P[q]; h++ }
        if (!live) continue
        MATCH[pid] = t; if (watches(CMD[pid], t)) W[pid] = 1 }
      # the flag of a tool further down the tree (npm run, then vitest --watch) counts for the whole run
      for (j = 1; j <= np; j++) { pid = ids[j]; if (!(pid in W)) continue
        q = P[pid]; h = 0; while ((q in P) && h < 40) { if (q in MATCH) W[q] = 1; q = P[q]; h++ } }
      for (j = 1; j <= np; j++) { pid = ids[j]; if (!(pid in MATCH)) continue
        q = P[pid]; h = 0; dup = 0
        while ((q in P) && h < 40) { if (q in MATCH) { dup = 1; break } q = P[q]; h++ }
        if (dup) continue
        # the tree below it: every process with this one among its ancestors
        list = pid; cnt = 1; rss = RSS[pid]; cpu = CPU[pid]
        for (k = 1; k <= np; k++) { x = ids[k]; if (x == pid) continue
          q = P[x]; h = 0
          while ((q in P) && h < 40) { if (q == pid) { list = list "," x; cnt++; rss += RSS[x]; cpu += CPU[x]; break } q = P[q]; h++ } }
        printf "%s\t%s\t%d\t%d\t%d\t%d\t%s\t%d\n", pid, MATCH[pid], AGE[pid], cpu, rss / 1024, cnt, list, (pid in W) } }'
}

x_stuck_checks_main() {
  local min="" only="" yes=0 conf per extra rows out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --yes) yes=1 ;;
      --min) min="${2:-}"; shift; case "$min" in ''|*[!0-9]*|0) die_usage "deploys stuck-checks --min takes a number of minutes (1 or more)" ;; esac ;;
      --pid) only="${2:-}"; shift; case "$only" in ''|*[!0-9]*) die_usage "deploys stuck-checks --pid takes a process id" ;; esac ;;
      -h|--help) echo "Usage: deploys stuck-checks [--json] [--min N] [--pid N] [--yes]"; return 0 ;;
      *) die_usage "Usage: deploys stuck-checks [--json] [--min N] [--pid N] [--yes]" ;;
    esac
    shift
  done
  command -v jq >/dev/null 2>&1 || die "stuck-checks needs jq."
  conf="$(stuck_conf)"
  [ -n "$min" ] || min="$(jq -r '.limitMin | if type == "number" and . >= 1 then floor else 30 end' <<<"$conf")"
  per="$(jq -r '.perName | if type == "object" then to_entries | map(select(.value | type == "number") | "\(.key)=\(.value)") | join(",") else "" end' <<<"$conf")"
  extra="$(jq -r '.names | if type == "array" then map(select(type == "string" and test("^[A-Za-z0-9._-]+$"))) | join(" ") else "" end' <<<"$conf")"
  rows="$(stuck_list "$min" "$per" "$extra")"
  if [ -n "$only" ]; then rows="$(printf '%s\n' "$rows" | awk -F '\t' -v p="$only" '$1 == p')"; fi
  out="$(printf '%s\n' "$rows" | jq -Rsc --argjson min "$min" '
    split("\n") | map(select(. != "") | split("\t") | {pid: (.[0] | tonumber), tool: .[1], ageMin: ((.[2] | tonumber) / 60 | floor), cpuSeconds: (.[3] | tonumber),
      memoryMB: (.[4] | tonumber), processes: (.[5] | tonumber), pids: (.[6] | split(",") | map(tonumber)), watch: (.[7] == "1")}) | {limitMin: $min, stuck: .}')"

  if [ "$yes" = 1 ]; then
    local pid ids n=0 id p sigs=""
    if [ "$(jq '.stuck | length' <<<"$out")" = 0 ] && [ -n "$only" ]; then
      echo "stuck-checks: $only is not a listed run (deploys stuck-checks shows them); nothing was stopped." >&2; return 1
    fi
    while IFS= read -r pid; do
      [ -n "$pid" ] || continue
      ids="$(jq -r --argjson p "$pid" '.stuck[] | select(.pid == $p) | .pids | reverse | map(tostring) | join(" ")' <<<"$out")"   # children first
      # Who each one was (start time and command), so a child that outlives its parent is still found for KILL.
      if [ -z "${DEPLOYS_STUCK_FIXTURE:-}" ]; then for id in $ids; do sigs+="$id|$(ps -o lstart=,command= -p "$id" 2>/dev/null)"$'\n'; done; fi
      for id in $ids; do stuck_signal TERM "$id"; done
      n=$((n + 1))
    done < <(jq -r --arg only "$only" '.stuck[] | select($only != "" or (.watch | not)) | .pid' <<<"$out")
    if [ "$n" -gt 0 ]; then
      [ -n "${DEPLOYS_STUCK_FIXTURE:-}" ] || sleep 5
      # Whatever is still there after 5 seconds and is still the same kind of run: KILL.
      local again; again="$(stuck_list "$min" "$per" "$extra")"
      while IFS= read -r pid; do
        [ -n "$pid" ] || continue
        printf '%s\n' "$again" | awk -F '\t' -v p="$pid" '$1 == p { f = 1 } END { exit !f }' || continue
        ids="$(printf '%s\n' "$again" | awk -F '\t' -v p="$pid" '$1 == p { print $7 }' | tr ',' ' ')"
        for p in $ids; do stuck_signal KILL "$p"; done
      done < <(jq -r --arg only "$only" '.stuck[] | select($only != "" or (.watch | not)) | .pid' <<<"$out")
      # The original processes that are still the same ones (same start and command), even when their parent is gone.
      while IFS='|' read -r id p; do
        [ -n "$id" ] && [ -n "$p" ] || continue
        [ "$(ps -o lstart=,command= -p "$id" 2>/dev/null)" = "$p" ] && stuck_signal KILL "$id"
      done <<<"$sigs" || true
    fi
    out="$(jq -c --argjson n "$n" '. + {stopped: $n}' <<<"$out")"
  fi

  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  if [ "$(jq '.stuck | length' <<<"$out")" = 0 ]; then
    echo "No test, type-check or browser run of your Claude sessions has run longer than $min minutes."
    return 0
  fi
  jq -r '.stuck[] | "  \(.pid)  \(.tool)\(if .watch then " (watch)" else "" end)  \(.ageMin) min, \(.cpuSeconds) s of CPU, \(.memoryMB) MB, \(.processes) process\(if .processes == 1 then "" else "es" end)"' <<<"$out" \
    | { echo "Runs of your Claude sessions over $min minutes:"; cat; }
  if [ "$yes" = 1 ]; then echo "Ended: $(jq -r .stopped <<<"$out") run(s) (TERM, then KILL for what stayed)."
  else echo "Nothing was stopped. To end them: deploys stuck-checks --yes   (one: --pid <id>)"; fi
  if [ -z "$only" ] && jq -e 'any(.stuck[]; .watch)' <<<"$out" >/dev/null; then echo "(watch) runs stay on purpose: --yes leaves them; end one with --yes --pid <id>."; fi
}

stuck_signal() {  # stuck_signal <TERM|KILL> <pid>
  if [ -n "${DEPLOYS_STUCK_FIXTURE:-}" ]; then printf '%s %s\n' "$1" "$2" >> "$DEPLOYS_STUCK_FIXTURE/calls"; return 0; fi
  kill -"$1" "$2" 2>/dev/null || true
}
