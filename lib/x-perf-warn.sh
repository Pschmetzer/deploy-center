# shellcheck shell=bash
# lib/x-perf-warn.sh — what is about to go wrong on the Mac, told once, with the cause. Nothing is stopped or changed.
#
#   deploys perf warn [--json]                 the warnings that hold now; estimates say so
#   deploys perf warn on|off                   notices of the perf agent (on by default)
#   deploys perf warn quiet 22-7|off           no notice in these hours (default: DEPLOYS_CONTROL_QUIET)
#   deploys perf warn red-message on|off       after 15 minutes red a message through `deploys notify` (off by default)
#
#   red-soon        estimate: load or free memory reaches the red limit within 15 minutes (a line through the last 10)
#   throttle-soon   estimate: the CPU gets warmer by over 2 °C a minute and has 65 °C or more
#   throttled       macOS holds the CPU back (speed limit under 100 %, or its thermal state is "serious")
#   disk-full       estimate of `deploys disk history`, 14 days or less; it has its own notice (lib/diskhistory.sh)
#   unusual         load or swap far over what this Mac has at this weekday and hour (median of the hours in hourly.jsonl)
#   leak            a process that only grew for 60 minutes: name, age, MB per hour
#   restart         much swap in use for 4 hours: a restart empties it
#   free            the Mac is free again after a busy hour: a good time for full tests
#   battery         the battery drains for ten minutes although the Mac is on mains: the charger gives too little
#   agent-gap       the agent did not run for 15 minutes or more although the Mac was awake
#   red-long        red for warn.redAfterMin (15) minutes: only the message above
#
# A notice comes when a warning starts, not while it lasts; what starts in the same minute is one notice; the same cause at most
# every warn.everyMin (30) minutes. In quiet hours nothing is told and nothing is marked as told, so what still holds is told after.
# perf.json: "warn": {"enabled": true, "quiet": "22-7", "everyMin": 30, "redMessage": false, "redAfterMin": 15, "off": ["free"]}
# State: perf/warn.json, perf/leak.tsv, perf/normal.json. Sourced by deploys; uses lib/perf.sh, perf_notify, notify_send,
# perf_log, disk_history_json, disk_de, json_keep, atomic_write. Tests: DEPLOYS_PERF_FIXTURE (ps-leak). Bash 3.2.

