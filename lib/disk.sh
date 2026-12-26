# shellcheck shell=bash
# lib/disk.sh — `deploys disk`: where the Mac's disk space goes, and freeing what comes back by itself.
#
#   deploys disk [--refresh] [--json]          a report per category (cached for 6 hours; --refresh measures again)
#   deploys disk free [--yes] [--json]         what can go; without --yes nothing is deleted (--dry-run, --top <n>)
#   deploys disk clear <category> [--yes]      one category left to you: docker, caches, pip, bun, trash
#   deploys disk clear dedupe [--yes]          identical files in node_modules and worktrees become APFS clones: lib/diskdedupe.sh
#   deploys disk clear hf-old|media-caches|dev-caches|android-avds   old Hugging Face revisions, media and build tool caches, Android virtual devices: lib/diskapps.sh
#   deploys disk clear installers|app-leftovers|mail-downloads|ios-leftovers|xcode-archives|ios-backups|logs|ai-models
#                                              installers, data of removed apps, Mail, iOS, logs, AI models: lib/diskjunk.sh
#   deploys disk clear derived-data [--yes]    DerivedData by project; --yes takes those of removed projects: lib/diskextra.sh
#   deploys disk clear compress [--yes]        transparent APFS compression of projects idle for 30 days: lib/diskcompress.sh
#   deploys disk clear archive-projects [--yes] | disk restore [<name>]   idle, fully pushed checkouts: lib/diskarchive.sh
#   deploys disk clear repo-copies|app-copies [--yes]   extra clones of a repo, folders of old app copies: lib/diskcopies.sh
#   deploys disk map [--refresh] [--json]      where all the space goes: every folder of 0.5 GB and more, with its kind; dupes: lib/diskdupes.sh
#   deploys disk idle [--days 14] [--json] | disk idle apply <folder> [--yes]   idle project folders, rated, with a plan: lib/diskidle.sh
#   deploys disk auto-all [on|off]             the perf agent also clears old Claude things, daily
#   deploys disk transcript-days [<n>]         after how many days Claude Code transcripts go (default 30)
#   deploys disk history [--json]              the free space once an hour (90 days), GB/day over 7 days, days until full
#   deploys disk schedule on|off|status [--min-free 100] [--yes]   the perf agent runs `disk free --yes` when less is free
#
# Measuring: every category at once in the background, each `du` with a time limit (DEPLOYS_DISK_TIMEOUT, 120 s), at
# the lowest priority. A category that runs out of time is marked timedOut; it counts the folders du finished (du
# prints a folder's sum only at its end, so a category of one folder counts 0) or keeps the last full count.
#
# `disk free --yes` only touches what comes back on the next build or install:
#   deploys clean --yes --docker (build folders of old worktrees, Docker's build cache older than 3 days, dangling
#   images), npm cache clean --force, pnpm store prune, yarn cache clean, brew cleanup -s, Xcode DerivedData older
#   than 7 days (not while Xcode runs), xcrun simctl delete unavailable and test devices, entries in this user's TMPDIR older than
#   3 days that no running process uses (lsof), node_modules/.next/.turbo/__pycache__/target/.build of projects under the clean
#   roots unchanged for 14 days, merged unchanged worktrees, Claude Code transcripts older than cleanupPeriodDays (30).
# Never, only shown: the Trash, Docker volumes and containers, newer Claude Code transcripts and memory, the Claude
# app's own folders, ~/.cache (huggingface never; folders you list in "scratchDirs" go after transcriptDays), bun and pip
# caches, /Applications and /Library.
#
# disk.json in the config folder (optional): {"auto":true,"minFreeGB":100,"everyHours":6,"scratchDirs":["~/.cache/x-*"]}
# Sourced by deploys; uses die, journal_add, CONFIG_DIR and, when there, clean_main, clean_docker, perf_notify.

DISK_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/disk"

disk_cfg() {  # disk_cfg <jq path>: a value of disk.json, empty without one
  [ -f "$CONFIG_DIR/disk.json" ] || return 0
  jq -r "$1 // empty" "$CONFIG_DIR/disk.json" 2>/dev/null || true
}
disk_now() { if [ -n "${DEPLOYS_DISK_NOW:-}" ]; then echo "$DEPLOYS_DISK_NOW"; else date +%s; fi; }
disk_free_kb() { if [ -n "${DEPLOYS_DISK_FREE_KB:-}" ]; then echo "$DEPLOYS_DISK_FREE_KB"; else df -k "$HOME" 2>/dev/null | awk 'NR==2{print $4+0}'; fi; }
disk_gb() { if [ "${1:-0}" = "?" ]; then printf '?'; else awk -v k="${1:-0}" 'BEGIN{printf "%.1f", k/1048576}'; fi; }  # "?": unknown
# The delete lists are one path per line: a name with a newline would fall apart into two other paths.
disk_one_line() { case "$1" in *$'\n'*) return 1 ;; *) return 0 ;; esac; }

# What each category is, for the text output (the app has its own texts per id) and the rule that decides it.
#   auto: `disk free --yes` frees it   manual: you decide (a hint says how)   never: left alone, only shown
DISK_CATS="worktrees:auto docker:auto npm:auto pnpm:auto yarn:auto brew:auto xcode:auto simulators:auto tmp:auto bun:manual pip:manual caches:manual trash:manual claude-projects:manual claude-app:never huggingface:never dotcache:manual applications:never library:never snapshots:never"
disk_label() {
  case "$1" in
    worktrees) echo "Build folders in old worktrees" ;; docker) echo "Docker" ;; npm) echo "npm cache" ;;
    pnpm) echo "pnpm store" ;; yarn) echo "Yarn cache" ;; brew) echo "Homebrew cache" ;; bun) echo "bun cache" ;;
    pip) echo "pip cache" ;; xcode) echo "Xcode DerivedData" ;; simulators) echo "iOS simulators" ;;
    caches) echo "Library/Caches (the rest)" ;; trash) echo "Trash" ;; claude-projects) echo "Claude Code transcripts" ;;
    claude-app) echo "Claude app folders" ;; huggingface) echo "Hugging Face models" ;;
    tmp) echo "Temporary files (TMPDIR)" ;; dotcache) echo ".cache (the rest)" ;; applications) echo "/Applications" ;; library) echo "/Library" ;; snapshots) echo "Local APFS snapshots" ;; *) echo "$1" ;;
  esac
}
disk_hint() {
  case "$1" in
    bun) echo "bun pm cache rm" ;; pip) echo "pip cache purge" ;; caches) echo "app caches; quit the app and delete its folder if you must" ;;
    trash) echo "empty it in Finder" ;; claude-projects) echo "transcripts older than $(disk_transcript_days) days go with the button (cleanupPeriodDays in ~/.claude/settings.json sets the days); memory stays" ;;
    claude-app) echo "the Claude app's own state; delete old sessions in the app to free their folders" ;; huggingface) echo "downloaded models (Whisper); they would be downloaded again" ;;
    docker) echo "build cache and dangling images go; volumes and containers stay" ;; xcode) echo "folders older than 7 days" ;;
    simulators) echo "only simulators of runtimes that are gone" ;;
    tmp) echo "entries older than 3 days that no process uses" ;; dotcache) echo "other tools' caches; delete one you no longer use" ;;
    applications|library) echo "apps and system files; only shown" ;;
    snapshots) echo "macOS keeps them (updates, Time Machine); installing or cancelling the pending macOS update frees an update snapshot. Size unknown without admin" ;; *) echo "" ;;
  esac
}

# The paths of a category, one per line (only those that exist).
disk_paths() {
  local p h="$HOME"
  case "$1" in
    claude-app) disk_find "$h/Library/Application Support/Claude" -maxdepth 3 -type d \( -name scratch-workspaces -o -name vm_bundles \) -prune -print || true; return 0 ;;
    tmp) p="$(disk_tmpdir)"; [ -z "$p" ] || echo "$p"; return 0 ;;
  esac
  case "$1" in
    npm) printf '%s\n' "$h/.npm" ;; pnpm) printf '%s\n' "$h/Library/pnpm/store" "$h/Library/Caches/pnpm" ;;
    yarn) printf '%s\n' "$h/Library/Caches/Yarn" "$h/.yarn/berry/cache" ;; bun) printf '%s\n' "$h/.bun/install/cache" ;;
    pip) printf '%s\n' "$h/Library/Caches/pip" "$h/.cache/pip" ;; brew) printf '%s\n' "$h/Library/Caches/Homebrew" ;;
    xcode) printf '%s\n' "$h/Library/Developer/Xcode/DerivedData" ;; simulators) printf '%s\n' "$h/Library/Developer/CoreSimulator/Devices" ;;
    caches) printf '%s\n' "$h/Library/Caches" ;; trash) printf '%s\n' "$h/.Trash" ;; claude-projects) printf '%s\n' "$h/.claude/projects" ;;
    huggingface) printf '%s\n' "$h/.cache/huggingface" ;; dotcache) printf '%s\n' "$h/.cache" ;;
    applications) printf '%s\n' "${DEPLOYS_DISK_APPS:-/Applications}" ;; library) printf '%s\n' "${DEPLOYS_DISK_LIBRARY:-/Library}" ;;
  esac | while IFS= read -r p; do [ -e "$p" ] && printf '%s\n' "$p"; done
  return 0
}

