# shellcheck shell=bash
# lib/x-perf-cloud.sh — what this Mac spends on work that could run elsewhere: sessions moved to the cloud, builds here and at the host,
# the power it takes, and which open sessions would free it most.
#
#   deploys perf cloud [--days 30] [--json]
#   deploys perf cloud price <per kWh>|off     for the cost of the power ("energy": {"pricePerKWh": 0.30} in perf.json)
#
# moved: sessions `deploys cloud-move` asked (cloud-move.json) that used no CPU here on a later day. What that saved cannot be measured here;
# the estimate is one more day like their last one on this Mac (perf/usage/<day>.json): CPU minutes and GB hours of memory.
# builds: median seconds of local build runs (perf/runs.jsonl: next build, build, docker build, xcodebuild) against the live builds of the
# journal, for projects whose name is the folder's name.
# energy: the watts of the whole Mac (sw, lib/x-perf-sense.sh) in hourly.jsonl. Hours without a reading are not counted.
# suggestion: up to three open sessions that need nothing of this Mac (`deploys cloud-fit`) and used 40 % or more of the CPU time
# of today. Only a sentence: moving stays `deploys cloud-move --yes`.
# Sourced by deploys; uses perfuse_*, perfstore_lines, journal_file, cloudfit_snapshot, lsess_files, json_keep, atomic_write. Bash 3.2.

