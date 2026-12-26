# shellcheck shell=bash
# lib/x-perf-causes.sh — why the Mac was full, and what ran then.
#
#   deploys perf causes [--since 24h] [--json]     what caused the red minutes and load spikes, the most frequent first
#   deploys perf why [--json]                      one sentence: what slows the Mac right now
#   deploys perf at <HH:MM | YYYY-MM-DD HH:MM> [--json]   what ran at that time: level, check runs, causes, stops, journal
#   deploys perf builds [--days 7] [--json]        deploys and builds of the journal with the load of the Mac at their start
#
# perfcause_tick (from perfuse_tick, lib/x-perf-usage.sh, once a minute) looks at a minute that was red, or whose peak load was
# over redLoadPerCore, and names the cause: with the cores busy the check runs of one kind in one folder ("3x vitest in
# shop"), the Claude Code session or the app that used the most CPU in that minute; else, with memory short, the group
# with the most memory. Each goes to perf/causes.jsonl; to the journal (platform local, result note) only when the same
# cause was not there for causeEveryMin (30; perf.json, 0: never to the journal) minutes.
# perfbuilds_tick keeps the load at the start of each deploy the journal gets, from the app and the terminal alike, in
# perf/journal-load.jsonl: the journal's own lines are hash-chained and never changed, and the minute history ends after a day.
# Sourced by deploys; uses PERF_DIR, perf_now, perf_stamp, perf_dur, perf_conf, perfuse_* and PERFUSE_JQ, journal_add, journal_file,
# af_mask, perf_history_lines (lib/x-perf-report.sh), control_rows (lib/x-control.sh). Bash 3.2.