# The folders inside a category that other categories count already: measured with it and subtracted, so the
# remainder is right on its own (and a restored remainder is never subtracted twice).
disk_overlap() {
  local p
  case "$1" in
    caches) for p in Yarn pip Homebrew pnpm; do [ -d "$HOME/Library/Caches/$p" ] && printf '%s\n' "$HOME/Library/Caches/$p"; done ;;
    dotcache) for p in huggingface pip; do [ -d "$HOME/.cache/$p" ] && printf '%s\n' "$HOME/.cache/$p"; done ;;
  esac
  return 0
}

declare -F disk_find_limited >/dev/null || . "${BASH_SOURCE[0]%/*}/diskbound.sh"   # disk_find, disk_kb, disk_lsof, disk_detach ...

disk_tmpdir() { local t="${TMPDIR:-}"; [ -n "$t" ] && [ -d "$t" ] || t=""; printf '%s' "${t%/}"; }

# The entries directly in this user's TMPDIR that are older than 3 days, have nothing inside changed in that time,
# and no running process has open or as its folder (lsof). Not Apple's own (com.apple.*). One per line.
disk_tmp_old() {
  local t e used
  t="$(disk_tmpdir)"; [ -n "$t" ] || return 0
  case "$t" in /?*/?*) ;; *) return 0 ;; esac
  # No list of open files, no deletion: without lsof every entry would look unused.
  used="$(disk_lsof -nP -u "$(id -u)" -Fn)" || { echo "lsof failed: temporary files left alone." >&2; return 1; }
  # The folder is matched as plain text (a path with [ * # would break a pattern and make every entry look unused).
  # lsof writes some characters escaped (\t, \x..): a folder with a backslash or a control character is left alone.
  case "$t" in *\\*|*[[:cntrl:]]*) echo "TMPDIR has a backslash or control character: temporary files left alone." >&2; return 1 ;; esac
  used="$(printf '%s\n' "$used" | DISK_P="n$t/" awk 'BEGIN { p = ENVIRON["DISK_P"] } index($0, p) == 1 { r = substr($0, length(p) + 1); sub(/\/.*/, "", r); if (r != "") print r }' | sort -u)"
  { disk_find "$t" -mindepth 1 -maxdepth 1 -mtime +3 -user "$(id -u)" ! -name 'com.apple.*' ! -type s ! -type l ! -name $'*\n*' || true; } | while IFS= read -r e; do
    disk_recent 3 "$e" && continue
    grep -qxF "$(basename "$e")" <<<"$used" && continue
    printf '%s\n' "$e"
  done
}

# "1.2GB" / "512.3MB" / "0B" (docker system df) -> kb
disk_unit_kb() {
  echo "$1" | LC_ALL=C awk '{ v=$1; sub(/ .*/, "", v); n=v+0; u=v; gsub(/[0-9.]/, "", u); u=toupper(u)
    m=1/1024; if (u=="KB") m=1; else if (u=="MB") m=1024; else if (u=="GB") m=1048576; else if (u=="TB") m=1073741824
    printf "%d\n", n*m }'
}

