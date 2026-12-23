# shellcheck shell=bash
# lib/x-sys-watch.sh — `deploys sys-watch`: how full this computer is, and what could be cleaned up.
#
#   deploys sys-watch [--json] [--no-folders] [--no-containers] [--top N] [--root <folder>]...
#
# Disk, memory and swap, battery, running containers (OrbStack or Docker) and the biggest node_modules and build
# cache folders under ~/Documents/Claude (or the --root folders). It prints suggestions for a cleanup and NEVER
# deletes, stops or changes anything itself: a suggestion is text for you to run. Read-only.
# Limits (defaults in brackets) in ~/.config/deploys/sys-watch.json: diskWarnPct (85), diskCritPct (95),
# diskMinFreeGB (20), swapWarnMB (3072), batteryWarnPct (20), folderMinMB (200), top (10), roots (["~/Documents/Claude"]).
# Exit 0 always for a reading; the "status" field and the first line say ok, warn or crit.
# Tests: DEPLOYS_SYSWATCH_FIXTURE = a folder with df, meminfo (Linux format) or sysctl and vm_stat, batt, docker, and
# the folders to look in under roots (DEPLOYS_SYSWATCH_ROOTS, colon separated).
# Sourced by deploys; uses die_usage, with_timeout and CONFIG_DIR.
# x-command: sys-watch | disk, memory, battery, containers and the biggest node_modules and build caches, with cleanup suggestions (deletes nothing) | deploys sys-watch [--json] [--no-folders] [--no-containers] [--top N] [--root <folder>]

SYSWATCH_KINDS="node_modules .next .turbo .nuxt .svelte-kit .parcel-cache .vite .angular .cache DerivedData"

syswatch_src() {  # syswatch_src <fixture file> <command…>
  local f="$1"; shift
  if [ -n "${DEPLOYS_SYSWATCH_FIXTURE:-}" ]; then cat "$DEPLOYS_SYSWATCH_FIXTURE/$f" 2>/dev/null; else "$@" 2>/dev/null; fi
}

syswatch_conf() {
  local f="$CONFIG_DIR/sys-watch.json" c='{}'
  [ -f "$f" ] && c="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')"
  jq -nc --argjson c "$c" '{diskWarnPct:85, diskCritPct:95, diskMinFreeGB:20, swapWarnMB:3072, batteryWarnPct:20, folderMinMB:200, top:10, roots:["~/Documents/Claude"]} + $c'
}

# One JSON object: {totalMB, usedMB, freeMB, pct, path}
syswatch_disk() {
  syswatch_src df df -Pk "$HOME" | awk -v p="$HOME" 'NR == 2 { t = $2; u = $3; a = $4; pct = $5; sub(/%/, "", pct)
    printf "{\"path\":\"%s\",\"totalMB\":%d,\"usedMB\":%d,\"freeMB\":%d,\"pct\":%d}\n", p, t / 1024, u / 1024, a / 1024, pct }
    END { if (NR < 2) print "null" }'
}

