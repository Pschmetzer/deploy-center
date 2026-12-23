# shellcheck shell=bash
# lib/x-perf-stacks.sh — the memory of Docker stacks over time, the virtual machine around them, open simulators and test browsers, and
# how often the shared build cache had the answer.
#
#   deploys perf stacks [--days 7] [--json]
#
# While Docker runs, the perf agent notes every 10 minutes what each stack holds: perf/stacks.jsonl {t, vm, s: [[name, MB]]}, 14 days.
# vm is what Docker, its helpers and its virtual machine take of the Mac in MB: it stays high after a stack has stopped, since the
# machine gives memory back slowly. Simulators and test browsers: perf/open.json (lib/x-perf-sense.sh).
# The build cache: `deploys build-cache exec` asks Turborepo for its run summary (.turbo/runs/<id>.json in the repo) and notes the folder in
# perf/turbo-dirs; once an hour the finished summaries become perf/buildcache.jsonl {id, t, repo, n, hit, remote, savedS}, 90 days. Only
# counts and the folder's name are kept, no task and no command.
# Sourced by deploys; uses perfdocker_list, perfdocker_have, perf_maint_engine, perfstore_*. Tests: DEPLOYS_PERF_FIXTURE. Bash 3.2.

perfstacks_sample() {  # perfstacks_sample <status JSON> <now>
  local list
  [ $(($2 - $(perf_stamp stacks.stamp))) -ge 590 ] || return 0
  echo "$2" > "$PERF_DIR/stacks.stamp"
  # Never start Docker or OrbStack by asking: only while its program runs.
  [ -n "${DEPLOYS_PERF_FIXTURE:-}" ] || [ -n "$(perf_maint_engine)" ] || return 0
  perfdocker_have || return 0
  list="$(perfdocker_list)" || return 0
  perfstore_put stacks.jsonl "[$(jq -c --argjson t "$2" --argjson s "$1" '{t: $t, n: 1, vm: ([$s.groups[]? | select(.key == "docker") | .mb] | first), s: [.[] | select(.running > 0) | [.stack, .memMB]]}' <<<"$list")]" 2016 14
}

# perfstacks_note_dir <dir>: from `build-cache exec`: Turborepo ran here.
perfstacks_note_dir() {
  local f="$PERF_DIR/turbo-dirs"
  ( umask 077; mkdir -p "$PERF_DIR" && { cat "$f" 2>/dev/null || true; printf '%s\n' "$1"; } | awk '!s[$0]++' | tail -n 50 > "$f.$$" && mv -f "$f.$$" "$f" ) 2>/dev/null || true
}

