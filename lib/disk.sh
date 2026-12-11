# shellcheck shell=bash
# lib/disk.sh — `deploys disk`: where the Mac's disk space goes, and freeing what comes back by itself.
#
#   deploys disk [--refresh] [--json]          a report per category (cached for 6 hours; --refresh measures again)
#   deploys disk free [--yes] [--json]         what can go; without --yes nothing is deleted
#   deploys disk clear <category> [--yes]      one category left to you: docker, caches, pip, bun, trash
#   deploys disk map [--refresh] [--json]      where all the space goes: every folder of 0.5 GB and more, with its kind
#   deploys disk auto-all [on|off]             the perf agent also clears old Claude things, daily (with backups)
#   deploys disk transcript-days [<n>]         after how many days Claude Code transcripts go (default 14)
#   deploys disk schedule on|off|status [--min-free 100] [--yes]   the perf agent runs `disk free --yes` when less is free
#
# Measuring: every category at once in the background, each `du` with a time limit (DEPLOYS_DISK_TIMEOUT, 120 s), at
# the lowest priority. A category that runs out of time is marked timedOut and counts what it measured so far.
#
# `disk free --yes` only touches what comes back on the next build or install:
#   deploys clean --yes --docker (build folders of old worktrees, Docker's build cache older than 3 days, dangling
#   images), npm cache clean --force, pnpm store prune, yarn cache clean, brew cleanup -s, Xcode DerivedData older
#   than 7 days (not while Xcode runs), xcrun simctl delete unavailable, entries in this user's TMPDIR older than
#   3 days that no running process uses (lsof), node_modules/.next/.turbo/__pycache__ of projects under the clean
#   roots unchanged for 14 days, merged unchanged worktrees, Claude Code transcripts older than cleanupPeriodDays (14).
# Never, only shown: the Trash, Docker volumes and containers, newer Claude Code transcripts and memory, the Claude
# app's own folders, ~/.cache (huggingface never), bun and pip
# caches, /Applications and /Library.
#
# disk.json in the config folder (optional): {"auto":true,"minFreeGB":100,"everyHours":6}
# Sourced by deploys; uses die, journal_add, CONFIG_DIR and, when there, clean_main, clean_docker, perf_notify.

DISK_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/disk"

disk_cfg() {  # disk_cfg <jq path>: a value of disk.json, empty without one
  [ -f "$CONFIG_DIR/disk.json" ] || return 0
  jq -r "$1 // empty" "$CONFIG_DIR/disk.json" 2>/dev/null || true
}
disk_now() { if [ -n "${DEPLOYS_DISK_NOW:-}" ]; then echo "$DEPLOYS_DISK_NOW"; else date +%s; fi; }
disk_free_kb() { df -k "$HOME" 2>/dev/null | awk 'NR==2{print $4+0}'; }
disk_gb() { awk -v k="${1:-0}" 'BEGIN{printf "%.1f", k/1048576}'; }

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
    claude-app) find "$h/Library/Application Support/Claude" -maxdepth 3 -type d \( -name scratch-workspaces -o -name vm_bundles \) -prune -print 2>/dev/null; return 0 ;;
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

disk_tmpdir() { local t="${TMPDIR:-}"; [ -n "$t" ] && [ -d "$t" ] || t=""; printf '%s' "${t%/}"; }

# The entries directly in this user's TMPDIR that are older than 3 days, have nothing inside changed in that time,
# and no running process has open or as its folder (lsof). Not Apple's own (com.apple.*). One per line.
disk_tmp_old() {
  local t e used
  t="$(disk_tmpdir)"; [ -n "$t" ] || return 0
  case "$t" in /?*/?*) ;; *) return 0 ;; esac
  # No list of open files, no deletion: without lsof every entry would look unused.
  used="$(lsof -nP -u "$(id -u)" -Fn 2>/dev/null)" || { echo "lsof failed: temporary files left alone." >&2; return 1; }
  # The folder is matched as plain text (a path with [ * # would break a pattern and make every entry look unused).
  # lsof writes some characters escaped (\t, \x..): a folder with a backslash or a control character is left alone.
  case "$t" in *\\*|*[[:cntrl:]]*) echo "TMPDIR has a backslash or control character: temporary files left alone." >&2; return 1 ;; esac
  used="$(printf '%s\n' "$used" | DISK_P="n$t/" awk 'BEGIN { p = ENVIRON["DISK_P"] } index($0, p) == 1 { r = substr($0, length(p) + 1); sub(/\/.*/, "", r); if (r != "") print r }' | sort -u)"
  find "$t" -mindepth 1 -maxdepth 1 -mtime +3 -user "$(id -u)" ! -name 'com.apple.*' ! -type s 2>/dev/null | while IFS= read -r e; do
    [ -z "$(find "$e" -mtime -3 -print -quit 2>/dev/null)" ] || continue
    printf '%s\n' "$used" | grep -qxF "$(basename "$e")" && continue
    printf '%s\n' "$e"
  done
}

# disk_du <seconds> <path>...: "<kb> <timedOut 0|1>" — what du finished in time.
disk_du() {
  local t="$1" out rc; shift
  [ $# -gt 0 ] || { echo "0 0"; return 0; }
  out="$(perl -e 'alarm shift; exec @ARGV' "$t" nice -n 19 du -sk "$@" 2>/dev/null)"; rc=$?
  printf '%s %s\n' "$(printf '%s\n' "$out" | awk '{s+=$1} END{print s+0}')" "$([ "$rc" -ge 128 ] && echo 1 || echo 0)"
}

# "1.2GB" / "512.3MB" / "0B" (docker system df) -> kb
disk_unit_kb() {
  echo "$1" | awk '{ v=$1; sub(/ .*/, "", v); n=v+0; u=v; gsub(/[0-9.]/, "", u); u=toupper(u)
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
        kb="$( (json=1 clean_main --json 2>/dev/null) | jq -r '.totalKB // 0' 2>/dev/null)"; kb="${kb:-0}"
      fi ;;
    snapshots)
      command -v tmutil >/dev/null 2>&1 && parts="$(perl -e 'alarm shift; exec @ARGV' 20 tmutil listlocalsnapshots / 2>/dev/null | grep '^com\.apple\.' | jq -Rsc 'split("\n") | map(select(length > 0) | {name:., kb:0})')"
      [ -n "$parts" ] || parts='[]' ;;
    docker)
      d="${DEPLOYS_DOCKER_BIN:-docker}"
      if command -v "$d" >/dev/null 2>&1 && perl -e 'alarm shift; exec @ARGV' 15 "$d" info >/dev/null 2>&1; then
        parts="$(perl -e 'alarm shift; exec @ARGV' "$t" "$d" system df --format '{{json .}}' 2>/dev/null | while IFS= read -r line; do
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
  jq -nc --arg id "$id" --argjson kb "${kb:-0}" --argjson to "${to:-0}" --argjson parts "$parts" \
    --argjson paths "$(printf '%s\n' "${paths[@]+"${paths[@]}"}" | sed "s#^$HOME#~#" | jq -Rsc 'split("\n") | map(select(length > 0))')" \
    '{id:$id, kb:$kb, timedOut:($to == 1), paths:$paths, parts:$parts}' > "$dir/$id.json.tmp" && mv -f "$dir/$id.json.tmp" "$dir/$id.json"
}