# One category as a JSON line into <dir>/<id>.json.
disk_measure_one() {  # disk_measure_one <id> <seconds> <dir>
  set +e  # a background job: a failing du or jq must not end it before it writes its line
  local id="$1" t="$2" dir="$3" kb=0 to=0 r paths=() p parts='[]' d line typ sz rec
  case "$id" in
    worktrees)
      if declare -F clean_main >/dev/null && [ -n "$(clean_cfg '.roots[]?' 2>/dev/null)" ]; then
        kb="$( (json=1 clean_main --json 2>/dev/null) | jq -r '"\(.totalKB // 0) \(if any(.items[]?; .sizeUnknown) then 1 else 0 end)"' 2>/dev/null)"; kb="${kb:-0 0}"; to="${kb#* }"; kb="${kb% *}"
      fi ;;
    snapshots)
      command -v tmutil >/dev/null 2>&1 && parts="$(perl -e 'alarm shift; exec @ARGV' 20 tmutil listlocalsnapshots / 2>/dev/null | grep '^com\.apple\.' | jq -Rsc 'split("\n") | map(select(length > 0) | {name:., kb:0})')"
      [ -n "$parts" ] || parts='[]' ;;
    docker)
      d="${DEPLOYS_DOCKER_BIN:-docker}"
      if command -v "$d" >/dev/null 2>&1 && disk_limit 15 "$d" info >/dev/null 2>&1; then
        parts="$(disk_limit "$t" "$d" system df --format '{{json .}}' 2>/dev/null | while IFS= read -r line; do
          typ="$(jq -r '.Type // empty' <<<"$line" 2>/dev/null)"; [ -n "$typ" ] || continue
          sz="$(disk_unit_kb "$(jq -r '.Size // "0B"' <<<"$line")")"; rec="$(disk_unit_kb "$(jq -r '.Reclaimable // "0B"' <<<"$line")")"
          jq -nc --arg n "$typ" --argjson kb "$sz" --argjson r "$rec" '{name:$n, kb:$kb, reclaimableKB:$r}'
        done | jq -sc '.')"
        [ -n "$parts" ] || parts='[]'
        kb="$(jq '[.[].kb] | add // 0' <<<"$parts")"
      fi ;;
    *)
      while IFS= read -r p; do [ -n "$p" ] && paths+=("$p"); done < <(disk_paths "$id")
      if [ ${#paths[@]} -gt 0 ]; then r="$(disk_du "$t" "${paths[@]}")"; kb="${r% *}"; to="${r#* }"; fi
      local ov=() o
      while IFS= read -r p; do [ -n "$p" ] && ov+=("$p"); done < <(disk_overlap "$id")
      if [ ${#ov[@]} -gt 0 ]; then
        # A remainder needs both counts whole: on a timeout of either it is unknown (0, the last full count is used).
        if [ "$to" = 0 ]; then o="$(disk_du "$t" "${ov[@]}")"; [ "${o#* }" = 0 ] || to=1; fi
        if [ "$to" = 0 ]; then kb=$(( kb - ${o% *} )); [ "$kb" -ge 0 ] || kb=0; else kb=0; fi
      fi ;;
  esac
  local old=0; [ "$id" != xcode ] || old="$(disk_xcode_old_kb)"  # here: inside this category's time limit
  jq -nc --arg id "$id" --argjson kb "${kb:-0}" --argjson to "${to:-0}" --argjson parts "$parts" --argjson old "${old:-0}" \
    --argjson paths "$(printf '%s\n' "${paths[@]+"${paths[@]}"}" | jq -Rsc --arg h "$HOME" 'split("\n") | map(select(length > 0) | if . == $h or startswith($h + "/") then "~" + .[($h | length):] else . end)')" \
    '{id:$id, kb:$kb, timedOut:($to == 1), paths:$paths, parts:$parts} + (if $id == "xcode" then {oldKB:$old} else {} end)' > "$dir/$id.json.tmp" && mv -f "$dir/$id.json.tmp" "$dir/$id.json"
}

# Measures every category at once; writes and prints the report.
# The "time" of a cached JSON file; 0 when it is missing, empty or broken (then it is measured again).
disk_json_time() {  # disk_json_time <file>
  local t; t="$(jq -r '.time // 0 | floor' "$1" 2>/dev/null)" || t=0
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  echo "$t"
}
# A process and everything it started (du runs a level below the job).
# lib/locking.sh has the faster version (one reading of the process table); this is for a lib sourced alone.
declare -F proc_descendants >/dev/null || proc_descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do proc_descendants "$c"; echo "$c"; done; }
disk_kill_tree() {  # disk_kill_tree <pid>
  local c
  for c in $(proc_descendants "$1") "$1"; do kill "$c" 2>/dev/null || true; done
}
disk_measure() (  # its own shell: the traps end the du jobs and remove the temp folder on Ctrl-C
  local t="${DEPLOYS_DISK_TIMEOUT:-120}" tmp c id pids="" left start now
  tmp="$(mktemp -d)"
  trap 'for c in $pids; do disk_kill_tree "${c#*:}"; done; rm -rf "$tmp"' EXIT
  trap 'exit 130' INT TERM HUP
  for c in $DISK_CATS; do
    id="${c%%:*}"
    disk_measure_one "$id" "$t" "$tmp" </dev/null >/dev/null 2>&1 &
    pids="$pids $id:$!"
  done
  start="$(date +%s)"
  while :; do
    left=0; for c in $pids; do [ -f "$tmp/${c%%:*}.json" ] || left=1; done
    [ "$left" = 1 ] || break
    now="$(date +%s)"; [ $(( now - start )) -le $(( t + 5 )) ] || break
    sleep 1
  done
  for c in $pids; do
    id="${c%%:*}"
    [ -f "$tmp/$id.json" ] && continue
    disk_kill_tree "${c#*:}"
    jq -nc --arg id "$id" '{id:$id, kb:0, timedOut:true, paths:[], parts:[]}' > "$tmp/$id.json"
  done
  wait 2>/dev/null
  local cats="" act
  for c in $DISK_CATS; do
    id="${c%%:*}"; act="${c#*:}"
    cats="$cats$(jq -c --arg a "$act" --arg l "$(disk_label "$id")" --arg h "$(disk_hint "$id")" '. + {action:$a, label:$l, hint:$h}' "$tmp/$id.json")
"
  done
  rm -rf "$tmp"; pids=""
  local df_line; df_line="$(df -k "$HOME" 2>/dev/null | awk 'NR==2{print $2+0, $3+0, $4+0}')"
  mkdir -p "$DISK_DIR"
  # A category that ran out of time keeps the number of the last report that had one (marked stale).
  local prev='{}'; [ ! -f "$DISK_DIR/report.json" ] || prev="$(jq -c '[.categories[]? | select((.timedOut | not) or .stale) | {key:.id, value:.kb}] | from_entries' "$DISK_DIR/report.json" 2>/dev/null || echo '{}')"
  printf '%s' "$cats" | jq -sc --argjson time "$(disk_now)" --arg df "$df_line" --argjson prev "$prev" '
    map(if .timedOut and ($prev[.id] != null) then .kb = $prev[.id] | .stale = true else . end) |
    map(.freeableKB = (if .action != "auto" then 0
      elif .id == "docker" then ([.parts[] | select(.name == "Build Cache" or .name == "Images") | .reclaimableKB] | add // 0)
      elif .id == "xcode" then (.oldKB // 0) elif .id == "simulators" or .id == "tmp" then 0 else .kb end)) |
    ($df | split(" ") | map(tonumber? // 0)) as $d |
    {time:$time, diskKB:($d[0] // 0), usedKB:($d[1] // 0), freeKB:($d[2] // 0), measuredKB:(map(.kb) | add // 0),
     autoKB:(map(.freeableKB) | add // 0), categories:.} |
    .unassignedKB = ([.usedKB - .measuredKB, 0] | max)' > "$DISK_DIR/report.json.$$" \
    && mv -f "$DISK_DIR/report.json.$$" "$DISK_DIR/report.json"
  cat "$DISK_DIR/report.json"
)

# The report: from the cache when it is younger than 6 hours (or --refresh), else measured now.
disk_report() {  # disk_report [refresh 0|1]
  local f="$DISK_DIR/report.json" age
  if [ "${1:-0}" != 1 ] && [ -f "$f" ]; then
    local at; at="$(jq -r '.time // 0 | floor' "$f" 2>/dev/null || true)"
    [[ "$at" =~ ^[0-9]+$ ]] || at=0   # an empty or broken report is measured again
    age=$(( $(disk_now) - at ))
    if [ "$age" -lt 21600 ]; then jq -c --argjson a "$age" --argjson f "$(disk_free_kb)" '. + {cached:true, ageSec:$a, freeKB:$f}' "$f"; return 0; fi
  fi
  mkdir -p "$DISK_DIR"; echo "$$" > "$DISK_DIR/report.pid"   # the perf agent starts no second scan meanwhile
  local rc=0; disk_measure | jq -c '. + {cached:false, ageSec:0}' || rc=$?
  rm -f "$DISK_DIR/report.pid"; return "$rc"
}

disk_print() {  # the text report from JSON on stdin
  jq -r '
    def gb: . / 1048576 * 10 | round / 10 | tostring + " GB";
    "Disk: \(.usedKB | gb) used, \(.freeKB | gb) free of \(.diskKB | gb)" + (if .cached then "  (measured \(.ageSec / 60 | floor) min ago; --refresh measures again)" else "" end),
    "",
    (.categories | sort_by(-.kb)[] | (.timedOut and (.stale | not) and .kb == 0) as $u |
      "  \(if $u then "unknown" else (.kb | gb) end | (" " * (9 - length)) + .)  \({auto:"frees  ",manual:"by you ",never:"stays  "}[.action])  \(.label)\(if .stale then " (time ran out: the last full count)" elif $u then " (time ran out)" elif .timedOut then " (time ran out: at least this)" else "" end)\(if .hint != "" then "  – " + .hint else "" end)"),
    "",
    (if .unassignedKB > .usedKB / 10 then "Not assigned: \(.unassignedKB | gb) (other users, system data, snapshots, folders not measured here)" else empty end),
    (.categories[] | select(.id == "snapshots" and (.parts | length) > 0) | "Local snapshots: \(.parts | length) (\(.parts | map(.name) | join(", ")))"),
    "Measured: \(.measuredKB | gb). `deploys disk free` frees up to about \(.autoKB | gb) of it (only what comes back by itself)."'
}

# cleanupPeriodDays of ~/.claude/settings.json (read only): the number, "invalid" (the file cannot be read as JSON, or
# the value is no whole number of 1 or more; Claude Code then pauses its own clean-up), or nothing when it is not set.
# https://code.claude.com/docs/en/settings-reference#cleanupperioddays: default 30, minimum 1.
claude_cleanup_days() {
  [ -f "$HOME/.claude/settings.json" ] || return 0
  jq -r 'if has("cleanupPeriodDays") then (.cleanupPeriodDays | if type == "number" and . >= 1 and . == floor then . else "invalid" end) else empty end' \
    "$HOME/.claude/settings.json" 2>/dev/null || echo invalid
}

# A note for `doctor --text` when session histories are about to go sooner than meant.
disk_doctor_lines() {
  local d; d="$(claude_cleanup_days)"
  if [ "$d" = invalid ]; then echo "NOTE ~/.claude/settings.json: cleanupPeriodDays is invalid or the file cannot be read; Claude Code pauses its clean-up   -> a whole number of 1 or more (default 30)"
  elif [ -n "$d" ] && [ "$d" -lt 7 ]; then echo "NOTE Claude Code deletes session histories after $d day(s) (cleanupPeriodDays, default 30; Claude Desktop's are kept)   -> raise it in ~/.claude/settings.json"; fi
}

# Claude Code transcripts older than this many days go with the button: "transcriptDays" in disk.json
# (`deploys disk transcript-days <n>`), else cleanupPeriodDays, else 30.
disk_transcript_days() {
  local d=""
  d="$(disk_cfg .transcriptDays)"
  if [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -gt 0 ]; then echo "$d"; return 0; fi
  d="$(claude_cleanup_days)"
  if [[ "$d" =~ ^[0-9]+$ ]]; then echo "$d"; else echo 30; fi
}

# Old Claude Code transcripts: <project>/<session>.jsonl not written for that many days, and the session's own folder
# next to it. Never memory/ or anything else in a project folder.
disk_transcripts_old() {
  local root="$HOME/.claude/projects" days f
  [ -d "$root" ] || return 0
  # An invalid cleanupPeriodDays with no number of our own: delete nothing, as Claude Code does.
  [ "$(claude_cleanup_days)" != invalid ] || [[ "$(disk_cfg .transcriptDays)" =~ ^[1-9][0-9]*$ ]] || return 0
  days="$(disk_transcript_days)"
  { disk_find "$root" -mindepth 2 -maxdepth 2 -type f -name '*.jsonl' -mtime "+$days" ! -path $'*\n*' || true; } | while IFS= read -r f; do
    printf '%s\n' "$f"
    [ -d "${f%.jsonl}" ] && [ ! -L "${f%.jsonl}" ] && [ "${f%.jsonl}" != "${f%/*}/memory" ] && printf '%s\n' "${f%.jsonl}"
  done
  return 0
}

# Dependencies and build output in main checkouts under the clean roots (clean.json, two levels deep) where nothing
# changed for DEPLOYS_DEPS_DAYS (14) days: node_modules, .next, .turbo, .nuxt, .output (next to package.json),
# .svelte-kit, .angular, .parcel-cache, __pycache__, target (next to Cargo.toml), .build
# (next to Package.swift), only when git ignores them and tracks nothing in them; install or build brings them back.
disk_deps_old() {
  declare -F clean_cfg >/dev/null && declare -F clean_recent >/dev/null || return 0
  local days="${DEPLOYS_DEPS_DAYS:-14}" r repo cwds="" procs
  # A dev server may run from a project nobody has edited for weeks: its dependencies stay.
  ! declare -F disk_wt_cwds >/dev/null || cwds="$(disk_wt_cwds)" || return 0
  procs="$(ps -axwwo args= 2>/dev/null)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"
    [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] || continue
      case "$repo" in */.claude/worktrees/*) continue ;; esac
      clean_recent "$repo" "$days" && continue
      local rp; rp="$(cd "$repo" && pwd -P)"
      ! declare -F disk_wt_used >/dev/null || ! disk_wt_used "$cwds" "$rp" || continue
      ! grep -qF -e "$repo/" -e "$rp/" <<<"$procs" || continue
      # Up to four levels down (monorepos: apps/web/node_modules), never into .git or .claude (worktrees).
      { disk_find "$repo" -maxdepth 4 \( -name .git -o -name .claude \) -prune -o -type d \( -name node_modules -o -name .next -o -name .turbo -o -name .nuxt -o -name .output -exec sh -c '[ -f "${1%/*}/package.json" ]' _ {} \; -o -name .svelte-kit -o -name .angular -o -name .parcel-cache -o -name __pycache__ -o -name target -exec sh -c '[ -f "${1%/*}/Cargo.toml" ]' _ {} \; -o -name .build -exec sh -c '[ -f "${1%/*}/Package.swift" ]' _ {} \; \) -prune ! -path $'*\n*' -print || true; } |
        while IFS= read -r d; do
          [ ! -L "$d" ] || continue
          # A checkout inside one of the framework folders (a publish repo in .output) is someone's work: it stays.
          case "${d##*/}" in .nuxt|.output|.svelte-kit|.angular|.parcel-cache) ! disk_found "$d" -name .git || continue ;; esac
          # A repo nested in this one is judged on its own (clean_recent above): its folders are not this repo's.
          [ "$(git -C "${d%/*}" rev-parse --show-toplevel 2>/dev/null)" = "$rp" ] || continue
          git -C "$repo" check-ignore -q "${d#"$repo"/}" 2>/dev/null || continue
          [ -z "$(git -C "$repo" ls-files -- "${d#"$repo"/}" 2>/dev/null | head -n 1)" ] || continue
          printf '%s\n' "$d"
        done
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Deletes the paths of disk_deps_old (stdin), each guarded against the clean root it is in (not against /, which
# let any path through the containment check of disk_rm_guard).
disk_deps_rm() {
  local roots r e rc=0 done_
  roots="$(clean_cfg '.roots[]?' | while IFS= read -r r; do r="${r/#\~/$HOME}"; [ -d "$r" ] && (cd "$r" && pwd -P); done)"
  while IFS= read -r e; do
    [ -n "$e" ] || continue; done_=""
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      if disk_rm_guard "$e" "$r"; then printf '%s\n' "$e" | disk_rm_list "$r" || rc=1; done_=1; break; fi
    done <<<"$roots"
    [ -n "$done_" ] || { echo "kept, not inside a clean root: $e"; rc=1; }
  done
  return "$rc"
}

# Deploy Center's own leftovers, and Node's compile cache. Prints one path per line.
#   own-temp: deploys-prs.* temp folders older than 6 hours (a run that was stopped leaves its worktree behind)
#   node-cache: entries of Node's compile cache in TMPDIR not used for a day (Node writes them again)
#   scan-mirrors: the scan's repository copies not fetched for 14 days and not locked (the scan clones them again)
disk_own_what() {  # disk_own_what <id> <count>
  if [ "$1" = own-temp ]; then echo "temp folders Deploy Center left behind ($2)"
  elif [ "$1" = node-cache ]; then echo "Node compile cache entries unused for a day"
  else echo "scan copies of repositories not fetched for 14 days ($2; cloned again when needed)"; fi
}
disk_own_list() {
  local t="${TMPDIR:-/tmp}"; t="${t%/}"
  case "$1" in
    own-temp) disk_find "$t" -mindepth 1 -maxdepth 1 -type d -name 'deploys-prs.*' -mmin +360 ! -name $'*\n*' ;;
    node-cache) [ -d "$t/node-compile-cache" ] && disk_find "$t/node-compile-cache" -mindepth 1 -maxdepth 1 -mtime +1 ! -type l ! -name $'*\n*' ;;
    scan-mirrors)
      local sd="${SCAN_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/scan}" d
      for d in "$sd"/repos/*/; do
        d="${d%/}"; [ -d "$d/.git" ] && disk_one_line "$d" || continue
        [ ! -d "${CONFIG_DIR:-$HOME/.config/deploys}/locks/repo-${d##*/}" ] || continue
        ! declare -F disk_gitshare_lent >/dev/null || ! disk_gitshare_lent "$d" || continue   # a check clone borrows from it
        local ref="$d/.git/FETCH_HEAD"; [ -f "$ref" ] || ref="$d/.git/HEAD"
        disk_recent 14 "$ref" && continue
        printf '%s\n' "$d"
      done ;;
  esac
  return 0
}

# The steps of `disk free`: "<id>\t<estimate kb>\t<what>" for each tool that is there.
disk_steps() {  # disk_steps <report json>
  local rep="$1"
  disk_k() { jq -r --arg i "$1" '[.categories[] | select(.id == $i) | .kb][0] // 0' <<<"$rep"; }
  local dk; dk="$(jq -r '[.categories[] | select(.id == "docker") | .parts[] | select(.name == "Build Cache") | .reclaimableKB][0] // 0' <<<"$rep")"
  printf 'clean\t%s\t%s\n' "$(( $(disk_k worktrees) + dk ))" "deploys clean --yes --docker --worktrees (build folders of old worktrees, merged unchanged worktrees, Docker build cache > 3 days, dangling images)"
  command -v npm >/dev/null 2>&1 && printf 'npm\t%s\t%s\n' "$(disk_k npm)" "npm cache clean --force"
  command -v pnpm >/dev/null 2>&1 && printf 'pnpm\t%s\t%s\n' "$(disk_k pnpm)" "pnpm store prune (up to)"
  command -v yarn >/dev/null 2>&1 && printf 'yarn\t%s\t%s\n' "$(disk_k yarn)" "yarn cache clean"
  command -v brew >/dev/null 2>&1 && printf 'brew\t%s\t%s\n' "$(disk_k brew)" "brew cleanup -s"
  local dd="$HOME/Library/Developer/Xcode/DerivedData" old
  if [ -d "$dd" ]; then
    old="$(disk_xcode_old)"
    [ -z "$old" ] || printf 'xcode\t%s\t%s\n' "$(printf '%s\n' "$old" | disk_sum_kb)" "Xcode DerivedData older than 7 days ($(printf '%s\n' "$old" | wc -l | tr -d ' ') folders)"
  fi
  local tmpold
  if ! tmpold="$(disk_tmp_old 2>/dev/null)"; then
    printf 'tmp\t0\t%s\n' "temporary files: lsof failed, so they are left alone"
  elif [ -n "$tmpold" ]; then printf 'tmp\t%s\t%s\n' "$(printf '%s\n' "$tmpold" | disk_sum_kb)" "temporary files older than 3 days, not in use ($(printf '%s\n' "$tmpold" | wc -l | tr -d ' ') entries)"
  fi
  local own_id own_l
  for own_id in own-temp node-cache scan-mirrors; do
    own_l="$(disk_own_list "$own_id")"
    [ -z "$own_l" ] || printf '%s\t%s\t%s\n' "$own_id" "$(printf '%s\n' "$own_l" | disk_sum_kb)" "$(disk_own_what "$own_id" "$(printf '%s\n' "$own_l" | wc -l | tr -d ' ')")"
  done
  local scr; scr="$(disk_scratch_list 2>/dev/null)"
  [ -z "$scr" ] || printf 'scratch-dirs\t%s\t%s\n' "$(printf '%s\n' "$scr" | disk_sum_kb)" "your scratch folders (scratchDirs) unused for $(disk_transcript_days) days ($(printf '%s\n' "$scr" | wc -l | tr -d ' ') folders)"
  local deps tr
  deps="$(disk_deps_old)"
  [ -z "$deps" ] || printf 'deps\t%s\t%s\n' "$(printf '%s\n' "$deps" | disk_sum_kb)" "node_modules and build output of projects unchanged for ${DEPLOYS_DEPS_DAYS:-14} days ($(printf '%s\n' "$deps" | wc -l | tr -d ' ') folders; npm install or the next build brings them back)"
  local wts old
  old="$(disk_old_worktrees | grep '^go-' || true)"
  [ -z "$old" ] || printf 'worktrees-old	%s	%s
' "$(printf '%s
' "$old" | cut -f3 | disk_sum_kb)" "Claude worktrees unused for $(disk_transcript_days) days and not held by an open session ($(printf '%s
' "$old" | grep -c '^go-clean' | tr -d ' ') clean, $(printf '%s
' "$old" | grep -c '^go-dirty' | tr -d ' ') with changes backed up first; branches stay)"
  wts="$(disk_done_worktrees)"
  [ -z "$wts" ] || printf 'worktrees-done\t%s\t%s\n' "$(printf '%s\n' "$wts" | cut -f1 | disk_sum_kb)" "finished Claude worktrees: PR merged on GitHub, no changes, not in use ($(printf '%s\n' "$wts" | wc -l | tr -d ' ') folders; branches stay)"
  tr="$(disk_transcripts_old)"
  [ -z "$tr" ] || printf 'transcripts\t%s\t%s\n' "$(printf '%s\n' "$tr" | disk_sum_kb)" "Claude Code transcripts older than $(disk_transcript_days) days ($(printf '%s\n' "$tr" | grep -c '\.jsonl$' | tr -d ' ') sessions; packed into disk/backup/transcripts first and kept 7 days, then they can no longer be resumed)"
  command -v xcrun >/dev/null 2>&1 && printf 'simulators\t%s\t%s\n' "$(disk_sim_test_kb)" "xcrun simctl delete unavailable; test devices in XCTestDevices (not while Xcode or xcodebuild runs)"
  ! declare -F disk_wtdeps_step >/dev/null || disk_wtdeps_step  # lib/diskapps.sh
  return 0
}

disk_run_step() {  # disk_run_step <id>
  case "$1" in
    clean)
      if declare -F clean_main >/dev/null && [ -n "$(clean_cfg '.roots[]?' 2>/dev/null)" ]; then (json=0 clean_main --yes --docker --worktrees)
      elif declare -F clean_docker >/dev/null; then clean_docker; fi ;;
    npm) npm cache clean --force ;;
    pnpm) pnpm store prune ;;
    yarn)  # only the global cache, from the home folder: a project's own cache (Zero-Installs, in git) stays
      (cd "$HOME" || exit 1
       case "$(yarn --version 2>/dev/null)" in
         0.*|1.*) yarn cache clean ;;
         *) # Yarn 2+: the global cache is a plain folder of downloaded archives (enableGlobalCache); `cache clean
            # --mirror` leaves it when mirrorCwd is unset. A project's own .yarn/cache is never touched.
            d="${YARN_GLOBAL_FOLDER:-$HOME/.yarn/berry}/cache"
            [ -d "$d" ] && [ ! -L "$d" ] || exit 0
            # The real path (no .., no linked parent) must be inside the home folder, not a project's .yarn/cache and
            # not inside a git work tree (tracked archives, Zero-Installs).
            local real hreal; real="$(cd "$d" 2>/dev/null && pwd -P)" || exit 0; hreal="$(cd "$HOME" && pwd -P)"
            case "$real" in "$hreal"/?*) ;; *) echo "Yarn global cache outside the home folder: left alone."; exit 0 ;; esac
            case "$real" in */.yarn/cache) echo "Yarn cache looks like a project's own: left alone."; exit 0 ;; esac
            # Without git it cannot be told whether the folder is tracked: left alone. A package.json, .yarnrc.yml or
            # .git in a folder above it (up to the home folder) marks a project: left alone too.
            command -v git >/dev/null 2>&1 || { echo "No git to check the Yarn cache: left alone."; exit 0; }
            if git -C "$real" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo "Yarn cache inside a git work tree: left alone."; exit 0; fi
            local up="${real%/*}"
            while [ "${#up}" -gt "${#hreal}" ]; do
              if [ -e "$up/package.json" ] || [ -e "$up/.yarnrc.yml" ] || [ -e "$up/.git" ]; then echo "Yarn cache inside a project: left alone."; exit 0; fi
              up="${up%/*}"
            done
            rm -rf -- "$real" ;;
       esac) ;;
    brew) brew cleanup -s ;;
    xcode)
      if disk_xcode_busy || { declare -F perf_xcode_up >/dev/null && perf_xcode_up; }; then echo "Xcode or a build runs: DerivedData left alone."; return 0; fi
      local l e rc=0; l="$(disk_xcode_old)"
      if [ -n "$l" ]; then while IFS= read -r e; do rm -rf -- "$e" || rc=1; done <<<"$l"; fi
      return "$rc" ;;
    simulators) disk_sim_free ;;
    wt-deps) disk_wtdeps_run ;;
    worktrees-done)
      local l wt repo rc=0; l="$(disk_done_worktrees)"
      # Clean as git sees it, but .env and other ignored files go to the backup folder first, as for old worktrees.
      if [ -n "$l" ]; then while IFS=$'\t' read -r wt repo; do
        disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }
      done <<<"$l"; fi
      return "$rc" ;;
    worktrees-old)
      local l wt repo rc=0; l="$(disk_old_worktrees | grep '^go-' || true)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r _ _ wt repo; do disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }; done <<<"$l"; fi
      return "$rc" ;;
    worktrees-idle) disk_clear_run worktrees-idle ;;
    worktrees-merged) disk_clear_run worktrees-merged ;;
    dedupe) mkdir -p "$DISK_DIR"; disk_now > "$DISK_DIR/last-dedupe"; (json=0 disk_dedupe_main dedupe --refresh --yes) ;;
    scratch-dirs) disk_scratch_list | disk_rm_list "$HOME" ;;
    repo-copies|app-copies) mkdir -p "$DISK_DIR/backup"; disk_copies_run "$1" ;;
    installers|mail-downloads|logs) disk_junk_run "$1" ;;
    own-temp) disk_own_temp_rm ;;
    node-cache) disk_own_list node-cache | disk_rm_list "${TMPDIR:-/tmp}" ;;
    scan-mirrors) disk_own_list scan-mirrors | disk_rm_list "${SCAN_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/scan}/repos" ;;
    deps) disk_deps_old | disk_deps_rm ;;
    transcripts) disk_transcripts_retire ;;
    tmp) local old; old="$(disk_tmp_old)" || return 1
         printf '%s\n' "$old" | disk_rm_list "$(disk_tmpdir)" disk_tmp_still ;;
  esac
}

