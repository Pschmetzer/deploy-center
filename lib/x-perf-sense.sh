# shellcheck shell=bash
# lib/x-perf-sense.sh — more figures in the minute line of the perf agent (perf/history.jsonl), without sudo and cheap.
#
#   cu cs ci   CPU user, system, idle in % over one second (iostat)       gpu   busiest GPU in % (ioreg IOAccelerator)
#   cmp        MB the memory compressor holds; pi po MB/min paged in and out (vm_stat)
#   dr dw      disk MB/s read and written (ioreg IOBlockStorageDriver)     ni no network MB/s in and out, en* only (netstat)
#   np nt      processes; threads (top, every 5 min)                       up    seconds since the start of the Mac
#   bat ac bw  battery %, 1 on mains, W into (+) or out of (-) the battery; sw W the whole Mac takes (ioreg AppleSmartBattery)
#   lim        CPU speed limit in %, 100 = none (pmset -g therm)
#   spot tm xp CPU of Spotlight, Time Machine, XProtect in % of a core (ps)
#   own        CPU ms the whole run of the agent before this one used
#   sim tb     open simulators and test browsers (every 5 min; each with age and MB in perf/open.json)
# Rates are the mean since the line before, null after a gap over 5 minutes. null always means no value, never 0.
# `pmset -g thermlog` never ends; `pmset -g therm` prints the same limit once. That the Mac slept is in gap and gw (x-perf-store.sh).
# Once a day a line in perf/sizes.jsonl (two years): {t, d, ssdMB written on day d, ssdTotalTB over its life (smartctl, when it is
# installed), dockerImagesMB, dockerBuildMB, caches [{path, mb}] (perf/caches.json, lib/perfdocker.sh)}. Docker is only asked while it runs.
# Everything is read by one child with a time limit. Tests: files in DEPLOYS_PERF_FIXTURE. Sourced by deploys; uses lib/perf.sh,
# with_timeout, perfstore_put (lib/x-perf-store.sh), perf_maint_engine, disk_unit_kb, job_lock. Bash 3.2.

PERFSENSE_KEYS='["cu","cs","ci","gpu","cmp","pi","po","dr","dw","ni","no","np","nt","up","bat","ac","bw","sw","lim","spot","tm","xp","own","sim","tb"]'

# perfsense_read: the outputs of all sources, each after a line "@@ <name>". A source that fails is empty.
perfsense_read() {
  local n
  if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ]; then
    for n in iostat vm_stat ioblock ioaccel iobatt netstat therm pscpu; do echo "@@ $n"; cat "$DEPLOYS_PERF_FIXTURE/$n" 2>/dev/null; done; return 0
  fi
  command -v ioreg >/dev/null 2>&1 || return 1   # not a Mac
  with_timeout 20 /bin/bash -c 'echo "@@ iostat"; iostat -c 2 -w 1; echo "@@ vm_stat"; vm_stat
    for c in "ioblock IOBlockStorageDriver" "ioaccel IOAccelerator" "iobatt AppleSmartBattery"; do echo "@@ ${c% *}"; ioreg -r -d 1 -w 0 -c "${c#* }"; done
    echo "@@ netstat"; netstat -ibn; echo "@@ therm"; pmset -g therm; echo "@@ pscpu"; ps -axo pcpu=,comm=' 2>/dev/null
}