# Measures every category at once; writes and prints the report.
disk_measure() {
  local t="${DEPLOYS_DISK_TIMEOUT:-120}" tmp c id pids="" left start now
  tmp="$(mktemp -d)"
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
    pkill -P "${c#*:}" 2>/dev/null || true; kill "${c#*:}" 2>/dev/null || true
    jq -nc --arg id "$id" '{id:$id, kb:0, timedOut:true, paths:[], parts:[]}' > "$tmp/$id.json"
  done
  wait 2>/dev/null
  local cats="" act
  for c in $DISK_CATS; do
    id="${c%%:*}"; act="${c#*:}"
    cats="$cats$(jq -c --arg a "$act" --arg l "$(disk_label "$id")" --arg h "$(disk_hint "$id")" '. + {action:$a, label:$l, hint:$h}' "$tmp/$id.json")
"
  done
  rm -rf "$tmp"
  local df_line; df_line="$(df -k "$HOME" 2>/dev/null | awk 'NR==2{print $2+0, $3+0, $4+0}')"
  mkdir -p "$DISK_DIR"
  # A category that ran out of time keeps the number of the last report that had one (marked stale).
  local prev='{}'; [ ! -f "$DISK_DIR/report.json" ] || prev="$(jq -c '[.categories[]? | select((.timedOut | not) or .stale) | {key:.id, value:.kb}] | from_entries' "$DISK_DIR/report.json" 2>/dev/null || echo '{}')"
  printf '%s' "$cats" | jq -sc --argjson time "$(disk_now)" --arg df "$df_line" --argjson prev "$prev" '
    map(if .timedOut and ($prev[.id] != null) then .kb = $prev[.id] | .stale = true else . end) |
    map(.freeableKB = (if .action != "auto" then 0
      elif .id == "docker" then ([.parts[] | select(.name == "Build Cache" or .name == "Images") | .reclaimableKB] | add // 0)
      elif .id == "simulators" or .id == "tmp" then 0 else .kb end)) |
    ($df | split(" ") | map(tonumber? // 0)) as $d |
    {time:$time, diskKB:($d[0] // 0), usedKB:($d[1] // 0), freeKB:($d[2] // 0), measuredKB:(map(.kb) | add // 0),
     autoKB:(map(.freeableKB) | add // 0), categories:.} |
    .unassignedKB = ([.usedKB - .measuredKB, 0] | max)' > "$DISK_DIR/report.json.$$" \
    && mv -f "$DISK_DIR/report.json.$$" "$DISK_DIR/report.json"
  cat "$DISK_DIR/report.json"
}

# The report: from the cache when it is younger than 6 hours (or --refresh), else measured now.
disk_report() {  # disk_report [refresh 0|1]
  local f="$DISK_DIR/report.json" age
  if [ "${1:-0}" != 1 ] && [ -f "$f" ]; then
    age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
    if [ "$age" -lt 21600 ]; then jq -c --argjson a "$age" --argjson f "$(disk_free_kb)" '. + {cached:true, ageSec:$a, freeKB:$f}' "$f"; return 0; fi
  fi
  disk_measure | jq -c '. + {cached:false, ageSec:0}'
}

disk_print() {  # the text report from JSON on stdin
  jq -r '
    def gb: . / 1048576 * 10 | round / 10 | tostring + " GB";
    "Disk: \(.usedKB | gb) used, \(.freeKB | gb) free of \(.diskKB | gb)" + (if .cached then "  (measured \(.ageSec / 60 | floor) min ago; --refresh measures again)" else "" end),
    "",
    (.categories | sort_by(-.kb)[] | "  \(.kb | gb | (" " * (9 - length)) + .)  \({auto:"frees  ",manual:"by you ",never:"stays  "}[.action])  \(.label)\(if .stale then " (time ran out: the last full count)" elif .timedOut then " (time ran out: at least this)" else "" end)\(if .hint != "" then "  – " + .hint else "" end)"),
    "",
    (if .unassignedKB > .usedKB / 10 then "Not assigned: \(.unassignedKB | gb) (other users, system data, snapshots, folders not measured here)" else empty end),
    (.categories[] | select(.id == "snapshots" and (.parts | length) > 0) | "Local snapshots: \(.parts | length) (\(.parts | map(.name) | join(", ")))"),
    "Measured: \(.measuredKB | gb). `deploys disk free` frees up to about \(.autoKB | gb) of it (only what comes back by itself)."'
}

# Claude Code transcripts older than this many days go with the button: "transcriptDays" in disk.json
# (`deploys disk transcript-days <n>`), else cleanupPeriodDays, else 14.
disk_transcript_days() {
  local d=""
  d="$(disk_cfg .transcriptDays)"
  if [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -gt 0 ]; then echo "$d"; return 0; fi
  [ ! -f "$HOME/.claude/settings.json" ] || d="$(jq -r '.cleanupPeriodDays // empty' "$HOME/.claude/settings.json" 2>/dev/null || true)"
  [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -gt 0 ] || d=14
  echo "$d"
}

# Old Claude Code transcripts: <project>/<session>.jsonl not written for that many days, and the session's own folder
# next to it. Never memory/ or anything else in a project folder.
disk_transcripts_old() {
  local root="$HOME/.claude/projects" days f
  [ -d "$root" ] || return 0
  days="$(disk_transcript_days)"
  find "$root" -mindepth 2 -maxdepth 2 -type f -name '*.jsonl' -mtime "+$days" 2>/dev/null | while IFS= read -r f; do
    printf '%s\n' "$f"
    [ -d "${f%.jsonl}" ] && [ ! -L "${f%.jsonl}" ] && [ "${f%.jsonl}" != "${f%/*}/memory" ] && printf '%s\n' "${f%.jsonl}"
  done
  return 0
}

# Dependencies and build output in main checkouts under the clean roots (clean.json, two levels deep) where nothing
# changed for DEPLOYS_DEPS_DAYS (14) days: node_modules, .next, .turbo, __pycache__ – only when git ignores them and
# tracks nothing in them. They come back with npm install or the next build. Worktrees are `deploys clean`'s.
disk_deps_old() {
  declare -F clean_cfg >/dev/null && declare -F clean_recent >/dev/null || return 0
  local days="${DEPLOYS_DEPS_DAYS:-14}" r repo
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"
    [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] || continue
      case "$repo" in */.claude/worktrees/*) continue ;; esac
      clean_recent "$repo" "$days" && continue
      # Up to four levels down (monorepos: apps/web/node_modules), never into .git or .claude (worktrees).
      find "$repo" -maxdepth 4 \( -name .git -o -name .claude \) -prune -o -type d \( -name node_modules -o -name .next -o -name .turbo -o -name __pycache__ \) -prune -print 2>/dev/null |
        while IFS= read -r d; do
          [ ! -L "$d" ] || continue
          git -C "$repo" check-ignore -q "${d#"$repo"/}" 2>/dev/null || continue
          [ -z "$(git -C "$repo" ls-files -- "${d#"$repo"/}" 2>/dev/null | head -n 1)" ] || continue
          printf '%s\n' "$d"
        done
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Finished Claude worktrees (<repo>/.claude/worktrees/*) under the clean roots: the PR of its branch is merged on
# GitHub with exactly this HEAD (or HEAD is in origin/main), no uncommitted or untracked change, not locked, no
# process works in it, and no Claude Code transcript of it was written for DEPLOYS_WT_IDLE_DAYS (2) days. Only the
# worktree folder goes (git worktree remove); the branch and its commits stay. When gh fails for a repo, all of its
# worktrees stay. Prints "<path>\t<repo>" per worktree.
disk_done_worktrees() {  # disk_done_worktrees [named]: named = merged worktrees outside .claude/worktrees (by click)
  local scope="${1:-claude}"
  declare -F clean_cfg >/dev/null || return 0
  command -v gh >/dev/null 2>&1 || return 0
  local idle="${DEPLOYS_WT_IDLE_DAYS:-2}" cwds r repo merged main wt head br locked esc rr
  cwds="$(lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | sort -u)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] || continue
      [ "$scope" = named ] || [ -d "$repo/.claude/worktrees" ] || continue
      [ "$(git -C "$repo" worktree list 2>/dev/null | wc -l)" -gt 1 ] || continue
      merged="$(cd "$repo" && gh pr list --state merged --limit 1000 --json headRefName,headRefOid -q '.[] | .headRefName + "\t" + .headRefOid' 2>/dev/null)" || continue
      main="$(git -C "$repo" rev-parse -q --verify origin/main 2>/dev/null || git -C "$repo" rev-parse -q --verify origin/master 2>/dev/null || true)"
      rr="$(cd "$repo" && pwd -P)"   # git names worktrees by their real path (/private/var, not /var)
      git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
        /^worktree /{p=substr($0,10); b=""; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
        /^$/{ if (p!="") print p "\t" b "\t" l; p="" } END{ if (p!="") print p "\t" b "\t" l }' |
      while IFS=$'\t' read -r wt br locked; do
        [ "$wt" != "$repo" ] && [ "$wt" != "$rr" ] || continue
        case "$wt" in "$repo"/.claude/worktrees/?*|"$rr"/.claude/worktrees/?*) [ "$scope" = claude ] || continue ;; *) [ "$scope" = named ] || continue ;; esac
        [ -d "$wt" ] && [ ! -L "$wt" ] && [ "$locked" = 0 ] && [ -n "$br" ] || continue
        head="$(git -C "$wt" rev-parse -q --verify HEAD 2>/dev/null)" || continue
        if ! printf '%s\n' "$merged" | grep -qxF "$br"$'\t'"$head"; then
          [ -n "$main" ] && git -C "$repo" merge-base --is-ancestor "$head" "$main" 2>/dev/null || continue
        fi
        [ -z "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ] || continue
        printf '%s\n' "$cwds" | grep -q "^$wt\(/\|$\)" && continue
        esc="$HOME/.claude/projects/$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
        [ -d "$esc" ] && [ -n "$(find "$esc" -maxdepth 1 -name '*.jsonl' -mtime "-$idle" -print -quit 2>/dev/null)" ] && continue
        printf '%s\t%s\n' "$wt" "$repo"
      done
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Repositories under the clean roots whose packs hold far more than their objects (the same objects packed again
# and again): at least 20 packs and more than twice the objects' size plus 1 GB. Prints "<repo>\t<pack kb>\t<object kb>".
# cat-file only reads objects that are here: a partial clone fetches nothing.
disk_git_bloated() {
  declare -F clean_cfg >/dev/null || return 0
  local r repo packs pk ok
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"; [ -d "$repo/.git/objects/pack" ] || continue
      packs="$(find "$repo/.git/objects/pack" -maxdepth 1 -name '*.pack' 2>/dev/null | wc -l | tr -d ' ')"
      [ "$packs" -ge 20 ] || continue
      pk="$(git -C "$repo" count-objects -v 2>/dev/null | awk '/^size-pack:/{print $2}')"
      [ -n "$pk" ] || continue
      ok="$(nice -n 19 git -C "$repo" cat-file --batch-all-objects --batch-check='%(objectsize:disk)' --unordered 2>/dev/null | awk '{s+=$1} END{print int(s/1024)}')"
      [ "$pk" -gt $(( 2 * ${ok:-0} + ${DEPLOYS_GIT_BLOAT_MIN_KB:-1048576} )) ] && printf '%s\t%s\t%s\n' "$repo" "$pk" "$ok"
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Old Claude worktrees (<repo>/.claude/worktrees/*) under the clean roots that nobody used for the Claude days
# (disk_transcript_days, default 14, set by `deploys disk transcript-days`): no commit or checkout, no changed
# top-level entry, no transcript written. They stay when locked, detached, a process works in them, or a Claude
# app session that is not archived has them as its folder. Before removal nothing is lost: uncommitted and
# untracked changes become a commit under refs/deploy-center/backup/<name> in the repository (restore:
# git stash apply refs/deploy-center/backup/<name>), and ignored files outside build output (.env, local
# databases) are copied to <config>/disk/backup/<name>/. A worktree whose untracked files exceed 200 MB, or whose
# ignored files to keep exceed 50 MB, stays. Prints "<go-clean|go-dirty|keep>\t<reason>\t<path>\t<repo>".
DISK_REBUILD_RE='(^|/)(node_modules|\.next|\.turbo|dist|build|\.build|target|\.vercel|coverage|__pycache__|\.venv|venv|\.cache|\.parcel-cache|out)(/|$)'
disk_old_worktrees() {  # disk_old_worktrees [named]: named = worktrees next to the projects (by click only)
  local scope="${1:-claude}"
  declare -F clean_cfg >/dev/null || return 0
  local days cwds active r repo rr wt br locked gd esc untr ign
  days="$(disk_transcript_days)"
  cwds="$(lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | sort -u || true)"
  local sd="${DEPLOYS_CLAUDE_SESSIONS_DIR:-$HOME/Library/Application Support/Claude/claude-code-sessions}"
  active="$(find "$sd" -name 'local_*.json' -print0 2>/dev/null | xargs -0 jq -r 'select(.isArchived != true) | .cwd // empty' 2>/dev/null | sort -u || true)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] || continue
      [ "$scope" = named ] || [ -d "$repo/.claude/worktrees" ] || continue
      [ "$(git -C "$repo" worktree list 2>/dev/null | wc -l)" -gt 1 ] || continue
      rr="$(cd "$repo" && pwd -P)"
      # Read from fd 3: nothing in the loop may eat the list from stdin.
      while IFS=$'\t' read -r wt br locked <&3; do
        [ "$wt" != "$repo" ] && [ "$wt" != "$rr" ] || continue
        case "$wt" in "$repo"/.claude/worktrees/?*|"$rr"/.claude/worktrees/?*) [ "$scope" = claude ] || continue ;; *) [ "$scope" = named ] || continue ;; esac
        [ -d "$wt" ] && [ ! -L "$wt" ] || continue
        k() { printf 'keep\t%s\t%s\t%s\n' "$1" "$wt" "$repo"; }
        [ "$locked" = 0 ] || { k locked; continue; }
        [ -n "$br" ] || { k detached; continue; }
        if printf '%s\n' "$cwds" | grep -q "^$wt\(/\|$\)"; then k in-use; continue; fi
        if printf '%s\n' "$active" | grep -qxF "$wt"; then k session; continue; fi
        esc="$HOME/.claude/projects/$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
        if [ -d "$esc" ] && [ -n "$(find "$esc" -maxdepth 1 -name '*.jsonl' -mtime "-$days" -print -quit 2>/dev/null)" ]; then k recent; continue; fi
        gd="$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || { k broken; continue; }
        if [ -n "$(find "$gd/logs/HEAD" "$gd/HEAD" -mtime "-$days" -print -quit 2>/dev/null)" ] ||
           [ -n "$(find "$wt" -mindepth 1 -maxdepth 1 -mtime "-$days" -not -name node_modules -not -name .next -not -name .git -print -quit 2>/dev/null)" ]; then
          k recent; continue
        fi
        if [ -n "$(git -C "$wt" ls-files -u 2>/dev/null | head -n 1)" ]; then k unfinished-merge; continue; fi
        if [ -z "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ]; then
          ign="$(cd "$wt" && git ls-files --others --ignored --exclude-standard --directory 2>/dev/null | grep -Ev "$DISK_REBUILD_RE" | head -n 1 || true)"
          [ -n "$ign" ] && { printf 'go-dirty\tignored-files\t%s\t%s\n' "$wt" "$repo"; continue; }
          printf 'go-clean\tclean\t%s\t%s\n' "$wt" "$repo"; continue
        fi
        untr="$(cd "$wt" && git ls-files --others --exclude-standard -z 2>/dev/null | xargs -0 du -ck 2>/dev/null | tail -n 1 | cut -f1 || true)"
        [ "${untr:-0}" -le 204800 ] || { k big-untracked; continue; }
        printf 'go-dirty\tchanges\t%s\t%s\n' "$wt" "$repo"
      done 3< <(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
        /^worktree /{p=substr($0,10); b=""; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
        /^$/{ if (p!="") print p "\t" b "\t" l; p="" } END{ if (p!="") print p "\t" b "\t" l }')
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Back up what only this worktree has, then remove it. Fails (and keeps the worktree) when a backup fails.
disk_retire_worktree() {  # disk_retire_worktree <worktree> <repo>
  local wt="$1" repo="$2" name dest ign kb before
  name="$(basename "$repo")-$(basename "$wt")"
  if [ -n "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ]; then
    before="$(git -C "$repo" rev-parse -q --verify refs/stash 2>/dev/null || true)"
    git -C "$wt" stash push -u -q -m "deploy-center backup of $(basename "$wt")" || return 1
    local now; now="$(git -C "$repo" rev-parse -q --verify refs/stash 2>/dev/null || true)"
    [ -n "$now" ] && [ "$now" != "$before" ] || return 1
    git -C "$repo" update-ref "refs/deploy-center/backup/$name" "$now" || return 1
    git -C "$repo" stash drop -q "stash@{0}" >/dev/null 2>&1 || true
  fi
  ign="$(cd "$wt" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard 2>/dev/null | grep -Ev "$DISK_REBUILD_RE" || true)"
  if [ -n "$ign" ]; then
    kb="$(cd "$wt" && printf '%s\n' "$ign" | tr '\n' '\0' | xargs -0 du -ck 2>/dev/null | tail -n 1 | cut -f1)"
    [ "${kb:-0}" -le 51200 ] || return 1
    dest="$DISK_DIR/backup/$name"; mkdir -p "$dest" || return 1
    (cd "$wt" && printf '%s\n' "$ign" | while IFS= read -r f; do mkdir -p "$dest/$(dirname "$f")" && cp -pP "$f" "$dest/$f"; done) || return 1
  fi
  git -C "$repo" worktree remove --force "$wt" || return 1
  git -C "$repo" worktree prune 2>/dev/null || true
}

disk_sum_kb() { tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}'; }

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
    old="$(find "$dd" -mindepth 1 -maxdepth 1 -type d -mtime +7 2>/dev/null)"
    [ -z "$old" ] || printf 'xcode\t%s\t%s\n' "$(printf '%s\n' "$old" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}')" "Xcode DerivedData older than 7 days ($(printf '%s\n' "$old" | wc -l | tr -d ' ') folders)"
  fi
  local tmpold
  if ! tmpold="$(disk_tmp_old 2>/dev/null)"; then
    printf 'tmp\t0\t%s\n' "temporary files: lsof failed, so they are left alone"
  elif [ -n "$tmpold" ]; then printf 'tmp\t%s\t%s\n' "$(printf '%s\n' "$tmpold" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}')" "temporary files older than 3 days, not in use ($(printf '%s\n' "$tmpold" | wc -l | tr -d ' ') entries)"
  fi
  local deps tr
  deps="$(disk_deps_old)"
  [ -z "$deps" ] || printf 'deps\t%s\t%s\n' "$(printf '%s\n' "$deps" | disk_sum_kb)" "node_modules and build output of projects unchanged for ${DEPLOYS_DEPS_DAYS:-14} days ($(printf '%s\n' "$deps" | wc -l | tr -d ' ') folders; npm install brings them back)"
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
  [ -z "$tr" ] || printf 'transcripts\t%s\t%s\n' "$(printf '%s\n' "$tr" | disk_sum_kb)" "Claude Code transcripts older than $(disk_transcript_days) days ($(printf '%s\n' "$tr" | grep -c '\.jsonl$' | tr -d ' ') sessions; they can no longer be resumed)"
  command -v xcrun >/dev/null 2>&1 && printf 'simulators\t0\t%s\n' "xcrun simctl delete unavailable"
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
      if declare -F perf_xcode_up >/dev/null && perf_xcode_up; then echo "Xcode runs: DerivedData left alone."; return 0; fi
      find "$HOME/Library/Developer/Xcode/DerivedData" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf -- {} + ;;
    simulators) xcrun simctl delete unavailable ;;
    worktrees-done)
      local l wt repo rc=0; l="$(disk_done_worktrees)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r wt repo; do
        git -C "$repo" worktree remove --force "$wt" || rc=1
        git -C "$repo" worktree prune 2>/dev/null || true
      done <<<"$l"; fi
      return "$rc" ;;
    worktrees-old)
      local l wt repo rc=0; l="$(disk_old_worktrees | grep '^go-' || true)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r _ _ wt repo; do disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }; done <<<"$l"; fi
      return "$rc" ;;
    worktrees-idle) disk_clear_run worktrees-idle ;;
    deps|transcripts)
      local list e rc=0
      if [ "$1" = deps ]; then list="$(disk_deps_old)"; else list="$(disk_transcripts_old)"; fi
      if [ -n "$list" ]; then while IFS= read -r e; do [ -n "$e" ] && { rm -rf -- "$e" || rc=1; }; done <<<"$list"; fi
      return "$rc" ;;
    tmp) local old; old="$(disk_tmp_old)" || return 1
         local rc=0
         if [ -n "$old" ]; then while IFS= read -r e; do rm -rf -- "$e" || rc=1; done <<<"$old"; fi
         return "$rc" ;;
  esac
}

disk_free_main() {
  local yes=0 auto=0 a rep steps
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --auto) auto=1 ;; --json) ;; *) die "Usage: deploys disk free [--yes] [--json]" ;; esac; done
  rep="$(disk_report 0)"; steps="$(disk_steps "$rep")"
  # The automatic run (perf agent) leaves transcripts, project dependencies and old worktrees alone unless "autoAll"
  # is on (`deploys disk auto-all on`); then it also retires unused worktrees next to the projects. All with backups.
  if [ "$auto" = 1 ]; then
    if [ "$(disk_cfg .autoAll)" = true ]; then
      steps="$steps"$'\n'"$(printf 'worktrees-idle\t0\t%s' "unused worktrees next to the projects (automatic)")"
    else
      steps="$(printf '%s\n' "$steps" | grep -vE '^(deps|transcripts|worktrees-old)'$'\t' || true)"
    fi
  fi
  local keep; keep="$(jq -c '[.categories[] | select(.action != "auto") | {id, label, kb, action, hint}]' <<<"$rep")"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      printf '%s\n' "$steps" | jq -Rsc --argjson keep "$keep" --argjson f "$(disk_free_kb)" '
        (split("\n") | map(select(length > 0) | split("\t") | {id:.[0], kb:(.[1] | tonumber), what:.[2]})) as $s |
        {deleted:false, freeKB:$f, estimateKB:($s | map(.kb) | add // 0), steps:$s, untouched:$keep}'
    else
      echo "Would free (nothing was deleted; add --yes):"
      printf '%s\n' "$steps" | awk -F'\t' 'NF{printf "  %7.1f GB  %s\n", $2/1048576, $3}'
      echo "Left alone (only you decide):"
      jq -r '.[] | select(.kb > 0) | "  \(.kb / 1048576 * 10 | round / 10) GB  \(.label)\(if .hint != "" then "  – " + .hint else "" end)"' <<<"$keep"
    fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  local before after failed results out="$DISK_DIR/free.$$" pid
  before="$(disk_free_kb)"
  # A subshell owns the lock from the moment it takes it: its EXIT trap writes last-free and releases it, also when it
  # is stopped. This shell forwards a stop to it and waits, so the lock never outlives the run.
  (
    own=0 stop=0 skip=0
    trap '[ "$own" = 1 ] && { [ "$skip" = 1 ] || disk_now > "$DISK_DIR/last-free"; rmdir "$DISK_DIR/lock" 2>/dev/null; }' EXIT
    # While the lock is taken a stop is only noted: between mkdir and own=1 it would leave the lock behind.
    trap 'stop=1' INT TERM HUP
    mkdir "$DISK_DIR/lock" 2>/dev/null || { echo "disk free runs already (remove $DISK_DIR/lock if it does not)." >&2; exit 3; }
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
    perf_notify "Disk space freed" "$(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now."
  fi
  if [ "${json:-0}" = 1 ]; then
    printf '%s' "$results" | jq -Rsc --argjson b "$before" --argjson a "$after" --argjson fd "$freed" --argjson fl "$failed" \
      '{deleted:true, freeBeforeKB:$b, freeKB:$a, freedKB:$fd, failed:$fl, steps:(split("\n") | map(select(length > 0) | split(" ") | {id:.[0], status:.[1]}))}'
  else
    printf '%s' "$results" | sed 's/^/  /'
    echo "Freed $(disk_gb "$freed") GB, $(disk_gb "$after") GB free now. Steps failed: $failed (log: $DISK_DIR/free.log)"
  fi
}

disk_schedule() {
  local sub="${1:-status}" yes=0 min="" a; shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1; shift ;;
      --min-free) [[ "${2:-}" =~ ^[0-9]+$ ]] || die "--min-free needs a number of GB"; min="$2"; shift 2 ;;
      *) die "Usage: deploys disk schedule on|off|status [--min-free 100] [--yes]" ;;
    esac
  done
  [ -n "$min" ] || min="$(disk_cfg .minFreeGB)"; [ -n "$min" ] || min=100
  local f="$CONFIG_DIR/disk.json" agent="no"
  [ -f "$(job_plist "${PERF_LABEL:-app.deploycenter.perf}" 2>/dev/null)" ] && agent="yes"
  case "$sub" in
    on)
      [ "$yes" = 1 ] || { echo "disk schedule on lets the perf agent run \`deploys disk free --yes\` when less than $min GB are free (at most every 6 hours). Add --yes."; return 0; }
      mkdir -p "$CONFIG_DIR"; [ -f "$f" ] || echo '{}' > "$f"
      jq --argjson m "$min" '.auto = true | .minFreeGB = $m' "$f" > "$f.new" && mv -f "$f.new" "$f"
      echo "On: when less than $min GB are free, the perf agent frees what comes back by itself (checked every 10 minutes, at most every 6 hours)."
      [ "$agent" = yes ] || echo "The perf agent is not installed, so nothing runs yet: deploys perf install --yes" ;;
    off)
      [ ! -f "$f" ] || { jq '.auto = false' "$f" > "$f.new" && mv -f "$f.new" "$f"; }
      echo "Off: disk space is freed only by hand (deploys disk free --yes)." ;;
    status)
      if [ "$(disk_cfg .auto)" = true ]; then
        echo "on: below $min GB free, perf agent $([ "$agent" = yes ] && echo installed || echo "NOT installed (deploys perf install --yes)")$([ -f "$DISK_DIR/last-free" ] && echo ", last run $(date -r "$(cat "$DISK_DIR/last-free")" '+%Y-%m-%d %H:%M' 2>/dev/null)")"
      else echo "off"; fi ;;
    *) die "Usage: deploys disk schedule on|off|status [--min-free 100] [--yes]" ;;
  esac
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

# Starts deploys in its own session, so launchd does not stop it when the perf agent's tick (its job) ends: launchd
# ends the rest of a job's process group with the job.
disk_detach() {  # disk_detach <log> <deploys args>...
  local log="$1"; shift
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "${SELF:?}" "$@" </dev/null >> "$log" 2>&1 &
}

# One run of the perf agent (every minute): every 10 minutes a look at the free space; below minFreeGB (and at most
# every everyHours) `disk free --yes --auto` in the background. Once a day a fresh report for the app, at low priority.
disk_tick() {
  local now last
  now="$(disk_now)"
  last="$(cat "$DISK_DIR/last-check" 2>/dev/null || echo 0)"
  [ $(( now - last )) -ge 600 ] || return 0
  mkdir -p "$DISK_DIR"; echo "$now" > "$DISK_DIR/last-check"
  if [ ! -d "$DISK_DIR/lock" ] && disk_auto_due; then
    disk_detach "$DISK_DIR/free.log" disk free --yes --auto
    return 0
  fi
  if [ $(( now - $(jq -r '.time // 0' "$DISK_DIR/report.json" 2>/dev/null || echo 0) )) -ge 86400 ]; then
    DEPLOYS_DISK_TIMEOUT="${DEPLOYS_DISK_TICK_TIMEOUT:-2400}" disk_detach /dev/null disk --refresh
  fi
  return 0
}

# `deploys disk clear <category> [--yes] [--json]`: one category the button leaves to you, on its own click.
#   docker   every unused image and the whole build cache (containers and volumes stay)
#   caches   ~/Library/Caches, except folders of apps that run and Apple's own
#   pip|bun  their download caches          trash   the Trash (for good)
DISK_CLEAR_IDS="docker caches pip bun trash worktrees-merged worktrees-idle git-repack"
disk_clear_what() {
  case "$1" in
    docker) echo "every unused Docker image and the whole build cache; containers and volumes stay" ;;
    caches) echo "app caches in ~/Library/Caches, except those of running apps and Apple's; apps rebuild them" ;;
    pip) echo "pip cache purge" ;; bun) echo "bun pm cache rm" ;;
    trash) echo "everything in the Trash, for good" ;;
    worktrees-idle) echo "worktree folders next to your projects unused for the set days and not held by an open session; changes and .env are backed up first, branches stay" ;;
    git-repack) echo "packs the same git objects only once (git repack -a -d) in repositories whose packs repeat them; history and branches stay. Packs that APFS shares as copies count fully here, so the real gain can be smaller" ;;
    worktrees-merged) echo "worktree folders next to your projects whose PR is merged on GitHub, without changes and not in use; branches stay" ;;
  esac
}
disk_caches_list() {
  local running e n
  running="$(lsappinfo list 2>/dev/null | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p' | sort -u)"
  for e in "$HOME/Library/Caches"/* "$HOME/Library/Caches"/.[!.]*; do
    [ -e "$e" ] && [ ! -L "$e" ] || continue
    n="${e##*/}"
    case "$n" in com.apple.*|CloudKit|FamilyCircle|GeoServices|*Spotlight*) continue ;; esac
    printf '%s\n' "$running" | grep -qxF "$n" && continue
    printf '%s\n' "$e"
  done
  return 0
}
disk_clear_run() {
  case "$1" in
    docker)
      local d="${DEPLOYS_DOCKER_BIN:-docker}"
      command -v "$d" >/dev/null 2>&1 && "$d" info >/dev/null 2>&1 || { echo "Docker does not run: start Docker Desktop first." >&2; return 1; }
      "$d" image prune -a -f && "$d" builder prune -a -f ;;
    caches) local l e rc=0; l="$(disk_caches_list)"
      if [ -n "$l" ]; then while IFS= read -r e; do rm -rf -- "$e" 2>/dev/null || rc=1; done <<<"$l"; fi
      return 0 ;;
    worktrees-merged)
      local l wt repo rc=0; l="$(disk_done_worktrees named)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r wt repo; do
        git -C "$repo" worktree remove --force "$wt" || rc=1
        git -C "$repo" worktree prune 2>/dev/null || true
      done <<<"$l"; fi
      return "$rc" ;;
    worktrees-idle)
      local l wt repo rc=0; l="$(disk_old_worktrees named | grep '^go-' || true)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r _ _ wt repo; do disk_retire_worktree "$wt" "$repo" || { echo "kept $wt: backup or removal failed"; rc=1; }; done <<<"$l"; fi
      return "$rc" ;;
    git-repack)
      local l repo rc=0; l="$(disk_git_bloated)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r repo _ _; do
        nice -n 19 git -C "$repo" repack -a -d -q || rc=1
        git -C "$repo" prune-packed 2>/dev/null || true
      done <<<"$l"; fi
      return "$rc" ;;
    pip) if command -v pip3 >/dev/null 2>&1; then pip3 cache purge; else pip cache purge; fi ;;
    bun) bun pm cache rm ;;
    trash) find "$HOME/.Trash" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null \
             || osascript -e 'tell application "Finder" to empty trash' >/dev/null 2>&1 ;;
  esac
}
disk_clear_main() {
  local id="" yes=0 a rep kb before after freed
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) ;; -*) die "Usage: deploys disk clear <$(echo "$DISK_CLEAR_IDS" | tr ' ' '|')> [--yes] [--json]" ;; *) id="$a" ;; esac; done
  case " $DISK_CLEAR_IDS " in *" $id "*) [ -n "$id" ] ;; *) false ;; esac || die "Usage: deploys disk clear <$(echo "$DISK_CLEAR_IDS" | tr ' ' '|')> [--yes] [--json]"
  rep="$(disk_report 0)"
  local n=""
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
    if [ "${json:-0}" = 1 ]; then jq -nc --arg i "$id" --argjson k "$kb" --arg n "$n" --arg w "$(disk_clear_what "$id")" '{deleted:false, id:$i, kb:$k, count:($n | tonumber? // null), what:$w}'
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