# perfstacks_turbo: stdin run summaries, one after another: {id, t, n, hit, remote, savedS} each. A run without tasks gives nothing. Pure.
perfstacks_turbo() {
  jq -c 'select(type == "object" and (.id | type) == "string" and (.tasks | type) == "array") | [.tasks[] | .cache | select(type == "object" and (.status == "HIT" or .status == "MISS"))] as $c
    | select(($c | length) > 0 and (.execution.endTime | type) == "number")
    | {id: .id[:40], t: (.execution.endTime / 1000 | floor), n: ($c | length), hit: ($c | map(select(.status == "HIT")) | length),
       remote: ($c | map(select(.status == "HIT" and .source == "REMOTE")) | length), savedS: ($c | map(select(.status == "HIT") | .timeSaved | numbers) | (add // 0) / 1000 | round)}'
}

perfstacks_cache() {  # perfstacks_cache <now>: once an hour, the summaries of the last day
  local d f new="" o
  [ $(($1 - $(perf_stamp buildcache.stamp))) -ge 3500 ] && [ -s "$PERF_DIR/turbo-dirs" ] || return 0
  echo "$1" > "$PERF_DIR/buildcache.stamp"
  while IFS= read -r d; do
    [ -d "$d/.turbo/runs" ] || continue
    while IFS= read -r f; do
      o="$(perfstacks_turbo < "$f" 2>/dev/null)" || o=""
      [ -z "$o" ] || new="$new$(jq -c --arg r "$(basename "$d")" '. + {repo: $r}' <<<"$o")"$'\n'
    done < <(with_timeout 10 find "$d/.turbo/runs" -maxdepth 1 -type f -name '*.json' -mtime -2 2>/dev/null | head -n 100)
  done < "$PERF_DIR/turbo-dirs"
  [ -n "$new" ] || return 0
  ( umask 077; { perfstore_lines "$PERF_DIR/buildcache.jsonl"; jq -sc . <<<"$new"; } | jq -cn --argjson a $(($1 - 90 * 86400)) '[inputs[]] | unique_by(.id) | sort_by(.t) | .[] | select(.t > $a)' > "$PERF_DIR/buildcache.jsonl.$$" ) 2>/dev/null
  perfstore_mv "$PERF_DIR/buildcache.jsonl"
}

perfstacks_tick() {  # perfstacks_tick <status JSON>
  local now; now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  perfstacks_sample "$1" "$now" || true
  perfstacks_cache "$now" || true
}

perfstacks_json() {  # perfstacks_json <now> <days>
  jq -nc --argjson now "$1" --argjson d "$2" --argjson l "$(perfstore_lines "$PERF_DIR/stacks.jsonl")" --argjson b "$(perfstore_lines "$PERF_DIR/buildcache.jsonl")" \
    --slurpfile o <(cat "$PERF_DIR/open.json" 2>/dev/null) '
    ($now - $d * 86400) as $a | ($l | map(select(.t > $a and .t <= $now))) as $x | ($b | map(select(.t > $a and .t <= $now))) as $c
    | (if $x[-1].t > $now - 1500 then $x[-1] else null end) as $cur
    | ($o[0] | select(type == "object" and .t > $now - 900)) // null | . as $open
    | {days: $d, looks: ($x | length), vm: {nowMB: $cur.vm, maxMB: ($x | map(.vm | numbers) | max), stacksMB: (if $cur then [$cur.s[][1]] | add // 0 else null end)},
       stacks: ([$x[] | .t as $t | .s[] | {n: .[0], m: .[1], t: $t}] | group_by(.n) | map(.[0].n as $n
         | {stack: $n, nowMB: (if $cur then ([$cur.s[] | select(.[0] == $n) | .[1]] | first) else null end), meanMB: (map(.m) | add / length | round), maxMB: (map(.m) | max), hours: (length / 6 * 10 | round / 10),
            gbHours: ((map(.m) | add) / 1024 / 6 * 10 | round / 10), trendMB: (if length >= 12 then ((.[-6:] | map(.m) | add / 6) - (.[:6] | map(.m) | add / 6) | round) else null end)}) | sort_by(-.gbHours)),
       simulators: ($open.sims // null), browsers: ($open.browsers // null),
       buildCache: (if ($c | length) == 0 then null else {runs: ($c | length), tasks: ($c | map(.n) | add), hits: ($c | map(.hit) | add), remoteHits: ($c | map(.remote) | add), savedMin: ($c | map(.savedS) | add / 60 | round)} | . + {hitPct: (.hits * 100 / .tasks | round)} end)}'
}

perfstacks_main() {
  local days=7 out
  while [ "$#" -gt 0 ]; do
    case "$1" in --days) days="${2:-}"; [ "$#" -lt 2 ] || shift ;; *) echo "Usage: deploys perf stacks [--days 7] [--json]" >&2; return 2 ;; esac
    shift
  done
  case "$days" in [1-9]|1[0-4]) ;; *) echo "--days takes 1 to 14" >&2; return 2 ;; esac
  out="$(perfstacks_json "$(perf_now)" "$days")" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '
    def mb: if . == null then "–" elif . >= 1024 then "\(. / 1024 * 10 | round / 10) GB" else "\(.) MB" end;
    def pad($n): . + "                              " | .[:$n];
    def age: if . >= 2880 then "\(. / 1440 | floor) d" elif . >= 120 then "\(. / 60 | floor) h" else "\(.) min" end;
    (if .looks == 0 then "No Docker stack was seen in \(.days) days." else
      "DOCKER STACKS, \(.days) DAYS", "  \("stack" | pad(28))\("now" | pad(10))\("mean" | pad(10))\("most" | pad(10))\("ran" | pad(9))trend",
      (.stacks[:15][] | "  \(.stack | pad(27)) \(.nowMB | mb | pad(10))\(.meanMB | mb | pad(10))\(.maxMB | mb | pad(10))\("\(.hours) h" | pad(9))\(if .trendMB == null then "–" elif .trendMB >= 100 then "+\(.trendMB | mb)" elif .trendMB <= -100 then "-\(-.trendMB | mb)" else "steady" end)"),
      (if .vm.nowMB then "  Docker and its virtual machine take \(.vm.nowMB | mb) of the Mac (most \(.vm.maxMB | mb)); the stacks use \(.vm.stacksMB | mb) of it" + (if .vm.nowMB - .vm.stacksMB > 2048 then ". Restarting Docker gives the rest back" else "" end) + "." else empty end) end),
    (if .simulators == null then empty elif (.simulators + .browsers | length) == 0 then "", "No simulator and no test browser is open." else "", "OPEN SIMULATORS AND TEST BROWSERS",
      ((.simulators + .browsers)[] | "  \(.name // "Simulator" | pad(27)) \(.mb | mb | pad(10))open for \(.ageMin | age)") end),
    (if .buildCache then "", "Shared build cache: \(.buildCache.hitPct) % of \(.buildCache.tasks) tasks were there already (\(.buildCache.remoteHits) from the remote cache), about \(.buildCache.savedMin) min saved in \(.buildCache.runs) runs."
      else "", "Shared build cache: no figures yet; they come from runs with deploys build-cache exec." end)' <<<"$out"
}