# A second automatic run ends at once while one is running (the plan below can take long on big folders, before the run
# lock further down exists). The lock of a dead process is taken over by job_lock.
disk_free_main() {
  local a auto=0 rc=0 l="$DISK_DIR/auto-run"
  for a in "$@"; do [ "$a" != --auto ] || auto=1; done
  [ "$auto" = 1 ] || { disk_free_run "$@"; return; }
  mkdir -p "$DISK_DIR"
  job_lock "$l" || { echo "disk free --auto runs already; this start is skipped." >&2; return 0; }
  disk_free_run "$@" || rc=$?
  job_unlock "$l"; return "$rc"
}
disk_free_run() {
  local yes=0 auto=0 dry=0 top=0 rep steps
  while [ $# -gt 0 ]; do case "$1" in --yes) yes=1 ;; --auto) auto=1 ;; --json) ;; --dry-run|-n) dry=1 ;;
    --top) [[ "${2:-}" =~ ^[1-9][0-9]?$ ]] || die_usage "--top takes a number from 1 to 99"; top="$2"; shift ;;
    *) die "Usage: deploys disk free [--yes] [--dry-run] [--top <n>] [--json]" ;; esac; shift; done
  [ "$dry" = 0 ] || yes=0   # --dry-run wins over --yes
  [ "$top" = 0 ] || [ "$yes" = 0 ] || die "--top only shortens the preview: leave out --yes"
  rep="$(disk_report 0)"; steps="$(disk_steps "$rep")"
  # The automatic run (perf agent) leaves transcripts, project dependencies and old worktrees alone unless "autoAll"
  # is on (`deploys disk auto-all on`); then it also retires unused worktrees next to the projects. Backed up first: worktree
  # changes and ignored files, transcripts (7 days). Not backed up: node_modules and build output (install brings them back).
  if [ "$auto" = 1 ]; then
    if [ "$(disk_cfg .autoAll)" = true ]; then
      steps="$steps"$'\n'"$(printf 'worktrees-idle\t0\t%s' "unused worktrees next to the projects (automatic)")"
      steps="$steps"$'\n'"$(printf 'worktrees-merged\t0\t%s' "worktree folders next to the projects whose PR is merged, clean and not in use (automatic)")"
      # Identical files as APFS clones, at most once a week (a full scan; nothing is deleted).
      if declare -F disk_dedupe_main >/dev/null && [ $(( $(disk_now) - $(cat "$DISK_DIR/last-dedupe" 2>/dev/null || echo 0) )) -ge 604800 ]; then
        steps="$steps"$'\n'"$(printf 'dedupe\t0\t%s' "identical files in node_modules and worktrees as APFS clones (weekly)")"
      fi
      steps="$steps"$'\n'"$(printf 'repo-copies\t0\tidle extra clones of a repo (bundle first)\napp-copies\t0\tidle folders of old app copies (to the Trash)')"
      # Old installers (to the Trash), Mail's old attachment copies and old logs (lib/diskjunk.sh).
      local j jl; for j in ${DISK_JUNK_AUTO:-}; do
        jl="$(disk_junk_list "$j")"; [ -z "$jl" ] || steps="$steps"$'\n'"$(printf '%s\t%s\t%s' "$j" "$(printf '%s\n' "$jl" | awk -F'\t' '{s+=$2} END{print s+0}')" "$(disk_junk_what "$j") (automatic)")"
      done
    else
      steps="$(printf '%s\n' "$steps" | grep -vE '^(deps|transcripts|worktrees-old|scratch-dirs)'$'\t' || true)"
    fi
  fi
  local total=""; if [ "$top" != 0 ]; then   # the biggest first; the estimate stays that of all steps
    total="$(printf '%s\n' "$steps" | awk -F'\t' '{s+=$2} END{print s+0}')"
    steps="$(printf '%s\n' "$steps" | awk 'NF' | sort -t $'\t' -k2,2nr | awk -v n="$top" 'NR<=n')"
  fi
  local keep; keep="$(jq -c '[.categories[] | select(.action != "auto") | {id, label, kb, action, hint}]' <<<"$rep")"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      printf '%s\n' "$steps" | jq -Rsc --argjson keep "$keep" --argjson f "$(disk_free_kb)" --arg total "$total" "$DISK_KB_JQ"'
        (split("\n") | map(select(length > 0) | split("\t") | {id:.[0]} + (.[1] | kbof) + {what:.[2]})) as $s |
        {deleted:false, freeKB:$f, estimateKB:(($total | tonumber?) // ($s | map(.kb) | add // 0)), steps:$s, untouched:$keep}'
    else
      echo "Would free (nothing was deleted; add --yes):"
      printf '%s\n' "$steps" | awk -F'\t' -v all="$total" "$DISK_GB_AWK"' NF { printf "  %s  %s\n", gb($2), $3; s += $2 } END { printf "  %s  in all, estimated\n", gb(all == "" ? s + 0 : all + 0) }'   # with --top: all steps
      echo "Left alone (only you decide):"
      jq -r '.[] | select(.kb > 0) | "  \(.kb / 1048576 * 10 | round / 10) GB  \(.label)\(if .hint != "" then "  – " + .hint else "" end)"' <<<"$keep"
    fi
    return 0
  fi
  mkdir -p "$DISK_DIR"; disk_log_trim
  local before after failed results out="$DISK_DIR/free.$$" pid
  before="$(disk_free_kb)"
  # A subshell owns the lock from the moment it takes it: its EXIT trap writes last-free and releases it, also when it
  # is stopped. This shell forwards a stop to it and waits, so the lock never outlives the run.
  (
    own=0 stop=0 skip=0
    trap '[ "$own" = 1 ] && { [ "$skip" = 1 ] || { disk_now > "$DISK_DIR/last-free"; [ "$auto" = 0 ] || disk_now > "$DISK_DIR/last-auto"; }; job_unlock "$DISK_DIR/lock"; }' EXIT
    # While the lock is taken a stop is only noted: between mkdir and own=1 it would leave the lock behind.
    trap 'stop=1' INT TERM HUP
    job_lock "$DISK_DIR/lock" || { echo "disk free runs already (remove $DISK_DIR/lock if it does not)." >&2; exit 3; }
    [ -z "${DEPLOYS_DISK_TEST_AFTER_LOCK:-}" ] || "$DEPLOYS_DISK_TEST_AFTER_LOCK"
    own=1
    trap 'exit 130' INT TERM HUP
    [ "$stop" = 0 ] || exit 130
    # Not due any more: the EXIT trap still releases the lock (also on a stop right now), without writing last-free.
    if [ "$auto" = 1 ] && ! disk_auto_due; then skip=1; exit 4; fi
    while IFS=$'\t' read -r id _ _; do
      [ -n "$id" ] || continue
      if disk_run_step "$id" </dev/null >> "$DISK_DIR/free.log" 2>&1; then echo "$id ok"; else echo "$id failed"; fi
    done <<<"$steps"
  ) > "$out" &
  pid=$!
  trap 'kill -TERM "$pid" 2>/dev/null' INT TERM HUP
  local rc=0; wait "$pid" || rc=$?
  # A signal interrupts wait: wait again until the subshell has really ended (and released the lock).
  while kill -0 "$pid" 2>/dev/null; do wait "$pid" || rc=$?; done
  trap - INT TERM HUP
  results="$(cat "$out" 2>/dev/null)
"; rm -f "$out"
  case "$rc" in
    3) return 1 ;;
    4) echo "disk free --auto: not needed any more (enough free, or run recently)."; return 0 ;;
    0) ;;
    *) echo "disk free was stopped." >&2; return "$rc" ;;
  esac
  failed="$(printf '%s' "$results" | grep -c ' failed$' || true)"
  after="$(disk_free_kb)"
  local freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Freed $(disk_gb "$freed") GB$([ "$auto" = 1 ] && echo " (automatic)"), $failed steps failed" 2>/dev/null || true
  if [ "$auto" = 1 ] && declare -F perf_notify >/dev/null; then
    disk_freed_notify "$freed" "$after" "$steps" "$results"
  fi
  if [ "${json:-0}" = 1 ]; then
    printf '%s' "$results" | jq -Rsc --argjson b "$before" --argjson a "$after" --argjson fd "$freed" --argjson fl "$failed" \
      '{deleted:true, freeBeforeKB:$b, freeKB:$a, freedKB:$fd, failed:$fl, steps:(split("\n") | map(select(length > 0) | split(" ") | {id:.[0], status:.[1]}))}'
  else
    printf '%s' "$results" | sed 's/^/  /'
    echo "Freed $(disk_gb "$freed") GB, $(disk_gb "$after") GB free now. Steps failed: $failed (log: $DISK_DIR/free.log)"
  fi
}