# {totalMB, availableMB, usedPct, swapTotalMB, swapUsedMB}: macOS (sysctl, vm_stat) or Linux (/proc/meminfo).
syswatch_memory() {
  local mi sc vm
  if [ -n "${DEPLOYS_SYSWATCH_FIXTURE:-}" ]; then
    mi="$(cat "$DEPLOYS_SYSWATCH_FIXTURE/meminfo" 2>/dev/null || true)"
    sc="$(cat "$DEPLOYS_SYSWATCH_FIXTURE/sysctl" 2>/dev/null || true)"; vm="$(cat "$DEPLOYS_SYSWATCH_FIXTURE/vm_stat" 2>/dev/null || true)"
  else
    sc="$(sysctl -n hw.memsize vm.swapusage 2>/dev/null || true)"
    if [ -n "$sc" ]; then vm="$(vm_stat 2>/dev/null || true)"; mi=""; else mi="$(cat /proc/meminfo 2>/dev/null || true)"; fi
  fi
  if [ -n "$sc" ]; then
    { echo "$sc"; echo "@@"; echo "$vm"; } | awk '
      $0 == "@@" { vm = 1; next }
      !vm { n++; if (n == 1) mem = $1
        else { for (i = 1; i <= NF; i++) { v = $(i + 2); sub(/M$/, "", v); if ($i == "total") st = v; if ($i == "used") su = v } }
        next }
      /page size of/ { for (i = 1; i <= NF; i++) if ($i == "of") ps = $(i + 1) }
      /^Pages free:/ { f = $3 + 0 } /^Pages inactive:/ { ia = $3 + 0 } /^Pages speculative:/ { sp = $3 + 0 }
      END { if (ps == "") ps = 16384; tot = int(mem / 1048576); av = int((f + ia + sp) * ps / 1048576)
        printf "{\"totalMB\":%d,\"availableMB\":%d,\"usedPct\":%d,\"swapTotalMB\":%d,\"swapUsedMB\":%d}\n", tot, av, (tot > 0 ? 100 - av * 100 / tot : 0), st + 0, su + 0 }'
  elif [ -n "$mi" ]; then
    printf '%s\n' "$mi" | awk '
      /^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } /^SwapTotal:/ { st = $2 } /^SwapFree:/ { sf = $2 }
      END { tot = int(t / 1024); av = int(a / 1024)
        printf "{\"totalMB\":%d,\"availableMB\":%d,\"usedPct\":%d,\"swapTotalMB\":%d,\"swapUsedMB\":%d}\n", tot, av, (tot > 0 ? 100 - av * 100 / tot : 0), st / 1024, (st - sf) / 1024 }'
  else echo null; fi
}

# {pct, charging, source} or null (a desktop Mac, a server).
syswatch_battery() {
  local b=""
  if [ -n "${DEPLOYS_SYSWATCH_FIXTURE:-}" ]; then b="$(cat "$DEPLOYS_SYSWATCH_FIXTURE/batt" 2>/dev/null || true)"
  elif command -v pmset >/dev/null 2>&1; then b="$(pmset -g batt 2>/dev/null || true)"
  else
    local d s
    for d in /sys/class/power_supply/BAT*; do
      [ -r "$d/capacity" ] || continue
      s="$(cat "$d/status" 2>/dev/null || echo Unknown)"
      b="Now drawing from '$([ "$s" = Discharging ] && echo 'Battery Power' || echo 'AC Power')'
 -InternalBattery-0	$(cat "$d/capacity")%; $(printf '%s' "$s" | tr '[:upper:]' '[:lower:]'); present: true"
      break
    done
  fi
  printf '%s\n' "$b" | awk '
    /Now drawing from/ { ac = ($0 ~ /AC Power/) }
    /[0-9]+%;/ { p = $0; sub(/%;.*/, "", p); sub(/.*[^0-9]/, "", p); st = $0; sub(/.*%; */, "", st); sub(/;.*/, "", st); have = 1 }
    END { if (!have) print "null"; else printf "{\"pct\":%d,\"charging\":%s,\"state\":\"%s\",\"onAC\":%s}\n", p, (st == "charging" || st == "charged" || st == "finishing charge" ? "true" : "false"), st, (ac ? "true" : "false") }'
}

# [{name, cpu, memMB}], or {"unavailable": reason}-less empty list when there is no docker: the caller says why.
syswatch_containers() {
  local out
  if [ -z "${DEPLOYS_SYSWATCH_FIXTURE:-}" ] && ! command -v docker >/dev/null 2>&1; then return 3; fi
  if [ -n "${DEPLOYS_SYSWATCH_FIXTURE:-}" ]; then out="$(cat "$DEPLOYS_SYSWATCH_FIXTURE/docker" 2>/dev/null)" || return 3
  else out="$(with_timeout 20 docker stats --no-stream --format '{{.Name}}	{{.CPUPerc}}	{{.MemUsage}}' 2>/dev/null)" || return 3; fi
  printf '%s\n' "$out" | awk -F '\t' 'NF >= 3 {
      m = $3; sub(/ \/.*/, "", m); v = m + 0
      if (m ~ /GiB/) v = v * 1024; else if (m ~ /KiB/) v = v / 1024; else if (m ~ /B$/ && m !~ /MiB/) v = v / 1048576
      c = $2; sub(/%/, "", c)
      printf "{\"name\":\"%s\",\"cpu\":%s,\"memMB\":%d}\n", $1, (c == "" ? 0 : c + 0), v }' | jq -sc .
}