# `deploys disk map [--refresh] [--json]`: where ALL the space goes, for the window "Where is the space?".
# One du pass (-x: no mounted volumes, three levels deep, lowest priority) over the home folder and the system
# folders, every folder of at least 0.5 GB with a kind that says what it is; the APFS Data volume next to what
# was measured, so the rest can be explained (snapshots, other users, swap); simulator runtimes and files of
# 2 GB and more. Cached for 6 hours. Roots: DEPLOYS_DISK_MAP_ROOTS (tests), else the home folder and the system.
disk_map_kind() {  # disk_map_kind <path>: a short kind for a folder, from generic path rules
  case "$1" in
    */.git|*/.git/objects|*/.git/objects/pack) echo git ;;
    */node_modules|*/.next|*/.turbo|*/.venv|*/venv|*/__pycache__|*/target|*/.build|*/dist) echo deps ;;
    */.claude/worktrees|*/.claude/worktrees/*) echo worktrees ;;
    */.claude/projects) echo transcripts ;;
    */Application\ Support/Claude/vm_bundles*) echo claude-vm ;;
    */Application\ Support/Claude/scratch-workspaces*) echo claude-sessions ;;
    */Application\ Support/Claude) echo claude-app ;;
    */Containers/com.docker.docker*) echo docker ;;
    */Library/Caches|*/Library/Caches/*|*/.npm|*/Library/pnpm) echo caches ;;
    */Containers/net.whatsapp*|*/Group\ Containers/*whatsapp*|*/Group\ Containers/*Telegram*) echo chat-media ;;
    *.fcpbundle|*.photoslibrary|*.lrcat*|*/Lightroom) echo media-library ;;
    */Developer/CoreSimulator*|*/Developer/XCTestDevices|*/Developer/Xcode*) echo simulators ;;
    */.config/deploys/scan*) echo deploys-scan ;;
    */.cache/huggingface*|*/huggingface*|*/models|*/lora*|*/checkpoints) echo models ;;
    */.cache|*/.cache/*) echo tool-cache ;;
    /Applications|/Applications/*) echo apps ;;
    /private/var/run/com.apple.security.cryptexd*|/private/var/vm*|/private/var/db*|/System*|/Library/Apple*) echo system ;;
    /private/var/folders*) echo temp ;;
    /opt/homebrew*|/usr/local*) echo homebrew ;;
    /Library|/Library/*) echo system-library ;;
    */Movies*|*/Desktop*|*/Downloads*|*/Pictures*|*/Music*) echo your-files ;;
    *) echo "" ;;
  esac
}