# perfcloud_from <now> <days> <asked {id: epoch}> <usage [{day, sessions, cpu}]> <runs> <journal builds [{name, s}]> <hours> <price or null> <open
# sessions [{id, title, folder, fit}]>: the report. Pure.
perfcloud_from() {
  jq -nc --argjson now "$1" --argjson d "$2" --argjson asked "$3" --argjson u "$4" --argjson runs "$5" --argjson b "$6" --argjson h "$7" --argjson price "$8" --argjson open "$9" --arg today "$(perfuse_day "$1")" "$PERFUSE_JQ"'
    ($now - $d * 86400) as $a
    | [$asked | to_entries[] | select((.value | type) == "number" and .value > $a) | .key as $id | (.value | strflocaltime("%Y-%m-%d")) as $day
        | [$u[] | select(.sessions[$id] != null) | {day, s: .sessions[$id]}] | sort_by(.day) as $x
        | ([$x[] | select(.day <= $day)] | last) as $before | ([$x[] | select(.day > $day) | .s.cpu] | add // 0) as $after
        | select($day < $today and $before != null and $after < 60)
        | {title: ($before.s.title // ""), folder: ($before.s.dir // ""), asked: $day, cpuMin: ($before.s.cpu / 60 | r1), gbHours: ($before.s.gbh | r1)}] as $moved
    | ([$runs[] | select(.part | not) | select(.k | split("+") | any(. == "next build" or . == "build" or . == "docker build" or . == "xcodebuild")) | {name: (.dir // "" | ascii_downcase), s: .d}]) as $lb
    | ($b | map(.name |= ascii_downcase)) as $hb
    | ([$h[] | select(.t > $a and .t <= $now and (.st.sw[1]? | type) == "number") | {k: (.st.sw[1] * .n / 60000), n, w: .st.sw[1]}]) as $e
    | ([$u[] | select(.day == $today)] | first) as $t | ([$t.cpu[]?] | add // 0) as $all
    | ([$open[] | select(.fit) | . + {cpu: ($t.sessions[.id].cpu // 0)} | select(.cpu > 0)] | sort_by(-.cpu) | .[:3]) as $top
    | (if $all > 0 then ($top | map(.cpu) | add // 0) * 100 / $all | round else 0 end) as $share
    | {days: $d, moved: {sessions: $moved, cpuMin: ($moved | map(.cpuMin) | add // 0 | r1), gbHours: ($moved | map(.gbHours) | add // 0 | r1), estimate: true},
       builds: [$lb | group_by(.name)[] | .[0].name as $n | [$hb[] | select(.name == $n) | .s] as $x | select($n != "" and ($x | length) > 0)
         | {project: $n, localS: (map(.s) | med | round), localRuns: length, hostS: ($x | med | round), hostRuns: ($x | length)}],
       energy: (if ($e | length) == 0 then null else ($e | map(.k) | add) as $k | {hours: ($e | map(.n) | add / 60 | round), kWh: ($k | r2), meanW: ($k * 60000 / ($e | map(.n) | add) | r1), pricePerKWh: $price, cost: (if $price then $k * $price | r2 else null end)} end),
       suggestion: (if $share >= 40 then {sharePct: $share, sessions: [$top[] | {title, folder, cpuMin: (.cpu / 60 | r1)}]} else null end)}'
}

perfcloud_json() {  # perfcloud_json <now> <days>
  local a=$(($1 - $2 * 86400)) asked usage runs jf builds=null open='[]' fit f
  asked="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/cloud-move.json" 2>/dev/null)" || asked=""
  usage="$(for f in "$PERF_DIR/usage"/*.json; do [ ! -f "$f" ] || jq -c --arg d "$(basename "$f" .json)" 'select(type == "object") | {day: $d, cpu: (.cpu // {}), sessions: (.sessions // {})}' "$f" 2>/dev/null; done | jq -sc .)"
  runs="$(perfuse_lines runs.jsonl s "$a")" || runs=""
  jf="$(journal_all_file 2>/dev/null)" || jf=""
  [ ! -s "$jf" ] || builds="$(tail -n 5000 "$jf" | jq -cRn --argjson a "$a" '[inputs | fromjson? | select(type == "object" and .result == "live" and (.seconds | type) == "number" and .seconds > 0)
      | select(.platform | IN("cli", "claude", "github", "local") | not) | select((.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) > $a) | {name: (.name | tostring), s: .seconds}]')" || builds=null
  if declare -F cloudfit_snapshot >/dev/null && fit="$(cloudfit_snapshot 2>/dev/null)" && [ -n "$fit" ]; then
    open="$(jq -c --argjson f "$(lsess_files)" '($f | map({key: (.pid | tostring), value: .sessionId}) | from_entries) as $id | [.sessions[] | {id: ($id[.pid | tostring] // ""), title, folder, fit}]' <<<"$fit")" || open='[]'
  fi
  [ "$builds" != null ] || builds='[]'
  [ -n "$asked" ] || asked='{}'
  perfcloud_from "$1" "$2" "$asked" "${usage:-[]}" "${runs:-[]}" "${builds:-[]}" "$(perfstore_lines "$PERF_DIR/hourly.jsonl")" "$(perf_conf | jq -c '(.energy // {}).pricePerKWh | numbers // null')" "${open:-[]}"
}

perfcloud_main() {
  local usage="Usage: deploys perf cloud [--days 30] | price <per kWh>|off [--json]" days=30 out cur='{}'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [ "$#" -lt 2 ] || shift ;;
      price)
        [ "$#" = 2 ] && [[ "$2" =~ ^([0-9]{1,3}([.,][0-9]{1,4})?|off)$ ]] || { echo "perf cloud price takes the price of one kWh, for example 0.30, or off" >&2; return 2; }
        json_keep "$PERF_CONF"; [ ! -s "$PERF_CONF" ] || cur="$(cat "$PERF_CONF")"
        jq --arg p "$2" 'if $p == "off" then del(.energy.pricePerKWh) else .energy = ((.energy // {}) + {pricePerKWh: ($p | sub(","; ".") | tonumber + 0)}) end' <<<"$cur" | atomic_write "$PERF_CONF" || return 1
        echo "Price of one kWh: $2"; return 0 ;;
      *) echo "$usage" >&2; return 2 ;;
    esac
    shift
  done
  [[ "$days" =~ ^[1-9][0-9]?$ ]] || { echo "--days takes 1 to 99" >&2; return 2; }
  out="$(perfcloud_json "$(perf_now)" "$days")" && [ -n "$out" ] || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '
    def name: if .title != "" then "\(.title) — \(.folder)" else .folder end;
    def mins: if . >= 60 then "\(. / 60 * 10 | round / 10) min" else "\(.) s" end;
    "THE LAST \(.days) DAYS",
    (if (.moved.sessions | length) == 0 then "  Moved to the cloud: no session (deploys cloud-move)."
     else "  Moved to the cloud: \(.moved.sessions | length) sessions. Estimate of what this Mac did not have to do: \(.moved.cpuMin) CPU minutes, \(.moved.gbHours) GB hours of memory (one more day like the last one here).",
       (.moved.sessions[:5][] | "    \(.asked)  \(name): \(.cpuMin) CPU min, \(.gbHours) GB h") end),
    (if .energy == null then "  Power: no figures (the Mac says its watts only while the perf agent runs, and not on every model)."
     else "  Power: \(.energy.kWh) kWh in \(.energy.hours) measured hours, \(.energy.meanW) W on average" + (if .energy.cost != null then ", costs \(.energy.cost) at \(.energy.pricePerKWh) per kWh" else ". For the cost: deploys perf cloud price 0.30" end) end),
    (if (.builds | length) == 0 then "  Builds: no project was built both here and at a host." else "", "BUILD TIME, MEDIAN", (.builds[:10][] | "  \(.project): here \(.localS | mins) (\(.localRuns)), at the host \(.hostS | mins) (\(.hostRuns))") end),
    (if .suggestion then "", (.suggestion | (.sessions | length) as $n | "\(if $n == 1 then "This session" else "These \($n) sessions" end) used \(.sharePct) % of the CPU time today and need\(if $n == 1 then "s" else "" end) nothing of this Mac. Move \(if $n == 1 then "it" else "them" end) to the cloud? deploys cloud-move lists what would be asked, --yes asks.",
      (.sessions[] | "  \(name): \(.cpuMin) CPU min")) else empty end)' <<<"$out"
}