# The biggest folders of the kinds above under the roots: [{path, kind, mb}], biggest first.
syswatch_folders() {  # syswatch_folders <min MB> <top> <root>...
  local min="$1" top="$2" r f k args=() lines=""
  shift 2
  for k in $SYSWATCH_KINDS; do
    [ "${#args[@]}" = 0 ] || args+=(-o)
    args+=(-name "$k")
  done
  for r in ${1+"$@"}; do
    [ -d "$r" ] || continue
    # A kind folder is listed, not entered (no node_modules inside a node_modules); .git is never entered.
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      lines="$lines$(disk_kb "$f" | awk -v p="$f" '$1 != "?" { printf "%d\t%s\n", $1 / 1024, p }')
"
    done <<EOF
$(disk_find_limited 120 "$r" -maxdepth 7 \( -name .git -prune \) -o \( -type d \( "${args[@]}" \) -print -prune \) || true)
EOF
  done
  printf '%s' "$lines" | awk -F '\t' -v min="$min" 'NF == 2 && $1 >= min { n = split($2, a, "/"); printf "%s\t%s\t%s\n", $1, a[n], $2 }' \
    | sort -t "$(printf '\t')" -k1,1nr | head -n "$top" \
    | jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {mb: (.[0] | tonumber), kind: .[1], path: .[2]})'
}