# Whether the automatic run is due: on, below minFreeGB free, and the last run at least everyHours ago.
disk_auto_due() {
  local min every
  [ "$(disk_cfg .auto)" = true ] || return 1
  min="$(disk_cfg .minFreeGB)"; [ -n "$min" ] || min=100
  every="$(disk_cfg .everyHours)"; [ -n "$every" ] || every=6
  local since; since=$(( $(disk_now) - $(cat "$DISK_DIR/last-free" 2>/dev/null || echo 0) ))
  # "autoAll": also once a day when there is room, so old Claude things never pile up.
  if [ "$(disk_cfg .autoAll)" = true ] && [ "$since" -ge 86400 ]; then return 0; fi
  [ "$(disk_free_kb)" -lt $(( min * 1048576 )) ] || return 1
  [ "$since" -ge $(( every * 3600 )) ]
}

# One run of the perf agent (every minute): every 10 minutes a look at the free space; below minFreeGB (and at most
# every everyHours) `disk free --yes --auto` in the background. Once a day a fresh report for the app, at low priority,
# and (on another tick) a fresh `disk map`, then (on a later one) the large files and apps (lib/disklarge.sh) and the idle folders (lib/diskidle.sh).
disk_tick() {
  local now last
  now="$(disk_now)"
  last="$(cat "$DISK_DIR/last-check" 2>/dev/null || echo 0)"
  [ $(( now - last )) -ge 600 ] || return 0
  mkdir -p "$DISK_DIR"; echo "$now" > "$DISK_DIR/last-check"
  ! declare -F disk_history_record >/dev/null || { disk_history_record; disk_history_warn; } || true  # lib/diskhistory.sh
  # In a test nothing real is measured: the perf suites call `perf tick` dozens of times, and each one measured the whole
  # real disk in the background (over 200 scans at once).
  [ "${DEPLOYS_TESTING:-}" != 1 ] || [ "${DEPLOYS_DISK_BG:-}" = 1 ] || return 0
  if ! job_locked "$DISK_DIR/lock" && ! job_locked "$DISK_DIR/auto-run" && disk_auto_due; then
    disk_detach "$DISK_DIR/free.log" disk free --yes --auto
    return 0
  fi
  # One scan at a time: a slow one must not get the next one on top.
  ! disk_scan_runs || return 0
  if [ $(( now - $(disk_json_time "$DISK_DIR/report.json") )) -ge 86400 ]; then
    DEPLOYS_DISK_TIMEOUT="${DEPLOYS_DISK_TICK_TIMEOUT:-2400}" disk_detach /dev/null disk --refresh
    return 0
  fi
  if disk_map_due; then disk_map_bg; return 0; fi
  if declare -F disk_large_due >/dev/null && disk_large_due; then disk_large_bg; return 0; fi  # lib/disklarge.sh: large files and apps, once a day
  ! declare -F disk_idle_due >/dev/null || ! disk_idle_due || disk_idle_bg  # lib/diskidle.sh: the list only, never a plan
  return 0
}