perfwarn_conf() { perf_conf | jq -c '{enabled: true, everyMin: 30, redMessage: false, redAfterMin: 15, off: []} + (.warn // {} | if type == "object" then . else {} end)
  + {red: .redLoadPerCore, swap: .maxSwapUsedMB}'; }

# perfwarn_quiet <"22-7" or nothing> <epoch>: true in these hours, across midnight too. Anything else is never quiet.
perfwarn_quiet() {
  local q="${1:-}" a b h
  case "$q" in [0-9]-[0-9]|[0-9]-[0-9][0-9]|[0-9][0-9]-[0-9]|[0-9][0-9]-[0-9][0-9]) ;; *) return 1 ;; esac
  h="$(date -r "$2" +%H 2>/dev/null || date -d "@$2" +%H 2>/dev/null)" || return 1
  a=$((10#${q%-*})); b=$((10#${q#*-})); h=$((10#$h))
  [ "$a" -le 23 ] && [ "$b" -le 23 ] && [ "$a" != "$b" ] || return 1
  if [ "$a" -lt "$b" ]; then [ "$h" -ge "$a" ] && [ "$h" -lt "$b" ]; else [ "$h" -ge "$a" ] || [ "$h" -lt "$b" ]; fi
}

# perfwarn_leak_sample <now>: every 10 minutes the processes over 200 MB: "t pid ageSec MB name", 100 minutes.
perfwarn_leak_sample() {
  local f="$PERF_DIR/leak.tsv" ps
  [ $(($1 - $(perf_stamp leak.stamp))) -ge 590 ] || return 0
  echo "$1" > "$PERF_DIR/leak.stamp"
  ps="$(perf_src ps-leak ps -axo pid=,rss=,etime=,comm=)"; [ -n "$ps" ] || return 0
  { [ ! -s "$f" ] || awk -F'\t' -v a="$(($1 - 6000))" -v b="$1" '$1 > a && $1 < b' "$f"
    awk -v now="$1" -v OFS='\t' '
      function secs(e,   d, n, t, s, i) { d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
        n = split(e, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
      $2 >= 204800 { c = $0; sub(/^ *[0-9]+ +[0-9]+ +[^ ]+ +/, "", c); sub(/.*\//, "", c); gsub(/[\t\\"]/, "", c); if (c != "kernel_task") print now, $1, secs($3), int($2 / 1024), substr(c, 1, 60) }' <<<"$ps"
  } > "$f.$$" && mv -f "$f.$$" "$f"
}

# perfwarn_leaks: stdin leak.tsv: [{pid, name, ageMin, mb, mbPerHour}] of the processes in the newest look that never shrank (3 %
# aside) in an hour or more and gained 300 MB and a fifth. A process id that was given to a new process starts again. Pure.
perfwarn_leaks() {
  LC_ALL=C awk -F'\t' '
    { k = $2 "\t" $5; if (!(k in n) || $3 < age[k] || $4 < last[k] * 0.97) { n[k] = 0; t0[k] = $1; m0[k] = $4 } n[k]++; age[k] = $3; last[k] = $4; t[k] = $1; if ($1 > new) new = $1 }
    END { for (k in n) { g = last[k] - m0[k]; if (t[k] == new && t[k] - t0[k] >= 3600 && n[k] >= 5 && g >= 300 && g >= m0[k] / 5) printf "%s\t%d\t%d\t%d\n", k, age[k] / 60, last[k], g * 3600 / (t[k] - t0[k]) } }' \
    | jq -Rnc '[inputs | split("\t") | {pid: (.[0] | tonumber), name: .[1], ageMin: (.[2] | tonumber), mb: (.[3] | tonumber), mbPerHour: (.[4] | tonumber)}] | sort_by(-.mbPerHour)'
}

# perfwarn_normal <now>: {hour, n, lpc, swap}: the median of this weekday and hour before today, asked once an hour.
perfwarn_normal() {
  local h=$(($1 / 3600)) f="$PERF_DIR/normal.json" out
  if out="$(jq -ce --argjson h "$h" 'select(.hour == $h)' "$f" 2>/dev/null)"; then echo "$out"; return 0; fi
  out="$(perfstore_lines "$PERF_DIR/hourly.jsonl" | jq -c --argjson now "$1" --argjson tz "$(perfstore_tz "$1")" --argjson h "$h" '
    def med: sort | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
    def slot($t; $z): (($t + ($z // 0) * 60) / 3600 | floor) % 168;
    slot($now; $tz) as $s | map(select(.t < $now - 86400 and .n >= 20 and slot(.t; .tz // $tz) == $s))
    | {hour: $h, n: length, lpc: (map(.lpc | numbers) | med), swap: (map(.swap | numbers) | med)}')" || out='{"n":0}'
  echo "$out" > "$f"; echo "$out"
}

# perfwarn_find <status JSON> <minute lines> <conf> <normal> <leaks> <days until the disk is full or null> <red since or 0> <cause or null>: the
# warnings that hold, [{key, cause, estimate, notify, en: [title, text], de: [title, text]}]. Pure.
perfwarn_find() {
  jq -nc --argjson s "$1" --argjson l "$2" --argjson c "$3" --argjson nm "$4" --argjson lk "$5" --argjson dd "$6" --argjson rs "$7" --argjson cs "$8" '
    def r1: . * 10 | round / 10;
    def de: tostring | sub("[.]"; ",");
    def gb: . / 1024 | r1;
    # A straight line through [minutes, value]: {n, k slope per minute, v value at the end, r2}.
    def fit: (length) as $n | if $n < 6 then null else (map(.[0]) | add / $n) as $x | (map(.[1]) | add / $n) as $y
      | (map((.[0] - $x) * (.[1] - $y)) | add) as $xy | (map(pow(.[0] - $x; 2)) | add) as $xx | (map(pow(.[1] - $y; 2)) | add) as $yy
      | if $xx == 0 or $yy == 0 then null else {n: $n, k: ($xy / $xx), v: ($y + $xy / $xx * (.[-1][0] - $x)), r2: ($xy * $xy / $xx / $yy)} end end;
    def dur: if . >= 2880 then "\(. / 1440 | floor) d" elif . >= 120 then "\(. / 60 | floor) h" else "\(.) min" end;
    def w($k; $cause; $est; $en; $de): {key: $k, cause: $cause, estimate: $est, notify: true, en: $en, de: $de};
    $s.time as $now
    | ($l | map(select(.t > $now - 630 and .t <= $now))) as $ten
    | (($ten | length) >= 6 and (all($ten[]; (.gap // 0) < 150))) as $whole
    | ([$s.checks.runs[]?.name] | group_by(.) | map("\(length)x \(.[0])") | .[:2] | join(", ")) as $runs
    | ([$s.groups[]? | select(.key != "other")]) as $gs
    # What the load comes from, and which group took the most memory in these ten minutes.
    | (if $cs != null and $cs.by == "cpu" then {k: $cs.key, en: $cs.what, de: $cs.what} elif $runs != "" then {k: "checks", en: "running: \($runs)", de: "es läuft: \($runs)"}
       elif ($s.top[0].name // "") != "" then {k: "app:\($s.top[0].name)", en: "biggest process: \($s.top[0].name)", de: "größter Prozess: \($s.top[0].name)"} else {k: "load", en: "cause not known", de: "Ursache nicht bekannt"} end) as $busy
    | (($ten[0].g // []) | map({key: .[0], value: .[1]}) | from_entries) as $g0
    | ([$gs[] | select(.key as $k | $g0 | has($k)) | . + {d: (.mb - $g0[.key])}] | max_by(.d)) as $grow
    | (if $grow != null and $grow.d >= 200 then {k: "memory:\($grow.key)", en: "\($grow.label) +\($grow.d | gb) GB", de: "\($grow.label) +\($grow.d | gb | de) GB"}
       elif ($gs | length) > 0 then ($gs | max_by(.mb) | {k: "memory:\(.key)", en: "\(.label) \(.mb | gb) GB", de: "\(.label) \(.mb | gb | de) GB"}) else {k: "memory", en: "cause not known", de: "Ursache nicht bekannt"} end) as $mem
    | [ ( select($s.level != "red" and $whole)
          | ([$ten[] | select((.lpc | type) == "number") | [(.t - $now) / 60, .lpc]] | fit) as $a | ([$ten[] | select((.free | type) == "number") | [(.t - $now) / 60, .free]] | fit) as $b
          | [ (select($a != null and $a.r2 >= 0.7 and $a.k * 10 >= $c.red / 10 and $a.v < $c.red) | {m: (($c.red - $a.v) / $a.k), x: $busy}),
              (select($b != null and $b.r2 >= 0.7 and $b.k * 10 <= -5 and $b.v > 10) | {m: (($b.v - 10) / -$b.k), x: $mem}) ] | min_by(.m) | select(. != null and .m <= 15)
          | ([.m | ceil, 1] | max) as $m | w("red-soon"; .x.k; true; ["Red in about \($m) min (estimate)", .x.en]; ["Rot in etwa \($m) min (Schätzung)", .x.de]) ),
        ( [$l[] | select(.t > $now - 330 and (.tc | type) == "number")] | select(length >= 4) | ((.[-1].tc - .[0].tc) / ((.[-1].t - .[0].t) / 60)) as $k
          | select($k > 2 and .[-1].tc >= 65 and ((.[-1].th // 0) < 2) and .[-1].t > $now - 150)
          | w("throttle-soon"; "heat"; true; ["Throttling soon (estimate)", "\(.[-1].tc | round) °C, \($k | r1) °C more a minute; \($busy.en)"]; ["Bald gedrosselt (Schätzung)", "\(.[-1].tc | round) °C, \($k | r1 | de) °C mehr pro Minute; \($busy.de)"]) ),
        ( $l[-2:] | select(length == 2 and all(.[]; .t > $now - 200 and ((.lim // 100) < 100 or (.th // 0) >= 2))) | .[-1]
          | w("throttled"; "heat"; false; ["The Mac is throttled", (if (.lim // 100) < 100 then "macOS holds the CPU at \(.lim) %" else "Its thermal state is serious" end) + "; \($busy.en)"];
              ["Der Mac ist gedrosselt", (if (.lim // 100) < 100 then "macOS hält die CPU bei \(.lim) %" else "Er ist sehr warm" end) + "; \($busy.de)"]) ),
        ( select($dd != null and $dd <= 14) | w("disk-full"; "disk"; true; ["Disk full in \($dd) days (estimate)", "At the pace of the last 7 days. deploys disk history"]; ["Speicher in \($dd) Tagen voll (Schätzung)", "Im Tempo der letzten 7 Tage. deploys disk history"]) | .notify = false ),
        ( $l[-15:] | map(select(.t > $now - 1200)) | select(length >= 10 and ($nm.n // 0) >= 3) | (map(.lpc | numbers) | if length == 0 then null else add / length end) as $v | (map(.swap | numbers) | if length == 0 then null else add / length end) as $sw
          | if $v != null and $nm.lpc != null and $v > $nm.lpc * 2 and $v > $nm.lpc + 0.5 then
              w("unusual"; $busy.k; false; ["Busier than usual", "Load \($v | r1) per core, normal at this weekday and hour is \($nm.lpc | r1); \($busy.en)"]; ["Mehr los als sonst", "Last \($v | r1 | de) je Kern, normal ist an diesem Wochentag um diese Zeit \($nm.lpc | r1 | de); \($busy.de)"])
            elif $sw != null and $nm.swap != null and $sw > $nm.swap * 2 and $sw > $nm.swap + 2048 then
              w("unusual"; $mem.k; false; ["More swap than usual", "\($sw | gb) GB, normal at this weekday and hour is \($nm.swap | gb) GB; \($mem.en)"]; ["Mehr Swap als sonst", "\($sw | gb | de) GB, normal ist an diesem Wochentag um diese Zeit \($nm.swap | gb | de) GB; \($mem.de)"])
            else empty end ),
        ( $lk[:3][] | w("leak:\(.pid)"; "leak:\(.name)"; false; ["\(.name) keeps growing", "\(.mb | gb) GB after \(.ageMin | dur), \(.mbPerHour) MB more an hour (process \(.pid))"]; ["\(.name) wächst immer weiter", "\(.mb | gb | de) GB nach \(.ageMin | dur), \(.mbPerHour) MB mehr pro Stunde (Prozess \(.pid))"]) ),
        ( [$l[] | select(.t > $now - 14400 and (.swap | type) == "number")] | select(length >= 150 and .[0].t < $now - 13500 and (map(select(.swap >= $c.swap)) | length) >= length * 0.9)
          | (map(.swap) | add / length | gb) as $v | (.[-1].up // null | if . == null then null else . / 60 | floor end) as $up
          | w("restart"; "swap"; false; ["Restart the Mac when it suits you", "\($v) GB of swap for 4 hours" + (if $up then ", running for \($up | dur)" else "" end) + ". A restart empties it; \($mem.en)"];
              ["Starte den Mac neu, wenn es passt", "Seit 4 Stunden \($v | de) GB Swap" + (if $up then ", er läuft seit \($up | dur)" else "" end) + ". Ein Neustart leert ihn; \($mem.de)"]) ),
        ( select($s.level == "green" and $s.admit) | ($l | map(select(.t > $now - 630))) as $a | ($l | map(select(.t <= $now - 630 and .t > $now - 4230))) as $b
          | select(($a | length) >= 8 and all($a[]; .lvl == "green" and .adm == 1) and ($b | map(select(.lvl != "green" or .adm == 0)) | length) >= 30)
          | w("free"; "free"; false; ["The Mac is free now", "Run the full tests? It was busy for most of the last hour."]; ["Der Mac ist jetzt frei", "Volle Tests starten? In der letzten Stunde war meist viel los."]) ),
        ( $l[-15:] | map(select(.t > $now - 1200 and (.bw | type) == "number" and .ac != null)) | select(length >= 10 and .[-1].ac == 1 and (map(select(.ac == 1 and .bw <= -2)) | length) >= length * 0.8)
          | (map(.bw) | add / length | -. | round) as $v
          | w("battery"; "battery"; false; ["The battery drains on mains", "\($v) W more than the charger gives, \(.[-1].bat) % left; \($busy.en)"]; ["Der Akku leert sich am Netz", "\($v) W mehr, als das Ladegerät gibt, noch \(.[-1].bat) %; \($busy.de)"]) ),
        ( $l[-10:] | map(select(.t > $now - 630 and .gw == "agent" and (.gap // 0) >= 900)) | last | select(. != null) | (.gap / 60 | floor) as $m
          | w("agent-gap"; "agent"; false; ["The perf agent did not run for \($m) min", "It runs again. If that happens often: deploys perf install --yes"]; ["Der Perf-Agent lief \($m) min nicht", "Er läuft wieder. Kommt das öfter vor: deploys perf install --yes"]) ),
        ( select($s.level == "red" and $rs > 0 and $now - $rs >= $c.redAfterMin * 60) | (($now - $rs) / 60 | floor) as $m | (if any($s.reasons[]?; startswith("load ") | not) then $mem else $busy end) as $x
          | w("red-long"; $x.k; false; ["The Mac has been red for \($m) min", "\($s.reasons[0] // ""); \($x.en)"]; ["Der Mac ist seit \($m) min rot", $x.de]) | .notify = false ) ]
    | map(select(.key as $k | $c.off | if type == "array" then all(.[]; . != ($k | sub(":.*"; ""))) else true end))'
}

# perfwarn_now <status JSON> <now>: the same with the files of the agent.
perfwarn_now() {
  local conf l days=null leaks='[]' rs cause
  conf="$(perfwarn_conf)"
  l="$(tail -n 300 "$PERF_DIR/history.jsonl" 2>/dev/null | jq -cRn --argjson a $(($2 - 14700)) --argjson b "$2" '[inputs | fromjson? | select(type == "object" and (.t | type) == "number" and .t > $a and .t <= $b)] | sort_by(.t)')" || l='[]'
  [ ! -s "$PERF_DIR/leak.tsv" ] || leaks="$(awk -F'\t' -v b="$2" '$1 <= b && $1 > b - 6000' "$PERF_DIR/leak.tsv" | perfwarn_leaks)" || leaks='[]'
  ! declare -F disk_history_json >/dev/null || days="$(disk_history_json 2>/dev/null | jq -c '.daysUntilFull')" || days=null
  cause="$(tail -n 1 "$PERF_DIR/causes.jsonl" 2>/dev/null | jq -c --argjson a $(($2 - 300)) 'select((.t | type) == "number" and .t > $a)' 2>/dev/null)" || cause=""
  rs="$(perf_stamp red-since)"
  perfwarn_find "$1" "${l:-[]}" "$conf" "$(perfwarn_normal "$2")" "${leaks:-[]}" "${days:-null}" "$rs" "${cause:-null}"
}

# perfwarn_choose <warnings> <state> <conf> <now>: {tell: [warnings to tell now], red: the red message or null, state}. A warning that was
# gone for under 10 minutes is the same one still. Pure.
perfwarn_choose() {
  jq -nc --argjson w "$1" --argjson st "$2" --argjson c "$3" --argjson now "$4" '
    (($st.active // {}) | with_entries(select(.value.seen > $now - 600 and .value.seen <= $now))) as $old
    | (($st.sent // {}) | with_entries(select(.value > $now - $c.everyMin * 60 and .value <= $now))) as $sent
    | [$w[] | select(.key as $k | $old | has($k) | not)] as $new
    | [$new[] | select($c.enabled and .notify and (.cause as $k | $sent | has($k) | not))] | unique_by(.cause) as $tell
    | ($new | map(select(.key == "red-long" and $c.redMessage)) | first) as $red
    | {tell: $tell, red: $red,
       state: {active: ($old + ($w | map({key, value: {since: ($old[.key].since // $now), seen: $now}}) | from_entries)), sent: ($sent + ($tell | map({key: .cause, value: $now}) | from_entries))}}'
}

perfwarn_tick() {  # perfwarn_tick <status JSON>: from perf_tick_main, once a minute
  local now conf w st c lang=en title text q
  now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  perfwarn_leak_sample "$now" || true
  conf="$(perfwarn_conf)"
  [ "$(jq -r '.enabled or .redMessage' <<<"$conf")" = true ] || return 0
  q="$(jq -r '.quiet // empty' <<<"$conf")"
  ! perfwarn_quiet "${q:-${DEPLOYS_CONTROL_QUIET:-}}" "$now" || return 0
  w="$(perfwarn_now "$1" "$now")" && [ -n "$w" ] || return 0
  st="$(jq -c 'if type == "object" then . else {} end' "$PERF_DIR/warn.json" 2>/dev/null)" || st=""
  [ -n "$st" ] || st='{}'
  c="$(perfwarn_choose "$w" "$st" "$conf" "$now")" || return 0
  ( umask 077; jq -c .state <<<"$c" > "$PERF_DIR/warn.json.$$" ) && mv -f "$PERF_DIR/warn.json.$$" "$PERF_DIR/warn.json"
  ! { declare -F disk_de >/dev/null && disk_de; } || lang=de
  if [ "$(jq '.tell | length' <<<"$c")" -gt 0 ]; then
    title="$(jq -r --arg l "$lang" '.tell | if length == 1 then .[0][$l][0] elif $l == "de" then "Mac: \(length) Hinweise" else "Mac: \(length) notices" end' <<<"$c")"
    text="$(jq -r --arg l "$lang" '.tell | if length == 1 then .[0][$l][1] else map(.[$l] | join(": ")) | join("\n") end' <<<"$c")"
    perf_notify "$title" "$text"
    perf_log "warn: $(jq -r '[.tell[].en[0]] | join("; ")' <<<"$c")"
  fi
  if [ "$(jq '.red != null' <<<"$c")" = true ] && declare -F notify_send >/dev/null; then
    notify_send "$(jq -r --arg l "$lang" '.red[$l] | join(": ")' <<<"$c")" >/dev/null 2>&1 || perf_log "warn: the red message could not be sent"
    perf_log "warn: message, $(jq -r '.red.en[0]' <<<"$c")"
  fi
}

# perfwarn_note: the last line of `deploys perf status` when the agent ran once and does not any more.
perfwarn_note() {
  local t; t="$(jq -r '.time | numbers' "$PERF_DIR/status.json" 2>/dev/null)" || t=""
  [ -n "$t" ] && [ $(($(perf_now) - t)) -gt 180 ] || return 0
  printf '\n  The perf agent does not run (last %s min ago): deploys perf install --yes\n' "$((($(perf_now) - t) / 60))"
}

perfwarn_set() {  # perfwarn_set <key> <JSON value>
  local cur='{}'
  json_keep "$PERF_CONF"
  [ ! -s "$PERF_CONF" ] || cur="$(cat "$PERF_CONF")"
  jq --arg k "$1" --argjson v "$2" '.warn = ((.warn // {}) + {($k): $v})' <<<"$cur" | atomic_write "$PERF_CONF"
}

perfwarn_main() {
  local usage="Usage: deploys perf warn [on|off | quiet <22-7|off> | red-message on|off] [--json]" conf now st w='[]' age=null q
  case "${1:-}" in
    '') ;;
    on|off) [ "$#" = 1 ] || { echo "$usage" >&2; return 2; }; perfwarn_set enabled "$([ "$1" = on ] && echo true || echo false)" ;;
    quiet)
      [ "$#" = 2 ] || { echo "$usage" >&2; return 2; }
      if [ "$2" = off ]; then perfwarn_set quiet '"off"'
      elif [[ "$2" =~ ^([01]?[0-9]|2[0-3])-([01]?[0-9]|2[0-3])$ ]] && [ "$((10#${2%-*}))" != "$((10#${2#*-}))" ]; then perfwarn_set quiet "\"$2\""
      else echo "perf warn quiet takes two hours, for example 22-7, or off" >&2; return 2; fi ;;
    red-message) case "$#${2:-}" in 2on) perfwarn_set redMessage true ;; 2off) perfwarn_set redMessage false ;; *) echo "$usage" >&2; return 2 ;; esac ;;
    *) echo "$usage" >&2; return 2 ;;
  esac
  conf="$(perfwarn_conf)"; now="$(perf_now)"
  st="$(jq -c 'select(type == "object" and (.time | type) == "number")' "$PERF_DIR/status.json" 2>/dev/null)" || st=""
  [ -z "$st" ] || age=$((now - $(jq -r .time <<<"$st")))
  # Old figures say nothing about now.
  if [ "$age" != null ] && [ "$age" -le 180 ]; then w="$(perfwarn_now "$st" "$(jq -r .time <<<"$st")")" || w='[]'; fi
  q="$(jq -r '.quiet // empty' <<<"$conf")"; q="${q:-${DEPLOYS_CONTROL_QUIET:-}}"
  w="$(jq -nc --argjson w "${w:-[]}" --argjson c "$conf" --argjson now "$now" --argjson age "$age" --arg q "$q" --argjson qn "$(perfwarn_quiet "$q" "$now" && echo true || echo false)" '
    {time: $now, notices: $c.enabled, quietHours: (if $q == "" or $q == "off" then null else $q end), quietNow: $qn, redMessage: $c.redMessage,
     agent: {ok: ($age != null and $age <= 180), ageSec: $age, fix: (if $age != null and $age <= 180 then null else "deploys perf install --yes" end)},
     warnings: ($w | map({key, cause, estimate, title: .en[0], text: .en[1]}))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$w"; return 0; fi
  jq -r '
    (if .agent.ok then empty elif .agent.ageSec == null then "The perf agent has not run yet, so nothing is watched. Start it: \(.agent.fix)"
     else "The perf agent does not run (last figures \(.agent.ageSec / 60 | floor) min ago), so nothing is watched. Start it again: \(.agent.fix)" end),
    (if .agent.ok and (.warnings | length) == 0 then "No warning." else (.warnings[] | "\(.title): \(.text)") end),
    "Notices: \(if .notices then "on" else "off" end)" + (if .quietHours then ", quiet \(.quietHours)\(if .quietNow then " (now)" else "" end)" else "" end) + " · message after a long red: \(if .redMessage then "on" else "off" end)"' <<<"$w"
}