# perfcause_from <status JSON> <last history line> <sample lines> <live runs> <sessions> <redLoad> <maxLoad>: the cause as one JSON
# object {t, key, what, n, dir, by, lpc, lvl}, or nothing when the minute was no spike. Pure.
perfcause_from() {
  jq -nc --argjson snap "$1" --argjson h "$2" --arg s "$3" --argjson live "$4" --argjson ses "$5" --argjson red "$6" --argjson max "$7" "$PERFUSE_JQ"'
    ([$snap.load.perCore, (if $h.t == $snap.time then $h.pk.l? else null end)] | map(numbers) | max // 0) as $lpc
    | select($snap.level == "red" or $lpc > $red)
    | ($s | split("\n") | map(select(length > 0) | split("\t"))) as $r
    | ($ses | map({key: .sessionId, value: {title: (.title | .[0:80]), dir: (.cwd | proj)}}) | from_entries) as $info
    | ([$r[] | select(.[0] == "R") | . as $x | ($live | to_entries[] | select(.key | startswith($x[1] + ":")) | .value) as $l
        | {k: $l.k, dir: ($l.dir // ""), sid: $l.sid, cpu: ($x[3] | tonumber)}]) as $runs
    | ($runs | group_by([.k, .dir]) | map({key: "\(.[0].k):\(.[0].dir)", n: length, dir: .[0].dir, cpu: (map(.cpu) | add),
        what: "\(length)x \(.[0].k)\(if .[0].dir != "" then " in \(.[0].dir)" else "" end)"})) as $checks
    # A session without the check runs it started: those are named above.
    | [$r[] | select(.[0] == "S") | . as $x | {key: "session:\($x[1])", n: 1, dir: ($info[$x[1]].dir // ""),
         cpu: (($x[2] | tonumber) - ([$runs[] | select(.sid == $x[1]) | .cpu] | add // 0)),
         what: "Claude Code session \($info[$x[1]].title // "" | if . == "" then "without a title" else "\"" + . + "\"" end)"}] as $sessions
    | [$r[] | select(.[0] == "A") | {key: "app:\(.[1])", n: 1, dir: "", cpu: (.[2] | tonumber), what: .[1]}] as $apps
    | (if $lpc >= $max then ($checks + $sessions + $apps | map(select(.cpu > 0)) | max_by(.cpu)) else null end) as $c
    | ([$snap.groups[]? | select(.key != "other")] | max_by(.mb)) as $g
    | (if $c then $c + {by: "cpu"} elif $g then {key: "memory:\($g.key)", n: $g.count, dir: "", what: "\($g.label), \($g.mb / 1024 | r1) GB of memory", by: "memory"} else empty end)
    | {t: $snap.time, key, what: (.what | gsub("[\\x00-\\x1f\\x7f]"; " ")), n, dir, by, lpc: $lpc, lvl: $snap.level}'
}

perfcause_tick() {  # perfcause_tick <status JSON> <sample lines> <live runs> <sessions>
  local snap="$1" conf red max every last c now key what lpc dir
  perfbuilds_tick || true
  conf="$(perf_conf)"
  IFS=' ' read -r red max every <<<"$(jq -r '"\(.redLoadPerCore) \(.maxLoadPerCore) \((.causeEveryMin | numbers) // 30 | floor)"' <<<"$conf")"
  last="$(tail -n 1 "$PERF_DIR/history.jsonl" 2>/dev/null | jq -c 'select(type == "object")' 2>/dev/null)"; [ -n "$last" ] || last='{}'
  c="$(perfcause_from "$snap" "$last" "$2" "$3" "$4" "$red" "$max")" || return 0
  [ -n "$c" ] || return 0
  IFS=$'\037' read -r now key what lpc dir <<<"$(jq -r '[.t, .key, .what, .lpc, .dir] | map(tostring) | join("\u001f")' <<<"$c")"
  # The cooldown counts from the last journal line with this cause, so a cause that lasts is told again every half hour.
  local told=0
  if [ "$every" -gt 0 ] && declare -F journal_add >/dev/null \
     && [ "$(perfuse_lines causes.jsonl t $((now - every * 60 + 1)) | jq --arg k "$key" 'any(.[]; .key == $k and .j == 1)')" != true ]; then
    journal_add local "${dir:-mac}" note "Mac peak at $(date -r "$now" +%H:%M 2>/dev/null || date -d "@$now" +%H:%M) (load $lpc per core), cause: $what" 2>/dev/null && told=1
  fi
  ( umask 077; jq -c --argjson j "$told" '. + {j: $j}' <<<"$c" >> "$PERF_DIR/causes.jsonl" )
}

perfcause_prune() {  # perfcause_prune <now>
  perfuse_prune causes.jsonl t $(($1 - 14 * 86400)); perfuse_prune journal-load.jsonl t $(($1 - 90 * 86400)); }

perfcause_main() {
  local since=24h sec now out
  while [ "$#" -gt 0 ]; do
    case "$1" in --since) since="${2:-}"; [ "$#" -lt 2 ] || shift ;; *) echo "Usage: deploys perf causes [--since 24h] [--json]" >&2; return 2 ;; esac
    shift
  done
  sec="$(perf_since "$since")" || { echo "--since takes a time such as 90m, 6h or 7d" >&2; return 2; }
  now="$(perf_now)"
  out="$(perfuse_lines causes.jsonl t $((now - sec)) | jq -c --argjson a $((now - sec)) '{since: $a, minutes: length, causes: (group_by(.key)
    | map({key: .[0].key, what: (max_by(.n) | .what), by: .[0].by, minutes: length, red: (map(select(.lvl == "red")) | length), peakLoad: (map(.lpc) | max), first: (map(.t) | min), last: (map(.t) | max)})
    | sort_by(-.minutes, .key))}')" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'if .minutes == 0 then "No red minute and no load spike in this time." else "WHAT CAUSED THE SPIKES (\(.minutes) minutes red or over the red load)",
    (.causes[:12][] | "  \(.minutes | tostring | . + "      " | .[:6])\(.what)  (\(if .by == "cpu" then "load up to \(.peakLoad) per core" else "memory" end), last \(.last | strflocaltime("%a %H:%M")))") end' <<<"$out"
}

# --- what slows the Mac now ---

# perfwhy_from <control list rows> <live runs> <latest cause | null> <now>: {kind: session|cause|none, ...}. A session that
# keeps a core busy or more comes first (a hanging one before the others), else the cause of a spike of the last 3 min. Pure.
perfwhy_from() {
  jq -nc --argjson rows "$1" --argjson live "$2" --argjson cause "$3" --argjson now "$4" '
    ([$rows[] | select(.alive == true and .state != "ended" and .state != "gone" and (.cpu // 0) >= 100)] | sort_by([.stuck, .cpu]) | last) as $s
    | if $s then
        ([$live[] | select(.sid == $s.session and ((.seen // 0) >= $now - 180))] | max_by(.cpu)) as $run
        | [($s.calls // [])[] | select(.ageS >= 60)] as $calls
        | {kind: "session", session: $s.session, folder: ($s.folder // ""), run: ($run.k // null), stuck: $s.stuck,
           cores: ([(($s.cpu + 50) / 100 | floor), 1] | max),
           minutes: (([$calls[].ageS] | max) // (if $run then $now - $run.s else null end) | if . then . / 60 | floor else null end),
           calls: [$calls[] | {pid, ageS, command}]}
      elif $cause and $now - $cause.t <= 180 then {kind: "cause", what: $cause.what, agoMin: (($now - $cause.t) / 60 | floor)}
      else {kind: "none"} end'
}

perfwhy_main() {
  local now rows live cause out
  [ "$#" = 0 ] || { echo "Usage: deploys perf why [--json]" >&2; return 2; }
  now="$(perf_now)"
  rows="$(control_rows)"; [ -n "$rows" ] || rows='[]'
  live="$(jq -c '[.[]? | {k, s, seen, cpu, sid}]' "$PERF_DIR/usage-live.json" 2>/dev/null)" || live=""; [ -n "$live" ] || live='[]'
  cause="$(perfuse_lines causes.jsonl t $((now - 180)) | jq -c 'max_by(.t)')" || cause=""; [ -n "$cause" ] || cause=null
  out="$(perfwhy_from "$rows" "$live" "$cause" "$now")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'if .kind == "session" then
      (if .stuck then "A hanging \(.run // "command") from session \(.folder)" else "Session \(.folder)\(if .run then " (\(.run))" else "" end)" end)
      + " is using \(.cores) core\(if .cores == 1 then "" else "s" end)" + (if .minutes then " for \(.minutes) min" else "" end) + "."
      + (if (.calls | length) > 0 then "\nEnd its calls: deploys control abort \(.session[0:8])" else "" end)
    elif .kind == "cause" then "Busy \(if .agoMin == 0 then "just now" else "\(.agoMin) min ago" end): \(.what)."
    else "Nothing is slowing the Mac down right now." end' <<<"$out" | tr -d '\000-\010\013-\037\177'
}

# --- what ran at a time ---

# perfat_time <words>: the epoch of "14:32" (today, or yesterday when that is still to come) or "2027-01-31 14:32".
perfat_time() {
  local now d hm t w="$*"
  now="$(perf_now)"
  case "$w" in
    [0-9]:[0-5][0-9]|[01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) d="$(perfuse_day "$now")"; hm="$1" ;;
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]" "[0-9]*:[0-5][0-9]) d="${w%% *}"; hm="${w##* }" ;;
    *) return 1 ;;
  esac
  t="$(date -j -f '%Y-%m-%d %H:%M:%S' "$d $hm:00" +%s 2>/dev/null || date -d "$d $hm:00" +%s 2>/dev/null)" || return 1
  if [ "$t" -gt "$now" ] && [ "$w" = "$hm" ]; then
    d="$(perfuse_day $(( $(perf_day_start "$d") - 43200 )))"
    t="$(date -j -f '%Y-%m-%d %H:%M:%S' "$d $hm:00" +%s 2>/dev/null || date -d "$d $hm:00" +%s 2>/dev/null)" || return 1
  fi
  echo "$t"
}

perfat_stamp() { date -r "$1" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M:%S'; }

# perfat_log <from> <until>: the lines of the agent's log in that time. Command lines may hold a key: masked, the home as ~.
perfat_log() {
  cat "$PERF_DIR/clean.log.1" "$PERF_DIR/clean.log" 2>/dev/null \
    | awk -v a="$(perfat_stamp "$1")" -v b="$(perfat_stamp "$2")" -v h="$HOME" '{ t = substr($0, 1, 19) } t >= a && t <= b && $3 != "clean" && !($3 == "clean:" && $4 == "none") { while (h != "" && (i = index($0, h))) $0 = substr($0, 1, i - 1) "~" substr($0, i + length(h)); print substr($0, 1, 240) }' \
    | head -n 20 | { if declare -F af_mask >/dev/null; then af_mask; else sed 's/ in .*//'; fi; }
}

perfat_json() {  # perfat_json <epoch>
  local t="$1" near live jf log
  near="$(perf_history_lines $((t - 300)) $((t + 359)) | jq -sc --argjson t "$t" 'if length == 0 then null else min_by(.t - $t | fabs) end')"
  live="$(jq -c '[.[]? | {k, s, e: .seen, cpu, mb, dir, sid}]' "$PERF_DIR/usage-live.json" 2>/dev/null)" || live=""; [ -n "$live" ] || live='[]'
  jf="$(journal_all_file 2>/dev/null)" || jf=""; [ -s "$jf" ] || jf=/dev/null
  log="$(perfat_log $((t - 300)) $((t + 359)))"
  # The journal is long: only the days around are looked at.
  { LC_ALL=C grep -F -e "\"at\":\"$(jq -nr --argjson t $((t - 900)) '$t | todate | .[0:10]')" -e "\"at\":\"$(jq -nr --argjson t $((t + 959)) '$t | todate | .[0:10]')" "$jf" || true; } \
    | jq -cRn --argjson t "$t" --argjson near "$near" --argjson live "$live" --argjson runs "$(perfuse_lines runs.jsonl s $((t - 86400)))" --argjson causes "$(perfuse_lines causes.jsonl t $((t - 300)))" \
      --argjson day "$(jq -c '.sessions // {}' "$PERF_DIR/usage/$(perfuse_day "$t").json" 2>/dev/null || echo '{}')" --arg log "$log" "$PERFUSE_JQ"'
      ([inputs | fromjson? | select(type == "object") | . + {at_: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null)} | select(.at_ != null and .at_ >= $t - 900 and .at_ <= $t + 959)
        | {at: .at_, platform, name, result, detail: ((.detail // "") | tostring | .[0:160])}]) as $j
      | {time: $t, history: (if $near then $near | {t, level: (.lr // .lvl), loadPerCore: .lpc, swapMB: .swap, freePct: .free, checks, sessions: .ses, groups: (.g // []), top: (.top // [])} else null end),
         runs: ([($runs[] | . + {e: (.s + .d)}), $live[]] | map(select(.s <= $t + 59 and .e >= $t - 30) | {kind: .k, folder: .dir, session: ($day[.sid // ""].title // null), start: .s, min: ((.e - .s) / 60 | r1), cpuS: (.cpu | round), mb}) | sort_by(-.cpuS)),
         causes: [$causes[] | select(.t <= $t + 359) | {t, what, loadPerCore: .lpc, level: .lvl}], log: ($log | split("\n") | map(select(length > 0))), journal: $j}'
}

perfat_main() {
  local t out
  [ "$#" -ge 1 ] && [ "$#" -le 2 ] && t="$(perfat_time "$@")" || { echo "Usage: deploys perf at <HH:MM | YYYY-MM-DD HH:MM> [--json]" >&2; return 2; }
  [ "$t" -le "$(perf_now)" ] || { echo "$* is still to come" >&2; return 2; }
  out="$(perfat_json "$t")" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'
    def hm: strflocaltime("%H:%M");
    "The Mac on \(.time | strflocaltime("%Y-%m-%d at %H:%M")): " + (if .history then "\(.history.level | ascii_upcase), load \(.history.loadPerCore // "–") per core, \(.history.checks // 0) heavy checks" + (if .history.sessions then ", \(.history.sessions) Claude Code sessions" else "" end)
      else "no history line (it keeps 24 hours; the Mac may have slept)" end),
    (if (.runs | length) > 0 then "", "  RUNNING", (.runs[] | "    \(.kind) in \(if .folder == "" then "?" else .folder end)  since \(.start | hm), \(.min) min, CPU \(.cpuS | mins), \(.mb) MB" + (if .session then "  (\(.session))" else "" end)) else empty end),
    (if (.causes | length) > 0 then "", "  CAUSE OF THE PEAK", (.causes[] | "    \(.t | hm)  \(.what)") else empty end),
    (if (.history.top // [] | length) > 0 then "", "  MOST MEMORY", (.history.top[] | "    \(.[1]) MB  \(.[0])") else empty end),
    (if (.log | length) > 0 then "", "  THE AGENT", (.log[] | "    \(.[11:])") else empty end),
    (if (.journal | length) > 0 then "", "  JOURNAL", (.journal[] | "    \(.at | hm)  \(.name) (\(.platform)): \(.result) \(.detail)") else empty end)' <<<"$out"
}

# --- the load at the start of deploys and builds ---

# perfbuilds_tick: the new journal lines of deploys and builds, each with the history line of the minute it started.
perfbuilds_tick() {
  local jf size f="$PERF_DIR/journal-load.jsonl" new have
  jf="$(journal_all_file 2>/dev/null)" || return 0; [ -s "$jf" ] || return 0
  size="$(wc -c < "$jf" | tr -d ' ')"
  [ "$size" != "$(cat "$PERF_DIR/journal-size" 2>/dev/null)" ] || return 0
  have="$( [ ! -s "$f" ] || tail -n 300 "$f" | jq -Rnc '[inputs | fromjson? | .id]')"; [ -n "$have" ] || have='[]'
  # A line's start is its time less its build seconds. What is over a day old has no minute line any more.
  new="$(tail -n 300 "$jf" | jq -cRn --argjson have "$have" --argjson h "$(perf_history_lines $(( $(perf_now) - 90000 )) "$(perf_now)" | jq -sc 'map({t, lvl, lr, lpc, checks})')" '
    ($have | map({key: ., value: true}) | from_entries) as $seen
    | [inputs | fromjson? | select(type == "object") | (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) as $at | select($at != null)
      | select(.result == "live" or .result == "failed" or .result == "rollback" or (.result == "other" and ((.detail // "") | tostring | test("^Started"))))
      | select(.followUp != true and .platform != "cli" and .platform != "claude" and .platform != "github")
      | {id: "\(.at) \(.platform) \(.name)", t: ($at - ((.seconds | numbers) // 0) | floor), p: .platform, n: .name, r: .result, s: ((.seconds | numbers) // null)} | select(.id as $i | $seen | has($i) | not)
      | . as $e | ($h | map(select((.t - $e.t | fabs) <= 90)) | min_by(.t - $e.t | fabs)) as $m | select($m) | . + {lvl: ($m.lr // $m.lvl), lpc: $m.lpc, checks: $m.checks}] | .[]')" || return 0
  [ -z "$new" ] || ( umask 077; printf '%s\n' "$new" >> "$f" )
  echo "$size" > "$PERF_DIR/journal-size"
}

perfbuilds_main() {
  local days=7 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="$(perfuse_days "${2:-}" 90)" || { echo "--days takes 1 to 90" >&2; return 2; }; shift ;;
      *) echo "Usage: deploys perf builds [--days 7] [--json]" >&2; return 2 ;;
    esac
    shift
  done
  perfbuilds_tick || true
  out="$(perfuse_lines journal-load.jsonl t $(( $(perf_now) - days * 86400 )) | jq -c --argjson days "$days" "$PERFUSE_JQ"'
    {days: $days, byLevel: (group_by(.lvl) | map({level: .[0].lvl, starts: length, failed: (map(select(.r == "failed")) | length), medianS: (map(.s | numbers) | med)})),
     entries: (sort_by(-.t) | map({start: .t, platform: .p, name: .n, result: .r, seconds: .s, level: .lvl, loadPerCore: .lpc, checks}))}')" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r "$PERFUSE_JQ"'if (.entries | length) == 0 then "No deploy or build with a load figure in \(.days) days (the perf agent notes it)." else
    "DEPLOYS AND BUILDS BY THE LOAD OF THIS MAC AT THEIR START, \(.days) DAYS",
    (.byLevel[] | "  \(.level): \(.starts) started, \(.failed) failed" + (if .medianS then ", median \(.medianS | mins)" else "" end)), "",
    (.entries[:20][] | "  \(.start | strflocaltime("%m-%d %H:%M"))  \(.level) \(.loadPerCore // "–")  \(.name) (\(.platform)): \(.result)" + (if .seconds then " after \(.seconds | mins)" else "" end)) end' <<<"$out"
}