# The map for "Where is the space?" once a day in the background, so the window opens with figures: when the
# cached map is older than 24 hours (or missing), no scan runs and the Mac is not red (perf/status.json).
disk_map_due() {
  local lvl
  ! disk_pid_runs "$DISK_DIR/map.pid" || return 1
  lvl="$(jq -r '.level // ""' "${PERF_DIR:-$DISK_DIR/../perf}/status.json" 2>/dev/null)"
  [ "$lvl" != red ] || return 1
  [ $(( $(disk_now) - $(disk_json_time "$DISK_DIR/map.json") )) -ge 86400 ]
}
disk_map_bg() { disk_detach "$DISK_DIR/map.log" disk map --refresh; }

# `deploys disk clear <category> [--yes] [--json]`: one category the button leaves to you, on its own click.
#   docker   every unused image and the whole build cache (containers and volumes stay)
#   caches   ~/Library/Caches, except folders of apps that run and Apple's own
#   pip|bun  their download caches          trash   the Trash (for good)
DISK_CLEAR_IDS="docker caches pip bun trash worktrees-merged worktrees-idle git-repack sim-runtimes docker-volumes tm-snapshots installers app-leftovers mail-downloads ios-leftovers xcode-archives ios-backups logs ai-models repo-copies app-copies dev-caches android-avds derived-data"
disk_clear_what() {
  case "$1" in
    docker) echo "every unused Docker image and the whole build cache; containers and volumes stay" ;;
    caches) echo "app caches in ~/Library/Caches, except those of running apps, Apple's, JetBrains and Google; apps rebuild them" ;;
    pip) echo "pip cache purge" ;; bun) echo "bun pm cache rm" ;;
    trash) echo "everything in the Trash, for good" ;;
    worktrees-idle) echo "worktree folders next to your projects unused for the set days and not held by an open session; changes and .env are backed up first, branches stay" ;;
    git-repack) echo "packs the same git objects only once (git repack -A -d) in repositories whose packs repeat them; history and branches stay. Packs that APFS shares as copies count fully here, so the real gain can be smaller" ;;
    worktrees-merged) echo "worktree folders next to your projects whose PR is merged on GitHub, without changes and not in use; branches stay" ;;
  esac
}
# Names of the ~/Library/Caches folders you unticked ("cacheKeep" in disk.json): `disk clear caches` leaves them.
disk_caches_list() {  # disk_caches_list [all]: with "all" also the folders you keep
  local running names e n keep=""
  # A disk.json that cannot be read hides what you keep: then nothing goes.
  if [ -f "$CONFIG_DIR/disk.json" ] && ! jq -e . "$CONFIG_DIR/disk.json" >/dev/null 2>&1; then
    echo "disk.json cannot be read: the app caches are left alone." >&2; return 0
  fi
  [ "${1:-}" = all ] || keep="$(disk_cfg '.cacheKeep[]?')"
  running="$(lsappinfo list 2>/dev/null | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p' | sort -u)"
  # Some caches are named after the app: running programs' names count too (macOS -c cuts at 16 characters, so the paths as well).
  names="$({ ps -axco comm=; ps -axwwo comm= | sed 's#.*/##'; } 2>/dev/null | sort -u)"
  for e in "$HOME/Library/Caches"/* "$HOME/Library/Caches"/.[!.]*; do
    [ -e "$e" ] && [ ! -L "$e" ] && disk_one_line "$e" || continue
    n="${e##*/}"
    # JetBrains and Google are folders of several IDEs and apps, so no name matches a running one; JetBrains IDEs and
    # Android Studio keep their LocalHistory in them, which nothing rebuilds.
    case "$n" in com.apple.*|CloudKit|FamilyCircle|GeoServices|*Spotlight*|JetBrains|Google) continue ;; esac
    grep -qxF "$n" <<<"$running" && continue
    [ -z "$names" ] || ! grep -qixF -- "$n" <<<"$names" || continue
    [ -z "$keep" ] || ! grep -qxF -- "$n" <<<"$keep" || continue
    printf '%s\n' "$e"
  done
  return 0
}
# The plan of `disk clear caches`: every folder with its size (null: not measured in time), the kept ones marked;
# the total is what would go.
disk_caches_plan() {
  local p paths=() sizes="" keep items='[]' kb
  while IFS= read -r p; do [ -z "$p" ] || paths+=("$p"); done <<<"$(disk_caches_list all)"
  if [ "${#paths[@]}" -gt 0 ]; then
    sizes="$(disk_limit "$(disk_secs "${DEPLOYS_DISK_DU_SECS:-}" 60)" nice -n 19 du -sk -- "${paths[@]}" 2>/dev/null)" || true
    keep="$(disk_cfg '.cacheKeep[]?' | jq -Rnc '[inputs]')"
    items="$(printf '%s\n' "${paths[@]}" | jq -Rnc --arg s "$sizes" --argjson keep "$keep" '
      ($s | split("\n") | map(split("\t") | select(length == 2) | {key: .[1], value: (.[0] | tonumber)}) | from_entries) as $kb
      | [inputs | (split("/") | last) as $n | {name: $n, kb: $kb[.], keep: ($keep | index([$n]) != null)}]
      | sort_by(-(.kb // 0))')"
  fi
  kb="$(jq '[.[] | select(.keep | not) | .kb // 0] | add // 0' <<<"$items")"
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson k "$kb" --argjson it "$items" --arg w "$(disk_clear_what caches)" '{deleted:false, id:"caches", kb:$k, count:null, what:$w, items:$it}'
  else echo "Would delete about $(disk_gb "$kb") GB: $(disk_clear_what caches). Nothing was deleted; add --yes."; fi
}
disk_clear_run() {
  case "$1" in
    docker)
      local d="${DEPLOYS_DOCKER_BIN:-docker}"
      disk_docker_up || { echo "Docker does not run: start Docker Desktop first." >&2; return 1; }
      "$d" image prune -a -f && "$d" builder prune -a -f ;;
    caches) disk_caches_list | disk_rm_list "$HOME/Library/Caches" ;;
    worktrees-merged)
      local l wt repo rc=0; l="$(disk_done_worktrees named)"
      # Clean as git sees it, but .env and other ignored files go to the backup folder first, as for old worktrees.
      if [ -n "$l" ]; then while IFS=$'\t' read -r wt repo; do
        disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }
      done <<<"$l"; fi
      return "$rc" ;;
    worktrees-idle)
      local l wt repo rc=0; l="$(disk_old_worktrees named | grep '^go-' || true)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r _ _ wt repo; do disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }; done <<<"$l"; fi
      return "$rc" ;;
    git-repack)
      local l repo rc=0; l="$(disk_git_bloated)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r repo _ _; do
        nice -n 19 git -C "$repo" repack -A -d -q || rc=1   # -A: unreachable objects stay loose, to rescue from
        git -C "$repo" prune-packed 2>/dev/null || true
      done <<<"$l"; fi
      return "$rc" ;;
    pip) if command -v pip3 >/dev/null 2>&1; then pip3 cache purge; else pip cache purge; fi ;;
    bun) bun pm cache rm ;;
    # Only ~/.Trash, what was counted. Never the Finder's "empty trash": it empties every volume, more than shown.
    trash)
      if [ -e "$HOME/.Trash" ] && ! ls "$HOME/.Trash" >/dev/null 2>&1; then
        echo "The Trash cannot be read: give the terminal (or Deploy Center) Full Disk Access in System Settings, Privacy & Security. Nothing was deleted." >&2
        return 1
      fi
      [ ! -d "$HOME/.Trash" ] || find "$HOME/.Trash" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null ;;
  esac
}
disk_clear_main() {
  local id="" yes=0 a rep="" kb before after freed
  # lib/diskjunk.sh: installers, app leftovers, Mail, iOS, logs (through disk_clear_more), backups and AI models.
  case " $* " in *" ios-backups "*) disk_ios_backups_main "$@"; return ;; *" android-avds "*) disk_avds_main "$@"; return ;; *" derived-data "*) disk_dd_main "$@"; return ;; *" ai-models "*) disk_ai_models_main "$@"; return ;; esac
  for a in "$@"; do case "$a" in -*) ;; *) if declare -F disk_junk_is >/dev/null && disk_junk_is "$a"; then disk_clear_more "$@"; return; fi ;; esac; done
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) ;; -*) die "Usage: deploys disk clear <$(echo "$DISK_CLEAR_IDS" | tr ' ' '|')> [--yes] [--json]" ;; *) id="$a" ;; esac; done
  case " $DISK_CLEAR_IDS " in *" $id "*) [ -n "$id" ] ;; *) false ;; esac || die "Usage: deploys disk clear <$(echo "$DISK_CLEAR_IDS" | tr ' ' '|')> [--yes] [--json]"
  local n=""
  if [ "$id" = caches ] && [ "$yes" != 1 ]; then disk_caches_plan; return; fi
  case "$id" in
    docker|caches|pip|bun|trash)   # only the chosen one is measured, unless a fresh report has it
      if [ -f "$DISK_DIR/report.json" ] && [ $(( $(disk_now) - $(disk_json_time "$DISK_DIR/report.json") )) -lt 21600 ] 2>/dev/null; then rep="$(cat "$DISK_DIR/report.json")"
      else
        rep="$(one="$(mktemp -d)" || exit 1; trap 'rm -rf "$one"' EXIT; trap 'exit 130' INT TERM HUP; (disk_measure_one "$id" "${DEPLOYS_DISK_TIMEOUT:-120}" "$one") >/dev/null 2>&1
          jq -sc '{categories:.}' "$one/$id.json" 2>/dev/null || echo '{"categories":[]}')" || rep='{"categories":[]}'
      fi ;;
  esac   # worktrees-* and git-repack measure their own list below: no report
  if [ "$id" = worktrees-idle ]; then
    local l; l="$(disk_old_worktrees named | grep '^go-' || true)"
    n="$(printf '%s' "$l" | grep -c . || true)"
    kb="$([ -z "$l" ] && echo 0 || printf '%s\n' "$l" | cut -f3 | disk_sum_kb)"
  elif [ "$id" = git-repack ]; then
    local l; l="$(disk_git_bloated)"
    n="$(printf '%s' "$l" | grep -c . || true)"
    kb="$([ -z "$l" ] && echo 0 || printf '%s\n' "$l" | awk -F'\t' '{s+=$2-$3} END{print s+0}')"
  elif [ "$id" = worktrees-merged ]; then
    local l; l="$(disk_done_worktrees named)"
    n="$(printf '%s' "$l" | grep -c . || true)"
    kb="$([ -z "$l" ] && echo 0 || printf '%s\n' "$l" | cut -f1 | disk_sum_kb)"
  else
    kb="$(jq -r --arg i "$id" '[.categories[] | select(.id == $i) | .kb][0] // 0' <<<"$rep")"
  fi
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg i "$id" --arg k "$kb" --arg n "$n" --arg w "$(disk_clear_what "$id")" "$DISK_KB_JQ"'{deleted:false, id:$i} + ($k | kbof) + {count:($n | tonumber? // null), what:$w}'
    else echo "Would delete about $(disk_gb "$kb") GB: $(disk_clear_what "$id"). Nothing was deleted; add --yes."; fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  before="$(disk_free_kb)"
  local ok=true; disk_clear_run "$id" </dev/null >> "$DISK_DIR/free.log" 2>&1 || ok=false
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared $id: $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc --arg i "$id" --argjson ok "$ok" --argjson f "$freed" --argjson a "$after" '{deleted:true, id:$i, ok:$ok, freedKB:$f, freeKB:$a, failed:(if $ok then 0 else 1 end), steps:[]}'
  else echo "$id: $([ "$ok" = true ] && echo "done" || echo "failed (log: $DISK_DIR/free.log)"), $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now."; fi
  [ "$ok" = true ]
}