x_sys_watch_main() {
  local folders=1 conts=1 top="" roots=() conf disk mem batt cont="[]" contnote="" fold="[]" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --no-folders) folders=0 ;;
      --no-containers) conts=0 ;;
      --top) [ -n "${2:-}" ] || die_usage "Usage: deploys sys-watch --top N"; top="$2"; shift
        case "$top" in ''|*[!0-9]*|0) die_usage "deploys sys-watch --top takes a number of at least 1" ;; esac ;;
      --root) [ -n "${2:-}" ] || die_usage "Usage: deploys sys-watch --root <folder>"; roots+=("$2"); shift ;;
      -h|--help) echo "Usage: deploys sys-watch [--json] [--no-folders] [--no-containers] [--top N] [--root <folder>]"; return 0 ;;
      *) die_usage "Usage: deploys sys-watch [--json] [--no-folders] [--no-containers] [--top N] [--root <folder>]" ;;
    esac
    shift
  done
  command -v jq >/dev/null 2>&1 || die "sys-watch needs jq."
  conf="$(syswatch_conf)"
  [ -n "$top" ] || top="$(jq -r .top <<<"$conf")"
  if [ "${#roots[@]}" = 0 ]; then
    if [ -n "${DEPLOYS_SYSWATCH_ROOTS:-}" ]; then
      local IFS=:; read -r -a roots <<<"$DEPLOYS_SYSWATCH_ROOTS"; unset IFS
    else
      local r; while IFS= read -r r; do roots+=("$r"); done < <(jq -r '.roots[]' <<<"$conf")
    fi
  fi
  local i tilde='~'
  for i in "${!roots[@]}"; do
    case "${roots[i]}" in
      "$tilde") roots[i]="$HOME" ;;
      "$tilde"/*) roots[i]="$HOME/${roots[i]#"$tilde"/}" ;;
    esac
  done

  disk="$(syswatch_disk)"; [ -n "$disk" ] || disk=null
  mem="$(syswatch_memory)"; [ -n "$mem" ] || mem=null
  batt="$(syswatch_battery)"; [ -n "$batt" ] || batt=null
  if [ "$conts" = 1 ]; then
    if cont="$(syswatch_containers)" && [ -n "$cont" ]; then :; else cont="[]"; contnote="no docker or OrbStack answered"; fi
  fi
  [ "$folders" = 0 ] || fold="$(syswatch_folders "$(jq -r .folderMinMB <<<"$conf")" "$top" ${roots[@]+"${roots[@]}"})"
  [ -n "$fold" ] || fold="[]"

  out="$(jq -nc --argjson c "$conf" --argjson disk "$disk" --argjson mem "$mem" --argjson batt "$batt" --argjson cont "$cont" --argjson fold "$fold" --arg note "$contnote" \
    --argjson wantC "$conts" --argjson wantF "$folders" --argjson roots "$(printf '%s\n' ${roots[@]+"${roots[@]}"} | jq -Rsc 'split("\n") | map(select(. != ""))')" '
    def sug: [
      (if $disk != null and ($disk.pct >= $c.diskWarnPct or $disk.freeMB < $c.diskMinFreeGB * 1024)
        then {kind:"disk", text:"The disk is \($disk.pct) % full (\($disk.freeMB / 1024 | floor) GB free). See the folders listed here, and `deploys disk` for what else takes room."} else empty end),
      ($fold[:5][] | {kind:"folder", path:.path, text:"\(.kind) in \(.path) takes \(.mb) MB. It can be made again (npm install, the next build). To remove it yourself: rm -rf -- \(.path | @sh)"}),
      (if $mem != null and $mem.swapUsedMB >= $c.swapWarnMB
        then {kind:"swap", text:"Swap is \($mem.swapUsedMB) MB in use. Close what you do not need; `deploys perf status` shows the biggest users."} else empty end),
      (if ($cont | length) > 0 and ($mem != null and $mem.usedPct >= 85 or $disk != null and $disk.pct >= $c.diskWarnPct)
        then {kind:"containers", text:"\($cont | length) containers run (\($cont | map(.memMB) | add) MB). Stop the ones you do not use: docker stop <name>"} else empty end),
      (if $batt != null and ($batt.onAC | not) and $batt.pct <= $c.batteryWarnPct
        then {kind:"battery", text:"The battery is at \($batt.pct) % and not charging. Plug in before a long run."} else empty end)
    ];
    ( [ (if $disk != null then (if $disk.pct >= $c.diskCritPct then 2 elif ($disk.pct >= $c.diskWarnPct or $disk.freeMB < $c.diskMinFreeGB * 1024) then 1 else 0 end) else 0 end),
        (if $mem != null then (if $mem.swapUsedMB >= $c.swapWarnMB * 2 then 2 elif $mem.swapUsedMB >= $c.swapWarnMB then 1 else 0 end) else 0 end),
        (if $batt != null and ($batt.onAC | not) then (if $batt.pct <= 10 then 2 elif $batt.pct <= $c.batteryWarnPct then 1 else 0 end) else 0 end) ] | max ) as $lvl
    | {status:(["ok","warn","crit"][$lvl]), disk:$disk, memory:$mem, battery:$batt,
       containers:(if $wantC == 1 then {list:$cont, note:(if $note == "" then null else $note end)} else null end),
       folders:(if $wantF == 1 then {roots:$roots, list:$fold} else null end),
       suggestions:sug, deletes:false}')"

  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '
    def gb: (. / 1024 * 10 | floor) / 10;
    "Computer: \(.status | ascii_upcase)",
    (if .disk then "  Disk     \(.disk.pct) % used, \(.disk.freeMB | gb) GB free of \(.disk.totalMB | gb) GB" else "  Disk     not readable" end),
    (if .memory then "  Memory   \(.memory.availableMB | gb) GB available of \(.memory.totalMB | gb) GB; swap \(.memory.swapUsedMB) MB used of \(.memory.swapTotalMB) MB" else "  Memory   not readable" end),
    (if .battery then "  Battery  \(.battery.pct) %, \(.battery.state)\(if .battery.onAC then " (on power)" else "" end)" else "  Battery  none" end),
    (if .containers then
       (if (.containers.list | length) > 0 then "  Containers running: \(.containers.list | length)", (.containers.list[] | "    \(.name)  \(.cpu) % CPU  \(.memMB) MB")
        else "  Containers none running\(if .containers.note then " (" + .containers.note + ")" else "" end)" end) else empty end),
    (if .folders then
       (if (.folders.list | length) > 0 then "  Biggest node_modules and build caches:", (.folders.list[] | "    \(.mb) MB  \(.path)")
        else "  No node_modules or build cache folder over the limit under: \(.folders.roots | join(", "))" end) else empty end),
    "",
    (if (.suggestions | length) > 0 then "Suggestions (nothing is deleted or stopped for you):", (.suggestions[] | "  - " + .text)
     else "Nothing to clean up." end),
    "As JSON: deploys sys-watch --json"' <<<"$out"
}