disk_map_measure() {
  local roots=() r t="${DEPLOYS_DISK_MAP_TIMEOUT:-1800}" nodes
  if [ -n "${DEPLOYS_DISK_MAP_ROOTS:-}" ]; then IFS=: read -r -a roots <<<"$DEPLOYS_DISK_MAP_ROOTS"
  else
    roots=("$HOME" /Applications /Library /opt/homebrew /usr/local /private/var)
    # The other home folders next to this one (Shared aside).
    for r in "$(dirname "$HOME")"/*; do [ "$r" = "$HOME" ] || [ "${r##*/}" = Shared ] || [ ! -d "$r" ] || roots+=("$r"); done
  fi
  nodes="$(for r in "${roots[@]}"; do
      [ -d "$r" ] || continue
      perl -e 'alarm shift; exec @ARGV' "$t" nice -n 19 du -x -k -d 3 "$r" 2>/dev/null |
        awk -F'\t' -v root="$r" '$1 >= 524288 || $2 == root { print $1 "\t" $2 }'
    done | while IFS=$'\t' read -r kb p; do printf '%s\t%s\t%s\n' "$kb" "$p" "$(disk_map_kind "$p")"; done)"
  local big runtimes snaps vols
  big="$(find "$HOME" -xdev -type f -size +2G 2>/dev/null | head -100 | while IFS= read -r f; do
      printf '%s\t%s\t%s\n' "$(du -k "$f" 2>/dev/null | cut -f1)" "$(stat -f %a "$f" 2>/dev/null)" "$f"; done)"
  runtimes="$(xcrun simctl runtime list -j 2>/dev/null | jq -c '[.[]? | {name:(.platformIdentifier // "" | split(".") | last) + " " + (.version // ""), kb:((.sizeBytes // 0) / 1024 | floor), id:.identifier}]' 2>/dev/null || echo '[]')"
  [ -n "$runtimes" ] || runtimes='[]'
  snaps="$(tmutil listlocalsnapshots / 2>/dev/null | grep -c '^com\.apple' || true)"
  vols="$(diskutil apfs list -plist 2>/dev/null | plutil -convert json -o - - 2>/dev/null | jq -c '
      [.Containers[]? | select(any(.Volumes[]?; (.Roles // []) | index("Data"))) | .Volumes[]? |
       {name:.Name, role:((.Roles // [])[0] // ""), kb:((.CapacityInUse // 0) / 1024 | floor)}]' 2>/dev/null || echo '[]')"
  [ -n "$vols" ] || vols='[]'
  local df_line; df_line="$(df -k "$HOME" 2>/dev/null | awk 'NR==2{print $2+0, $4+0}')"
  jq -n --argjson time "$(disk_now)" --arg nodes "$nodes" --arg big "$big" --argjson rt "$runtimes" --argjson snaps "${snaps:-0}" \
     --argjson vols "$vols" --arg df "$df_line" --arg home "$HOME" --arg roots "$(printf '%s\n' "${roots[@]}")" '
    ($df | split(" ") | map(tonumber? // 0)) as $d |
    ($roots | split("\n") | map(select(length > 0))) as $rs |
    ($nodes | split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber), path:.[1], kind:(.[2] // "")})) as $n |
    {time:$time, diskKB:($d[0] // 0), freeKB:($d[1] // 0), volumes:$vols,
     dataKB:([$vols[] | select(.role == "Data") | .kb] | add // 0),
     snapshots:$snaps, runtimes:$rt,
     measuredKB:([$n[] | select(.path as $p | $rs | index($p)) | .kb] | add // 0),
     nodes:($n | sort_by(-.kb)),
     bigFiles:($big | split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber? // 0), atime:(.[1] | tonumber? // 0), path:.[2]}) | sort_by(-.kb))}
    | .restKB = ([.dataKB - .measuredKB, 0] | max)'
}

disk_map() {  # disk_map [refresh 0|1]
  local f="$DISK_DIR/map.json" age
  mkdir -p "$DISK_DIR"
  if [ "${1:-0}" != 1 ] && [ -f "$f" ]; then
    age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
    if [ "$age" -lt 21600 ]; then jq -c --argjson a "$age" --argjson f "$(disk_free_kb)" '. + {cached:true, ageSec:$a, freeKB:$f}' "$f"; return 0; fi
  fi
  disk_map_measure > "$f.$$" && mv -f "$f.$$" "$f"
  jq -c '. + {cached:false, ageSec:0}' "$f"
}

disk_map_print() {
  jq -r --arg home "$HOME" '
    def gb: . / 1048576 * 10 | round / 10 | tostring + " GB";
    "Data volume: \(.dataKB | gb) used, measured \(.measuredKB | gb), rest \(.restKB | gb) (system data, \(.snapshots) local snapshots, other users, swap)",
    (.nodes[] | "  \(.kb | gb | (" " * (9 - length)) + .)  \(.path | sub("^" + $home; "~"))\(if .kind != "" then "  [" + .kind + "]" else "" end)"),
    (if (.runtimes | length) > 0 then "Simulator runtimes:", (.runtimes[] | "  \(.kb | gb)  \(.name)") else empty end),
    (if (.bigFiles | length) > 0 then "Files of 2 GB and more:", (.bigFiles[] | "  \(.kb | gb)  \(.path | sub("^" + $home; "~"))") else empty end)'
}

disk_main() {
  local refresh=0 a
  case "${1:-}" in
    free) shift; disk_free_main "$@"; return ;;
    clear) shift; disk_clear_main "$@"; return ;;
    old-worktrees) local x sc=claude; for x in "${@:2}"; do case "$x" in --json) ;; --named) sc=named ;; *) die "Usage: deploys disk old-worktrees [--named] [--json]" ;; esac; done
      if [ "${json:-0}" = 1 ]; then disk_old_worktrees "$sc" | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {status:.[0], reason:.[1], path:.[2], repo:.[3]})'
      else disk_old_worktrees "$sc" | awk -F'\t' '{printf "%-9s %-14s %s\n", $1, $2, $3}'; fi; return ;;
    map) shift; local rf=0 x; for x in "$@"; do case "$x" in --refresh) rf=1 ;; --json) ;; *) die "Usage: deploys disk map [--refresh] [--json]" ;; esac; done
         if [ "${json:-0}" = 1 ]; then disk_map "$rf"; else disk_map "$rf" | disk_map_print; fi; return ;;
    auto-all)
      case "${2:-}" in
        "") [ "$(disk_cfg .autoAll)" = true ] && echo on || echo off; return 0 ;;
        on|off) mkdir -p "$CONFIG_DIR"; [ -f "$CONFIG_DIR/disk.json" ] || echo '{}' > "$CONFIG_DIR/disk.json"
          jq --argjson v "$([ "$2" = on ] && echo true || echo false)" '.autoAll = $v | if $v then .auto = true else . end' "$CONFIG_DIR/disk.json" > "$CONFIG_DIR/disk.json.new" && mv -f "$CONFIG_DIR/disk.json.new" "$CONFIG_DIR/disk.json"
          [ "$2" = on ] && echo "On: once a day, and when space runs low, the perf agent also deletes old Claude transcripts, unused worktrees (changes and .env backed up) and node_modules of idle projects." || echo "Off: those go only by click."
          return 0 ;;
        *) die "Usage: deploys disk auto-all [on|off]" ;;
      esac ;;
    transcript-days)
      if [ -z "${2:-}" ]; then disk_transcript_days; return 0; fi
      [[ "$2" =~ ^[0-9]+$ ]] && [ "$2" -ge 1 ] && [ "$2" -le 365 ] || die "Usage: deploys disk transcript-days <1-365>"
      mkdir -p "$CONFIG_DIR"; [ -f "$CONFIG_DIR/disk.json" ] || echo '{}' > "$CONFIG_DIR/disk.json"
      jq --argjson d "$2" '.transcriptDays = $d' "$CONFIG_DIR/disk.json" > "$CONFIG_DIR/disk.json.new" && mv -f "$CONFIG_DIR/disk.json.new" "$CONFIG_DIR/disk.json"
      echo "Claude Code transcripts older than $2 days now go with disk free."; return 0 ;;
    schedule) shift; disk_schedule "$@"; return ;;
    tick) disk_tick; return ;;
  esac
  for a in "$@"; do case "$a" in --refresh) refresh=1 ;; --json) ;; *) die "Usage: deploys disk [--refresh] [--json] | disk free [--yes] | disk schedule on|off|status" ;; esac; done
  if [ "${json:-0}" = 1 ]; then disk_report "$refresh"; else disk_report "$refresh" | disk_print; fi
}