# perfsense_parse <now> <state "epoch in out read write nin nout">: stdin perfsense_read. Prints "key value" lines, then "S <new state>" and
# "W <MB written since the line before>". A value that was not there gives no line. Pure.
perfsense_parse() {
  LC_ALL=C awk -v now="$1" -v st="$2" '
    function num(v) { return v ~ /^-?[0-9]+(\.[0-9]+)?$/ }
    function out(k, v, f) { v = sprintf(f, v); if (v ~ /\./) sub(/\.?0+$/, "", v); print k, (v == "-0" ? 0 : v) }
    # "Name"=123 inside a dictionary
    function dict(s, k,   i, t) { i = index(s, "\"" k "\"="); if (!i) return ""; t = substr(s, i + length(k) + 3); if (match(t, /^[0-9]+/)) return substr(t, 1, RLENGTH); return "" }
    # ioreg prints a negative number as 2^64 less it, which a double cannot hold: by its last nine digits.
    function signed(v,   d) { if (length(v) < 19) return v + 0; d = 709551616 - substr(v, length(v) - 8); if (d < 0) d += 1000000000; return -d }
    # What came since the last line: "" without one, after a gap, or when the counter started again.
    function since(cur, old) { return (cur == "" || old == "-" || old == "" || !ok || cur + 0 < old + 0) ? "" : cur - old }
    BEGIN { split(st, o, " "); dt = now - o[1]; ok = (o[1] > 0 && dt >= 20 && dt <= 300) }
    /^@@ / { src = $2; ln = 0; next }
    { ln++ }
    src == "iostat" { h = 0; for (i = 1; i <= NF; i++) { if ($i == "us") { cu = i; h = 1 } }
      if (!h && cu && num($cu) && num($(cu + 2))) { u = $cu; s = $(cu + 1); d = $(cu + 2); nio++ } next }
    src == "vm_stat" { if (/page size of/) { for (i = 1; i < NF; i++) if ($i == "of") pg = $(i + 1) }
      v = $NF; sub(/\.$/, "", v); if (!num(v)) next
      if (/^Pages occupied by compressor/) co = v; else if (/^Pageins/) pin = v; else if (/^Pageouts/) pout = v; next }
    src == "ioblock" && /"Statistics" = / { r = dict($0, "Bytes (Read)"); w = dict($0, "Bytes (Write)"); if (r != "") { rd += r; hr = 1 } if (w != "") { wr += w; hr = 1 } next }
    src == "ioaccel" && /"PerformanceStatistics" = / { v = dict($0, "Device Utilization %"); if (v != "" && (g == "" || v + 0 > g)) g = v + 0; next }
    src == "iobatt" { if (match($0, /^[ |]*"[A-Za-z]+" = /)) { k = $0; sub(/^[ |]*"/, "", k); sub(/".*/, "", k); v = substr($0, RSTART + RLENGTH); B[k] = v
        if (k == "PowerTelemetryData") load = dict(v, "SystemLoad") } next }
    # Name Mtu <Link#n> [address] Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll: from the end, the address may be missing.
    src == "netstat" { if ($1 ~ /^en[0-9]+\*?$/ && $3 ~ /^<Link/ && num($(NF - 4)) && num($(NF - 1))) { ni += $(NF - 4); no += $(NF - 1); hn = 1 } next }
    src == "therm" { if (/CPU_Speed_Limit/ && num($NF)) lim = $NF; next }
    src == "pscpu" { if (!num($1)) next; np++; c = $0; sub(/^ *[0-9.]+ +/, "", c); sub(/.*\//, "", c)
      if (c ~ /^(mds|mds_stores|mdbulkimport|corespotlightd|spotlightknowledged)$/ || c ~ /^mdworker/) sp += $1
      else if (c ~ /^(backupd|backupd-helper)$/) tm += $1
      else if (c ~ /^X[Pp]rotect/ || c == "MRT") xp += $1
      next }
    END {
      if (nio > 1) { out("cu", u, "%d"); out("cs", s, "%d"); out("ci", d, "%d") }
      if (g != "") out("gpu", g, "%d")
      if (pg && co != "") out("cmp", co * pg / 1048576, "%d")
      if (pg) { v = since(pin, o[2]); if (v != "") out("pi", v * pg / 1048576 * 60 / dt, "%.1f"); v = since(pout, o[3]); if (v != "") out("po", v * pg / 1048576 * 60 / dt, "%.1f") }
      if (hr) { v = since(rd, o[4]); if (v != "") out("dr", v / 1048576 / dt, "%.2f"); v = since(wr, o[5]); if (v != "") out("dw", v / 1048576 / dt, "%.2f")
        # The volume of a day counts what a gap hid too. A counter that started again (a restart) gives what it has.
        if (o[5] != "" && o[5] != "-") W = (wr >= o[5] + 0) ? wr - o[5] : wr }
      if (hn) { v = since(ni, o[6]); if (v != "") out("ni", v / 1048576 / dt, "%.2f"); v = since(no, o[7]); if (v != "") out("no", v / 1048576 / dt, "%.2f") }
      if (np) { out("np", np, "%d"); out("spot", sp, "%.1f"); out("tm", tm, "%.1f"); out("xp", xp, "%.1f") }
      if (num(B["CurrentCapacity"])) { m = num(B["MaxCapacity"]) && B["MaxCapacity"] > 0 ? B["MaxCapacity"] : 100; out("bat", B["CurrentCapacity"] * 100 / m, "%d")
        if (B["ExternalConnected"] != "") out("ac", B["ExternalConnected"] == "Yes" ? 1 : 0, "%d")
        a = B["InstantAmperage"] != "" ? B["InstantAmperage"] : B["Amperage"]
        if (num(a) && num(B["Voltage"])) { a = signed(a) * B["Voltage"] / 1000000; out("bw", a, "%.1f")
          if (load == "" && B["ExternalConnected"] == "No") out("sw", -a, "%.1f") }
        if (load != "" && load + 0 > 0) out("sw", load / 1000, "%.1f") }
      if (lim != "") out("lim", lim, "%d")
      if (W != "") out("W", W / 1048576, "%.1f")
      printf "S %s %s %s ", now, (pin == "" ? "-" : pin), (pout == "" ? "-" : pout)
      if (hr) printf "%.0f %.0f ", rd, wr; else printf "- - "
      if (hn) printf "%.0f %.0f\n", ni, no; else printf "- -\n" }'
}

# perfsense_open_parse: stdin "pid ppid rss etime args" lines: {sims: [{udid, ageMin, mb}], browsers: [{pid, name, ageMin, mb}]}. A simulator is
# a launchd_sim with everything below it, a test browser its topmost process with everything below it. Pure.
perfsense_open_parse() {
  LC_ALL=C awk '
    function secs(e,   d, n, t, s, i) { d = 0; if (e ~ /-/) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
      n = split(e, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; return d * 86400 + s }
    { p = $1; par[p] = $2; rss[p] = $3; age[p] = secs($4); a = $0; for (i = 1; i <= 4; i++) sub(/^[ \t]*[^ \t]+/, "", a); k[p] = ""
      if (a ~ /launchd_sim/ && match(a, /CoreSimulator\/Devices\/[0-9A-F-]+/)) { k[p] = "sim"; id[p] = substr(a, RSTART + 22, RLENGTH - 22) }
      else if (a ~ /ms-playwright|Chrome for Testing|chrome-headless-shell|headless_shell/) { k[p] = "tb"
        id[p] = a ~ /headless[-_]shell/ ? "Chrome Headless Shell" : a ~ /Chrome for Testing/ ? "Chrome for Testing" : a ~ /webkit|WebKit/ ? "WebKit" : a ~ /[Ff]irefox/ ? "Firefox" : "Playwright browser" }
      ord[++n] = p }
    END { for (i = 1; i <= n; i++) { q = ord[i]; r = ""; for (d = 0; d < 40 && (q in rss); d++) { if (k[q] != "") r = q; if (par[q] == q) break; q = par[q] } if (r != "") mb[r] += rss[ord[i]] / 1024 }
      for (i = 1; i <= n; i++) { p = ord[i]; if (p in mb) printf "%s\t%s\t%s\t%d\t%d\n", k[p], p, id[p], age[p] / 60, mb[p] } }' \
    | jq -Rnc '[inputs | split("\t")] | {sims: [.[] | select(.[0] == "sim") | {udid: .[2], ageMin: (.[3] | tonumber), mb: (.[4] | tonumber)}],
        browsers: [.[] | select(.[0] == "tb") | {pid: (.[1] | tonumber), name: .[2], ageMin: (.[3] | tonumber), mb: (.[4] | tonumber)}]}'
}

# perfsense_open <now>: every 5 minutes perf/open.json {t, threads, sims with their names, browsers}.
perfsense_open() {
  local now="$1" ps o th names='{}' u n
  [ $((now - $(perf_stamp open.stamp))) -ge 290 ] || return 0
  echo "$now" > "$PERF_DIR/open.stamp"
  ps="$(perf_src ps-open ps -axo pid=,ppid=,rss=,etime=,args=)"; [ -n "$ps" ] || return 0
  o="$(perfsense_open_parse <<<"$ps")" || return 0
  th="$(perf_src topline with_timeout 15 top -l 1 -n 0 -F -R | awk '/^Processes:/ { for (i = 2; i <= NF; i++) if ($i ~ /^threads/) { print $(i - 1) + 0; exit } }')"
  for u in $(jq -r '.sims[].udid' <<<"$o"); do
    n="$(perf_src "sim-$u" plutil -extract name raw -o - "$HOME/Library/Developer/CoreSimulator/Devices/$u/device.plist")" || n=""
    [ -z "$n" ] || names="$(jq -c --arg u "$u" --arg n "$n" '.[$u] = $n' <<<"$names")"
  done
  ( umask 077; jq -c --argjson t "$now" --argjson th "${th:-null}" --argjson n "$names" '{t: $t, threads: $th} + (.sims |= map(. + {name: ($n[.udid] // null)}))' <<<"$o" > "$PERF_DIR/open.json.$$" ) && mv -f "$PERF_DIR/open.json.$$" "$PERF_DIR/open.json"
}

# perfsense_line <history line>: the line with the keys above. On any error the line as it was.
perfsense_line() {
  local line="$1" now read="" got="" st new boot=0 own=null open=null out day w
  now="$(jq -r '.t // empty' <<<"$line" 2>/dev/null)"; case "$now" in ''|*[!0-9]*) printf '%s\n' "$line"; return 0 ;; esac
  perfsense_open "$now" || true
  st="$(cat "$PERF_DIR/sense.tsv" 2>/dev/null)" || st=""
  read="$(perfsense_read)" || read=""
  [ -z "$read" ] || got="$(perfsense_parse "$now" "$st" <<<"$read")" || got=""
  new="$(sed -n 's/^S //p' <<<"$got")"; [ -z "$new" ] || echo "$new" > "$PERF_DIR/sense.tsv"
  # What was written today, "day MB"; perfsense_daily takes the day before out of it.
  w="$(sed -n 's/^W //p' <<<"$got")"
  if [ -n "$w" ]; then day="$(perfuse_day "$now")"; awk -v d="$day" -v w="$w" '$1 == d { s = $2; next } NF == 2 { last = $0 } END { if (last != "") print last; printf "%s %.1f\n", d, s + w }' "$PERF_DIR/sense-written" 2>/dev/null > "$PERF_DIR/sense-written.$$" || echo "$day $w" > "$PERF_DIR/sense-written.$$"
    mv -f "$PERF_DIR/sense-written.$$" "$PERF_DIR/sense-written"; fi
  IFS=' ' read -r _ boot 2>/dev/null < "$PERF_DIR/clock.tsv" || boot=0
  case "$boot" in ''|*[!0-9]*) boot=0 ;; esac
  own="$(cat "$PERF_DIR/sense-own" 2>/dev/null)" || own=null; case "$own" in ''|*[!0-9]*) own=null ;; esac
  open="$(jq -c --argjson n "$now" 'select((.t | type) == "number" and .t <= $n and .t > $n - 600)' "$PERF_DIR/open.json" 2>/dev/null)" || open=null
  out="$(jq -c --arg got "$got" --argjson now "$now" --argjson boot "$boot" --argjson own "$own" --argjson open "${open:-null}" --argjson keys "$PERFSENSE_KEYS" '
    ($got | split("\n") | map(split(" ") | select(length == 2 and .[0] != "W") | {key: .[0], value: (.[1] | tonumber? // null)}) | from_entries) as $g
    | . + ($keys | map({key: ., value: ($g[.] // null)}) | from_entries)
        + {up: (if $boot > 0 and $now > $boot then $now - $boot else null end), own: $own, nt: $open.threads, sim: ($open.sims | if . == null then null else length end), tb: ($open.browsers | if . == null then null else length end)}' <<<"$line" 2>/dev/null)" || out=""
  printf '%s\n' "${out:-$line}"
}

# perfsense_cost: the last thing a run of the agent does: its CPU time so far, with everything it started and waited for.
# `times` in this shell, not in $(…): a subshell counts from nothing.
perfsense_cost() {
  times > "$PERF_DIR/sense-times.$$" 2>/dev/null || return 0
  awk '{ for (i = 1; i <= NF; i++) { split($i, a, "m"); gsub(/,/, ".", a[2]); s += a[1] * 60 + a[2] } } END { printf "%d\n", s * 1000 }' "$PERF_DIR/sense-times.$$" > "$PERF_DIR/sense-own"
  rm -f "$PERF_DIR/sense-times.$$"
}

# perfsense_sizes <now> <day> <MB written on it or null>: the line of sizes.jsonl.
perfsense_sizes() {
  local d="${DEPLOYS_DOCKER_BIN:-docker}" df="" img=null bld=null tb=null caches='[]' l
  if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ] || { declare -F perf_maint_engine >/dev/null && [ -n "$(perf_maint_engine)" ] && command -v "$d" >/dev/null 2>&1; }; then
    df="$(perf_src dockerdf with_timeout 60 "$d" system df --format '{{.Type}}|{{.Size}}')" || df=""
    l="$(sed -n 's/^Images|//p' <<<"$df")"; [ -z "$l" ] || img=$(( $(disk_unit_kb "$l") / 1024 ))
    l="$(sed -n 's/^Build Cache|//p' <<<"$df")"; [ -z "$l" ] || bld=$(( $(disk_unit_kb "$l") / 1024 ))
  fi
  if [ -n "${DEPLOYS_PERF_FIXTURE:-}" ] || command -v smartctl >/dev/null 2>&1; then
    l="$(perf_src smartctl with_timeout 20 smartctl -A disk0 | sed -n 's/^Data Units Written:.*\[\([0-9.,]*\) \([TGP]\)B\].*/\1 \2/p')" || l=""
    [ -z "$l" ] || tb="$(awk '{ gsub(/,/, "", $1); print ($2 == "G" ? $1 / 1000 : $2 == "P" ? $1 * 1000 : $1) + 0 }' <<<"$l")"
  fi
  caches="$(jq -c '.caches // []' "$PERF_DIR/caches.json" 2>/dev/null)" || caches='[]'
  jq -nc --argjson t "$1" --arg d "$2" --argjson w "$3" --argjson i "$img" --argjson b "$bld" --argjson tb "$tb" --argjson c "${caches:-[]}" \
    '{t: $t, d: $d, n: 1, ssdMB: $w, ssdTotalTB: $tb, dockerImagesMB: $i, dockerBuildMB: $b, caches: $c}'
}

# perfsense_daily <now>: once a day, for the day before.
perfsense_daily() {
  local now="$1" today day w l
  today="$(perfuse_day "$now")"
  [ "$(cat "$PERF_DIR/sizes.stamp" 2>/dev/null)" != "$today" ] || return 0
  echo "$today" > "$PERF_DIR/sizes.stamp"
  day="$(perfuse_day $(( $(perf_day_start "$today") - 43200 )))" || return 0
  w="$(awk -v d="$day" '$1 == d { print $2 }' "$PERF_DIR/sense-written" 2>/dev/null)" || w=""
  l="$(perfsense_sizes "$now" "$day" "${w:-null}")" || return 0
  perfstore_put sizes.jsonl "[$l]" 730 730
}

# perfsense_tick <status JSON>: from perf_tick_main, near its end. Docker may take a minute once a day; not in the background, where launchd
# ends it together with the agent's run.
perfsense_tick() {
  local now; now="$(jq -r '.time // empty' <<<"$1")"; case "$now" in ''|*[!0-9]*) return 0 ;; esac
  perfsense_daily "$now" >/dev/null 2>&1
}
