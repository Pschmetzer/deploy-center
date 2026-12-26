# shellcheck shell=bash
# lib/x-perf-report.sh — what the performance history says: `deploys perf history` and `deploys perf export`, and the entry for
# the other reports (lib/x-perf-usage.sh, x-perf-causes.sh, x-perf-gate.sh, x-perf-balance.sh, x-perf-out.sh).
#
#   deploys perf history [--since 6h] [--json|--csv|--summary]   minutes green/yellow/red, peaks and what filled the Mac
#   deploys perf export [--day YYYY-MM-DD] [--out <file>|-] [--lang en|de]   one day as a static HTML page
#
# Source: perf/history.jsonl (lib/perf.sh perf_history_add), one line a minute, the last 24 hours; before that perf/hourly.jsonl, when it is there. Lines from before
# 2026-12 have only t, lvl, lpc, swap, free, checks and disk: everything else is optional here. Reads only; the export
# writes the one file it is told to. It holds no process name, project, folder or title: only times, levels, figures
# and the fixed names of the groups. perf_report_main is the one entry lib/perf.sh calls.
# Sourced by deploys after lib/perf.sh; uses PERF_DIR, perf_conf, perf_now, perf_dur, json and, when there, disk_de. Bash 3.2.

# Shared jq: numbers of a line (null when a key is missing or no number), names of the groups, the clock of this Mac.
PERF_REPORT_JQ='
  def num: if type == "number" then . else null end;
  def r1: if . == null then null else (. * 10 | round / 10) end;
  def r2: if . == null then null else (. * 100 | round / 100) end;
  def hm: strflocaltime("%H:%M");
  def dur: if . >= 120 then "\(. / 60 | floor) h \(. % 60) min" else "\(.) min" end;
  def gname($de): {claude:"Claude Code sessions", claudeapp:"Claude app", chrome:"Chrome", docker:"Docker and VMs", mcp:"MCP servers",
      checks:"Checks and builds", dev:"Dev servers", xcode:"Xcode and Swift", other:"Other"} as $e
    | {claude:"Claude-Code-Sitzungen", claudeapp:"Claude-App", docker:"Docker und VMs", mcp:"MCP-Server", checks:"Checks und Builds",
      dev:"Dev-Server", xcode:"Xcode und Swift", other:"Andere"} as $d
    | (if $de then $d[.] else null end) // $e[.] // $e.other;
  # What filled the Mac in that minute, as one of the groups: the checks when the cores were the problem and some ran,
  # else the group with the most memory that is not "other"; null for a line without groups.
  def cause: if (.lpc // 0) >= 1 and (.checks // 0) > 0 then "checks"
    else ([.g[]? | select(type == "array" and .[0] != "other" and (.[1] | type) == "number")] | max_by(.[1]) | .[0]?) end;
'

# perf_history_lines <from> <until>: the minute lines of that time, oldest first, one per minute (the last one wins).
perf_history_lines() {
  local f="$PERF_DIR/history.jsonl"
  [ -s "$f" ] || return 0
  jq -cRn --argjson a "$1" --argjson b "$2" "$PERF_REPORT_JQ"'
    [inputs | fromjson? | select(type == "object" and (.t | type) == "number" and .t >= $a and .t <= $b)
      | select(.lvl == "green" or .lvl == "yellow" or .lvl == "red")
      | .lpc |= num | .swap |= num | .free |= num | .checks |= num | .disk |= num]
    | group_by(.t / 60 | floor) | .[] | last' "$f" 2>/dev/null
}

# perf_history_hours <from> <until>: the whole hours in that time without a minute line, from perf/hourly.jsonl (its
# keys: docs/PERF.md; t, n, y and r are needed). The file may be missing: then a longer time has only its last day.
perf_history_hours() {
  local f="$PERF_DIR/hourly.jsonl" mins
  [ -s "$f" ] || return 0
  mins="$(perf_history_lines $(($1 - 3600)) "$2" | jq -sc 'map(.t)')" || mins='[]'
  jq -cRn --argjson a "$1" --argjson b "$2" --argjson m "$mins" "$PERF_REPORT_JQ"'
    [inputs | fromjson? | select(type == "object" and ([.t, .n, .y, .r] | all(type == "number")) and .t >= $a and .t + 3600 <= $b and .n > 0 and .y + .r <= .n)
      | . as $h | select(any($m[]; . >= $h.t and . < $h.t + 3600) | not)
      | .lpc |= num | .swap |= num | .free |= num | .checks |= num] | unique_by(.t) | .[]' "$f" 2>/dev/null
}

# perf_history_json <from> <until> [minutes]: {since, until, first, minutes, missing, missingWhy, share, peaks, causes, blocks}. "missing" are the
# minutes of the window without a line (the Mac slept, the agent was off): they count as neither green nor red.
# Before the minutes come the hours of hourly.jsonl; "minutes" leaves them out. The causes are of the minutes only.
perf_history_json() {
  local hrs='[]'
  [ "${3:-}" = minutes ] || hrs="$(perf_history_hours "$1" "$2" | jq -sc .)" || hrs='[]'
  perf_history_lines "$1" "$2" | jq -sc --argjson a "$1" --argjson b "$2" --argjson hrs "$hrs" "$PERF_REPORT_JQ"'
    def peak(f; g): ($hrs + . | map({t, v: ([f, g] | map(num // empty) | max)}) | map(select(.v != null)) | max_by(.v)) // null;
    def hsum(f): $hrs | map(f) | add // 0;
    . as $l | (length + hsum(.n)) as $n
    | (($b - $a) / 60 | floor) as $all
    | {since: $a, until: $b, first: (($hrs + $l)[0].t // null), last: ($l[-1].t // (if ($hrs | length) > 0 then $hrs[-1].t + 3600 else null end)), hoursFromHourly: ($hrs | length),
       minutes: {total: $n, green: ((map(select(.lvl == "green")) | length) + hsum(.n - .y - .r)), yellow: ((map(select(.lvl == "yellow")) | length) + hsum(.y)),
                 red: ((map(select(.lvl == "red")) | length) + hsum(.r)), missing: ([$all - $n, 0] | max)}}
    # Why minutes are missing (lib/x-perf-store.sh writes gap and gw into the line after a gap): sleep, restart, agent (it did not run).
    | .missingWhy = ([($l[] | select((.gap | type) == "number") | {k: (.gw // "agent"), v: (([.t, $b] | min) - ([.t - .gap, $a] | max))} | select(.v >= 90) | .v |= (. / 60 | floor)),
        ($hrs[] | .why // {} | to_entries[] | {k: .key, v: .value})] | group_by(.k) | map({key: .[0].k, value: (map(.v) | add)}) | from_entries)
    | .share = (.minutes | if $n == 0 then null else {green: (.green * 100 / $n | round), yellow: (.yellow * 100 / $n | round), red: (.red * 100 / $n | round)} end)
    | .peaks = {loadPerCore: ($l | peak(.lpc; .pk.l?)), swapMB: ($l | peak(.swap; .pk.s?)), swapoutMBPerMin: ($l | peak(.so; .pk.o?)),
                checks: ($l | peak(.checks; null)), sessions: ($l | peak(.ses; null)),
                lowestFreePct: ($hrs + $l | map(select(.free != null) | {t, v: .free}) | min_by(.v)), lowestDiskGB: ($l | map(select(.disk != null) | {t, v: .disk}) | min_by(.v))}
    | .avgLoadPerCore = (($l | map(select(.lpc != null) | [.lpc, 1])) + ($hrs | map(select(.lpc != null) | [.lpc * .n, .n])) | if length == 0 then null else ((map(.[0]) | add) / (map(.[1]) | add) | r2) end)
    | .causes = ($l | map(select(.lvl != "green") | {lvl, c: cause}) | map(select(.c != null)) | group_by(.c)
        | map({key: .[0].c, name: (.[0].c | gname(false)), minutes: length, red: (map(select(.lvl == "red")) | length)}) | sort_by(-.minutes, .key))
    # The time in blocks of 10 minutes (an hour, "s": 3600, where only that is left), for a chart or an answer that needs the course, not every line.
    | .blocks = ($hrs | map({t, s: 3600, green: (.n - .y - .r), yellow: .y, red: .r, load: (.lpc | r2), peak: ([.lpc, .pk.l?] | map(num // empty) | max)})) + ($l | group_by(.t / 600 | floor) | map({t: (.[0].t / 600 | floor * 600), green: (map(select(.lvl == "green")) | length),
        yellow: (map(select(.lvl == "yellow")) | length), red: (map(select(.lvl == "red")) | length),
        load: (map(.lpc // empty) | if length == 0 then null else (add / length | r2) end), peak: (map([.lpc, .pk.l?] | map(num // empty) | max // empty) | max)}))'
}

perf_history_csv() {  # perf_history_csv <from> <until>: one row a minute; an empty cell where an old line has no figure
  echo "time,level,load_per_core,peak_load_per_core,swap_mb,swapout_mb_per_min,free_pct,pressure,checks,check_weight,may_start,sessions,disk_gb"
  perf_history_lines "$1" "$2" | jq -r '[(.t | todate), .lvl, .lpc, .pk.l?, .swap, .so, .free, .pr, .checks, .w, .adm, .ses, .disk]
    | map(if . == null then "" else tostring end) | join(",")'
}

perf_history_print() {  # stdin: perf_history_json
  jq -r "$PERF_REPORT_JQ"'
    if .minutes.total == 0 then "No history in this time. The perf agent writes it (deploys perf install --yes)." else
    "The Mac from \(.since | hm) to \(.until | hm): \(.minutes.red | dur) red, \(.minutes.yellow | dur) yellow, \(.minutes.green | dur) green"
      + (if .minutes.missing > 5 then " (\(.minutes.missing | dur) without figures: \([.missingWhy | (.sleep // empty | "asleep \(dur)"), (.restart // empty | "restart \(dur)"), (.agent // empty | "the agent did not run \(dur)")] | if length == 0 then "asleep, or the agent was off" else join(", ") end))" else "" end),
    "  load per core: \(.avgLoadPerCore // "–") on average" + (if .peaks.loadPerCore then ", \(.peaks.loadPerCore.v) at the most (\(.peaks.loadPerCore.t | hm))" else "" end),
    (if .peaks.swapMB then "  swap: \(.peaks.swapMB.v / 1024 | r1) GB at the most (\(.peaks.swapMB.t | hm))" else empty end),
    (if .peaks.lowestFreePct then "  memory free: \(.peaks.lowestFreePct.v) % at the least (\(.peaks.lowestFreePct.t | hm))" else empty end),
    (if .peaks.checks then "  heavy checks at once: \(.peaks.checks.v) at the most (\(.peaks.checks.t | hm))" else empty end),
    (if (.causes | length) > 0 then "", "  WHAT FILLED IT (minutes yellow or red)", (.causes[:6][] | "    \(.minutes | tostring | . + "       " | .[:7])\(.name)" + (if .red > 0 then " (\(.red) red)" else "" end)) else empty end)
    end'
}

perf_since() {  # perf_since 90m|6h|2d: seconds, or fails (perf_dur, plus days)
  local sec
  case "$1" in *d) sec="${1%d}"; case "$sec" in ''|*[!0-9]*|????*) return 1 ;; esac; sec=$((10#$sec * 86400)) ;; *) sec="$(perf_dur "$1")" || return 1 ;; esac
  case "$sec" in ''|0|*[!0-9]*) return 1 ;; esac
  echo "$sec"
}

perf_history_main() {
  local since=6h fmt=text now sec
  [ "${json:-0}" != 1 ] || fmt=json
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --since) since="${2:-}"; [ "$#" -lt 2 ] || shift ;;
      --csv) fmt=csv ;;
      --summary) fmt=summary ;;
      *) echo "Usage: deploys perf history [--since 6h] [--json|--csv|--summary]" >&2; return 2 ;;
    esac
    shift
  done
  sec="$(perf_since "$since")" || { echo "--since takes a time such as 90m, 6h or 1d" >&2; return 2; }
  now="$(perf_now)"
  case "$fmt" in
    json) perf_history_json $((now - sec)) "$now" ;;
    csv) perf_history_csv $((now - sec)) "$now" ;;
    summary) perf_history_json $((now - sec)) "$now" | jq -r "$PERF_REPORT_JQ"'
      if .minutes.total == 0 then "no history" else "\(.minutes.red) min red, \(.minutes.yellow) min yellow, \(.minutes.green) min green; load per core up to \(.peaks.loadPerCore.v // "–")"
        + (if .causes[0] then "; mostly \(.causes[0].name)" else "" end) end' ;;
    *) perf_history_json $((now - sec)) "$now" | perf_history_print ;;
  esac
}

# --- one day as a page ---

perf_day_start() { date -j -f '%Y-%m-%d %H:%M:%S' "$1 00:00:00" +%s 2>/dev/null || date -d "$1 00:00:00" +%s 2>/dev/null; }

# perf_export_html <day> <from> <until> <de true|false>: the page. Status colours always come with their word; the table
# per hour holds every figure the chart shows. Only numbers, fixed words and the date reach the page.
perf_export_html() {
  perf_history_lines "$2" "$3" | jq -sr --arg day "$1" --argjson a "$2" --argjson b "$3" --argjson de "$4" \
    --argjson lim "$(perf_conf | jq -c '(.maxLoadPerCore | numbers) // 1')" --argjson h "$(perf_history_json "$2" "$3" minutes)" "$PERF_REPORT_JQ"'
    def w($en; $g): if $de then $g else $en end;
    def n: if . == null then "–" else tostring | if $de then sub("[.]"; ",") else . end end;
    def pad2: tostring | if length < 2 then "0" + . else . end;
    def lv: {green: w("green"; "grün"), yellow: w("yellow"; "gelb"), red: w("red"; "rot")}[.];
    960 as $W | 200 as $H | ($b + 1 - $a) as $span
    | def x: (. - $a) * $W / $span | r1;
      . as $l
    | (([$l[] | .lpc, .pk.l? | num // empty] + [$lim * 1.2]) | max | if . <= 2 then (. * 2 | ceil / 2) else ceil end) as $max
    | def y: $H - ([., $max] | min) * $H / $max | r1;
      # runs of one level: a gap over 3 minutes ends a run
      (reduce $l[] as $p ([]; if length > 0 and .[-1].lvl == $p.lvl and $p.t - .[-1].e <= 180 then .[-1].e = $p.t else . + [{lvl: $p.lvl, s: $p.t, e: $p.t}] end)) as $runs
    | (reduce ($l[] | select(.lpc != null)) as $p ({d: "", e: 0}; .d += (if $p.t - .e <= 180 then "L" else "M" end) + "\($p.t | x) \($p.lpc | y)" | .e = $p.t) | .d) as $path
    | [range(0; 9) | $a + . * $span / 8] as $ticks
    | w("Load of the Mac"; "Auslastung des Macs") as $title
    | "<!doctype html>\n<html lang=\"\(w("en"; "de"))\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">",
      "<title>\($title), \($day)</title><style>",
      ":root{color-scheme:light dark;--bg:#fff;--ink:#191919;--ink2:#666;--grid:#e6e6e6;--line:#257de0;--green:#0aac23;--yellow:#fbb315;--red:#dc3c3d}",
      "@media(prefers-color-scheme:dark){:root{--bg:#191919;--ink:#efefef;--ink2:#9c9c9c;--grid:#333;--line:#338ced}}",
      "body{margin:0 auto;max-width:1040px;padding:32px 20px;background:var(--bg);color:var(--ink);font:15px/1.5 -apple-system,system-ui,sans-serif}",
      "h1{font-size:24px;margin:0}h2{font-size:16px;margin:32px 0 8px}p{color:var(--ink2);margin:4px 0}svg{display:block;width:100%;height:auto;overflow:visible}",
      ".tiles{display:flex;flex-wrap:wrap;gap:12px 36px;margin:24px 0}.tiles b{display:block;font-size:26px;font-weight:600}.tiles span,.key{color:var(--ink2);font-size:13px}",
      ".key i{display:inline-block;width:10px;height:10px;border-radius:2px;margin:0 5px 0 14px}.key i:first-child{margin-left:0}",
      ".green{fill:var(--green);background:var(--green)}.yellow{fill:var(--yellow);background:var(--yellow)}.red{fill:var(--red);background:var(--red)}",
      "text{fill:var(--ink2);font-size:12px}.wrap{overflow-x:auto}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}th,td{text-align:right;padding:4px 10px;border-bottom:1px solid var(--grid)}th{color:var(--ink2);font-weight:500}th:first-child,td:first-child{text-align:left}",
      "#plot{position:relative}#tip{position:absolute;top:0;pointer-events:none;display:none;background:var(--bg);border:1px solid var(--grid);border-radius:6px;padding:4px 8px;font-size:13px;white-space:nowrap}</style></head><body>",
      "<h1>\($title)</h1><p>\($day)</p>",
      (if ($l | length) == 0 then "<p>\(w("No figures for this day."; "Keine Werte für diesen Tag."))</p>" else
      "<div class=\"tiles\"><div><b>\($h.minutes.red | dur)</b><span>\(w("red (overloaded)"; "rot (überlastet)"))</span></div><div><b>\($h.minutes.yellow | dur)</b><span>\(w("yellow (busy)"; "gelb (beschäftigt)"))</span></div><div><b>\($h.minutes.green | dur)</b><span>\(w("green"; "grün"))</span></div><div><b>\($h.peaks.loadPerCore.v | n)</b><span>\(w("peak load per core"; "höchste Last pro Kern"))</span></div>\(if $h.peaks.swapMB then "<div><b>\($h.peaks.swapMB.v / 1024 | r1 | n) GB</b><span>\(w("most swap in use"; "höchster Swap"))</span></div>" else "" end)</div>",
      "<h2>\(w("Load per core and level, minute by minute"; "Last pro Kern und Stufe, Minute für Minute"))</h2>",
      "<div id=\"plot\"><svg viewBox=\"-34 -8 1000 262\" role=\"img\" aria-label=\"\(w("Load per core over the day; the table below has the figures"; "Last pro Kern über den Tag; die Werte stehen in der Tabelle unten"))\">",
      ([0, $max / 2, $max] | .[] | "<line x1=\"0\" x2=\"\($W)\" y1=\"\(y)\" y2=\"\(y)\" stroke=\"var(--grid)\"/><text x=\"-8\" y=\"\(y + 4)\" text-anchor=\"end\">\(n)</text>"),
      "<line x1=\"0\" x2=\"\($W)\" y1=\"\($lim | y)\" y2=\"\($lim | y)\" stroke=\"var(--ink2)\" stroke-dasharray=\"4 4\"/><text x=\"\($W)\" y=\"\(($lim | y) - 5)\" text-anchor=\"end\">\(w("limit"; "Grenze")) \($lim | n)</text>",
      "<path d=\"\($path)\" fill=\"none\" stroke=\"var(--line)\" stroke-width=\"2\" stroke-linejoin=\"round\" stroke-linecap=\"round\"/>",
      ($runs[] | "<rect class=\"\(.lvl)\" x=\"\(.s | x)\" y=\"212\" width=\"\(([(.e + 60 - .s) * $W / $span, 0.7] | max) * 100 | round / 100)\" height=\"14\"><title>\(.s | hm)–\(.e + 60 | hm): \(.lvl | lv)</title></rect>"),
      ($ticks[] | "<text x=\"\(x)\" y=\"246\" text-anchor=\"middle\">\(floor | hm)</text>"),
      "<line id=\"cross\" y1=\"0\" y2=\"226\" stroke=\"var(--ink2)\" visibility=\"hidden\"/></svg><div id=\"tip\"></div></div>",
      "<p class=\"key\"><i class=\"green\"></i>\(w("green"; "grün"))<i class=\"yellow\"></i>\(w("yellow"; "gelb"))<i class=\"red\"></i>\(w("red"; "rot"))</p>",
      (if ($h.causes | length) > 0 then "<h2>\(w("What filled the Mac"; "Was den Mac gefüllt hat"))</h2><div class=\"wrap\"><table><tr><th>\(w("Group"; "Gruppe"))</th><th>\(w("Minutes yellow or red"; "Minuten gelb oder rot"))</th><th>\(w("of these red"; "davon rot"))</th></tr>",
        ($h.causes[] | "<tr><td>\(.key | gname($de))</td><td>\(.minutes)</td><td>\(.red)</td></tr>"), "</table></div>" else empty end),
      "<h2>\(w("Per hour"; "Pro Stunde"))</h2><div class=\"wrap\"><table><tr><th>\(w("Hour"; "Stunde"))</th><th>\(w("green"; "grün"))</th><th>\(w("yellow"; "gelb"))</th><th>\(w("red"; "rot"))</th><th>\(w("load, average"; "Last, Mittel"))</th><th>\(w("load, peak"; "Last, Spitze"))</th><th>\(w("most swap, GB"; "höchster Swap, GB"))</th></tr>",
      ($l | group_by(.t - $a | . / 3600 | floor) | .[] | "<tr><td>\(.[0].t - ((.[0].t - $a) % 3600) | hm)</td>" + ([(map(select(.lvl == "green")) | length), (map(select(.lvl == "yellow")) | length), (map(select(.lvl == "red")) | length),
          (map(.lpc // empty) | if length == 0 then null else (add / length | r2) end), (map(.lpc, .pk.l? | num // empty) | max), (map(.swap // empty) | max | if . == null then null else (. / 1024 | r1) end)] | map("<td>\(n)</td>") | join("")) + "</tr>"),
      "</table></div>",
      "<script>const D=\([$l[] | select(.lpc != null) | [(.t | x), .lpc, (.t | hm), .lvl]] | tojson),W={green:\"\("green" | lv)\",yellow:\"\("yellow" | lv)\",red:\"\("red" | lv)\"},p=document.getElementById(\"plot\"),s=p.querySelector(\"svg\"),c=document.getElementById(\"cross\"),t=document.getElementById(\"tip\");",
      "p.onpointermove=e=>{if(!D.length)return;const r=s.getBoundingClientRect(),u=(e.clientX-r.left)*1000/r.width-34;let b=D[0];for(const d of D)if(Math.abs(d[0]-u)<Math.abs(b[0]-u))b=d;c.setAttribute(\"x1\",b[0]);c.setAttribute(\"x2\",b[0]);c.setAttribute(\"visibility\",\"visible\");t.style.display=\"block\";t.textContent=b[1].toLocaleString(document.documentElement.lang)+\"  ·  \"+b[2]+\"  ·  \"+W[b[3]];const q=(b[0]+34)*r.width/1000;t.style.left=(q>r.width/2?q-t.offsetWidth-10:q+10)+\"px\"};p.onpointerleave=()=>{t.style.display=\"none\";c.setAttribute(\"visibility\",\"hidden\")};</script>" end),
      "<p>\(w("Made by Deploy Center. Without names of projects, programs or folders."; "Erstellt von Deploy Center. Ohne Namen von Projekten, Programmen oder Ordnern."))</p></body></html>"'
}

perf_export_main() {
  local day="" out="" de="" a b now usage="Usage: deploys perf export [--day YYYY-MM-DD] [--out <file>|-] [--lang en|de]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --day|--out|--lang) [ "$#" -ge 2 ] || { echo "$usage" >&2; return 2; }
        case "$1" in --day) day="$2" ;; --out) out="$2" ;; *) case "$2" in de) de=true ;; en) de=false ;; *) echo "$usage" >&2; return 2 ;; esac ;; esac; shift ;;
      *) echo "$usage" >&2; return 2 ;;
    esac
    shift
  done
  now="$(perf_now)"
  [ -n "$day" ] || day="$(date -r "$now" +%Y-%m-%d 2>/dev/null || date -d "@$now" +%Y-%m-%d)"
  case "$day" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) echo "--day takes a date such as 2027-01-31" >&2; return 2 ;; esac
  a="$(perf_day_start "$day")" || a=""; [ -n "$a" ] || { echo "$day is no date" >&2; return 2; }
  # The next midnight, not 24 h later: a day with a clock change has 23 or 25 hours.
  b="$(date -r $((a + 100800)) +%Y-%m-%d 2>/dev/null || date -d "@$((a + 100800))" +%Y-%m-%d)"; b="$(perf_day_start "$b")"
  [ -n "$de" ] || { de=false; if declare -F disk_de >/dev/null && disk_de; then de=true; fi; }
  [ -n "$out" ] || out="mac-load-$day.html"
  if [ -z "$(perf_history_lines "$a" $((b - 1)) | head -n 1)" ]; then
    echo "No history for $day: the minute history keeps the last 24 hours (docs/PERF.md)." >&2; return 1
  fi
  if [ "$out" = - ]; then perf_export_html "$day" "$a" $((b - 1)) "$de"; return; fi
  perf_export_html "$day" "$a" $((b - 1)) "$de" > "$out" || { echo "Could not write $out" >&2; return 1; }
  if [ "${json:-0}" = 1 ]; then jq -nc --arg f "$out" --arg d "$day" '{file: $f, day: $d}'; else echo "Written: $out (no project, program or folder names in it)"; fi
}

# The one entry of lib/perf.sh for every command about the history.
perf_report_main() {
  local sub="$1"; shift
  case "$sub" in
    history) perf_history_main "$@" ;;
    export) perf_export_main "$@" ;;
    usage) perfuse_main "$@" ;;
    commands) perfuse_commands_main "$@" ;;
    causes) perfcause_main "$@" ;;
    why) perfwhy_main "$@" ;;
    at) perfat_main "$@" ;;
    builds) perfbuilds_main "$@" ;;
    gate-stats) perfgate_main "$@" ;;
    balance) perfbal_main "$@" ;;
    calibrate) perfcal_main "$@" ;;
    metrics) perfout_metrics ;;
    advice) perfout_advice_main "$@" ;;
    warn) perfwarn_main "$@" ;;   # lib/x-perf-warn.sh
    bench) perfbench_main "$@" ;;   # lib/x-perf-bench.sh
    battery) perfbat_main "$@" ;;
    stacks) perfstacks_main "$@" ;;   # lib/x-perf-stacks.sh
    cloud) perfcloud_main "$@" ;;   # lib/x-perf-cloud.sh
    selftest) perfself_main "$@" ;;   # lib/x-perf-level.sh
    *) echo "perf $sub needs a newer lib/ next to deploys" >&2; return 1 ;;
  esac
}