# `disk clear <id>`: each id to the file that knows it.
disk_clear_any() {
  case " $* " in *" sim-runtimes "*|*" docker-volumes "*|*" tm-snapshots "*|*" hf-old "*|*" media-caches "*|*" dev-caches "*) disk_clear_more "$@" ;; *" dedupe "*) disk_dedupe_main "$@" ;; *" git-share "*) disk_gitshare_main "$@" ;; *" compress "*) disk_compress_main "$@" ;; *" archive-projects "*) disk_archive_main "$@" ;; *" repo-copies "*|*" app-copies "*) disk_copies_main "$@" ;; *) disk_clear_main "$@" ;; esac
}

disk_main() {
  local refresh=0 a
  case "${1:-}" in
    free) shift; disk_free_main "$@"; return ;;
    clear) shift; case " $* " in *" --yes "*) disk_locked disk_clear_any "$@" ;; *) disk_clear_any "$@" ;; esac; return ;;
    dupes) shift; case " $* " in *" --clone "*" --yes "*|*" --yes "*" --clone "*) disk_locked disk_dupes_main "$@" ;; *) disk_dupes_main "$@" ;; esac; return ;;
    putback) shift; if [ -n "${1:-}" ] && [ "${1:-}" != --json ]; then disk_locked disk_putback_main "$@"; else disk_putback_main "$@"; fi; return ;;
    idle) shift; declare -F disk_idle_main >/dev/null || die "lib/diskidle.sh is missing next to deploys."
      case "${1:-} $* " in "apply "*" --yes "*) disk_locked disk_idle_main "$@" ;; *) disk_idle_main "$@" ;; esac; return ;;
    large|apps|large-scan) declare -F disk_large_main >/dev/null || die "lib/disklarge.sh is missing next to deploys."
      if [ "${2:-}" = trash ]; then local k="$1"; shift 2
        case " $* " in *" --yes "*) disk_locked disk_listed_trash "$k" "$@" ;; *) disk_listed_trash "$k" "$@" ;; esac; return; fi
      case "$1" in large) shift; disk_large_main "$@" ;; apps) shift; disk_apps_main "$@" ;; *) disk_large_scan ;; esac; return ;;
    backups) shift; case " $* " in *" --yes "*) disk_locked disk_backups_main "$@" ;; *) disk_backups_main "$@" ;; esac; return ;;
    restore) shift; if [ -n "${1:-}" ] && [ "${1:-}" != --json ]; then disk_locked disk_restore_main "$@"; else disk_restore_main "$@"; fi; return ;;
    old-worktrees) local x sc=claude; for x in "${@:2}"; do case "$x" in --json) ;; --named) sc=named ;; *) die "Usage: deploys disk old-worktrees [--named] [--json]" ;; esac; done
      if [ "${json:-0}" = 1 ]; then disk_old_worktrees "$sc" | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {status:.[0], reason:.[1], path:.[2], repo:.[3]})'
      else disk_old_worktrees "$sc" | awk -F'\t' '{printf "%-9s %-14s %s\n", $1, $2, $3}'; fi; return ;;
    map) shift; local rf=0 x; for x in "$@"; do case "$x" in --refresh) rf=1 ;; --json) ;; *) die "Usage: deploys disk map [--refresh] [--json]" ;; esac; done
         if [ "${json:-0}" = 1 ]; then disk_map "$rf"; else disk_map "$rf" | disk_map_print; fi; return ;;
    auto-all)
      case "${2:-}" in
        "") if [ "${json:-0}" = 1 ]; then on_json [ "$(disk_cfg .autoAll)" = true ]; return 0; fi
            [ "$(disk_cfg .autoAll)" = true ] && echo on || echo off; return 0 ;;
        # On also turns on the automatic run below the free-space limit; off turns that off again only when on did it.
        on|off) disk_cfg_set --argjson v "$([ "$2" = on ] && echo true || echo false)" '.autoAll = $v | if $v then (if .auto == true then . else .auto = true | .autoByAll = true end) else (if .autoByAll then .auto = false else . end) | del(.autoByAll) end'
          [ "$2" = on ] && echo "On: once a day, and when space runs low, the perf agent also deletes old Claude transcripts (kept packed for 7 days), unused and merged worktrees (changes and .env backed up), node_modules of idle projects, idle extra clones of a repo (bundle first), old logs and Mail attachment copies, and moves old app copies and installers older than 14 days to the Trash. What goes where: docs/CLI.md, Disk." || echo "Off: those go only by click."
          return 0 ;;
        *) die "Usage: deploys disk auto-all [on|off]" ;;
      esac ;;
    transcript-days)
      if [ -z "${2:-}" ]; then disk_transcript_days; return 0; fi
      [[ "$2" =~ ^[0-9]+$ ]] && [ "$2" -ge 1 ] && [ "$2" -le 365 ] || die "Usage: deploys disk transcript-days <1-365>"
      disk_cfg_set --argjson d "$2" '.transcriptDays = $d' || return 1
      echo "Claude Code transcripts older than $2 days now go with disk free."; return 0 ;;
    cache-keep)
      local op="${2:-}" n names
      if [ -z "$op" ]; then disk_cfg '.cacheKeep[]?'; return 0; fi
      { [ "$op" = add ] || [ "$op" = remove ]; } && [ $# -ge 3 ] || die "Usage: deploys disk cache-keep [add|remove <folder name>...]"
      shift 2
      for n in "$@"; do case "$n" in ''|.|..|*/*|*$'\n'*) die "Not a folder name in ~/Library/Caches: $n" ;; esac; done
      names="$(printf '%s\n' "$@" | jq -Rnc '[inputs]')"
      disk_cfg_set --arg op "$op" --argjson n "$names" '.cacheKeep = (if $op == "add" then ((.cacheKeep // []) + $n | unique) else (.cacheKeep // []) - $n end)' || return 1
      echo "disk clear caches keeps: $(disk_cfg '.cacheKeep | join(", ")')"; return 0 ;;
    schedule) shift; disk_schedule "$@"; return ;;
    tick) disk_tick; return ;;
    history) shift; declare -F disk_history_main >/dev/null || die "lib/diskhistory.sh is missing next to deploys."; disk_history_main "$@"; return ;;
  esac
  for a in "$@"; do case "$a" in --refresh) refresh=1 ;; --json) ;; *) die "Usage: deploys disk [--refresh] [--json] | disk free [--yes] | disk schedule on|off|status" ;; esac; done
  if [ "${json:-0}" = 1 ]; then disk_report "$refresh"; else disk_report "$refresh" | disk_print; fi
}
