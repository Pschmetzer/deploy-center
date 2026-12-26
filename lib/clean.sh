# shellcheck shell=bash
# lib/clean.sh — `deploys clean`: free disk space that old git worktrees hold.
#
#   deploys clean [--root <dir>]... [--days 2] [--worktrees] [--min-free <GB>] [--yes] [--json]
#   --confirmed    stdin lists what may go, one "kind<TAB>path<TAB>what" per line (as --json names them): nothing
#                  else is listed or deleted. The app sends what you confirmed.
#   deploys clean schedule on|off|status [--min-free 60] [--worktrees|--no-worktrees]
#                  a daily LaunchAgent that runs `clean --yes --docker`
#   deploys clean schedule worktrees on|off   merged worktrees go too, without a click: by the daily run and every
#                  few hours by the perf agent ("worktrees" and "worktreesEveryHours", default 4, in clean.json)
#   --docker       also Docker's build cache older than 3 days and dangling images (never containers, volumes or
#                  tagged images); skipped when Docker does not run. Set "docker": false in clean.json to leave it.
#
# Without --yes nothing is deleted: the report says what would go and how much space it frees.
# What it looks at: every git repo directly under a root (--root, or "roots" in clean.json) and its linked
# worktrees. The main checkout of a repo is never touched, and neither is a worktree changed in the last
# --days days (default 2: a session may still use it).
#
# Two kinds of cleanup, both regenerable or already on GitHub:
#   build output   node_modules, .next, .turbo, dist, build, .build, target, .vercel/output in an old worktree,
#                  only when git ignores the folder and tracks no file in it. `npm install` brings it back.
#   worktrees      (--worktrees) the whole worktree, when it has no uncommitted change and everything on it is
#                  in origin/main already (merged, squash merges too), so it went out with the next deploy.
#                  Removed with `git worktree remove` (no --force: git itself refuses a worktree with changes);
#                  the branch stays. Left alone: locked worktrees, a folder a running process works in, and the folder
#                  of a Claude app session that is not archived.
#
# clean.json in the config folder (optional): {"roots":["~/Code"],"days":2,"minFreeGB":60,"worktrees":true}
# minFreeGB is the default of `clean schedule on`; a run by hand cleans whatever the disk has free.
# Sourced by deploys; uses die, journal_add and CONFIG_DIR.

declare -F disk_find_limited >/dev/null || . "${BASH_SOURCE[0]%/*}/diskbound.sh"   # disk_found, disk_kb, disk_run_limited ...
CLEAN_DIRS="node_modules .next .turbo dist build .build target .vercel/output"

clean_cfg() {  # clean_cfg <jq path>: a value of clean.json, empty without one
  [ -f "$CONFIG_DIR/clean.json" ] || return 0
  jq -r "$1 // empty" "$CONFIG_DIR/clean.json" 2>/dev/null || true
}

clean_free_gb() { df -Pk "${1:-$HOME}" 2>/dev/null | awk 'NR==2{print int($4/1048576)}'; }

# A worktree counts as in use when, within <days> days, a commit or checkout happened there (its HEAD log),
# a top-level entry changed, or a file with uncommitted changes was saved. Not the index: a plain
# `git status` rewrites it, so looking would count as use.
clean_recent() {  # clean_recent <worktree> <days>
  local wt="$1" days="$2" gd f
  gd="$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  ! disk_found "$gd/logs/HEAD" "$gd/HEAD" -mtime "-$days" || return 0
  ! disk_found "$wt" -mindepth 1 -maxdepth 1 -mtime "-$days" -not -name node_modules -not -name .next -not -name .git || return 0
  local n=0
  # -z: names come as they are (without -z, git quotes and escapes non-ASCII names).
  while IFS= read -r -d '' f; do
    case "$f" in [RC]*|?[RC]*) IFS= read -r -d '' _ || true ;; esac   # a rename: the old name follows
    n=$((n + 1)); [ "$n" -le 200 ] || return 0   # so much open work is not looked through: in use
    ! disk_found "$wt/${f:3}" -maxdepth 0 -mtime "-$days" || return 0
  done < <(git -C "$wt" status --porcelain -z --untracked-files=all 2>/dev/null)
  return 1
}

# Everything on <head> is in <main>: an ancestor, or merging it into main changes nothing (a squash merge).
clean_merged() {  # clean_merged <repo> <main ref> <head>
  local r="$1" m="$2" h="$3" t
  git -C "$r" merge-base --is-ancestor "$h" "$m" 2>/dev/null && return 0
  # sed reads to the end: `head -n 1` could break the pipe on a very long list of conflicts.
  t="$(git -C "$r" merge-tree --write-tree "$m" "$h" 2>/dev/null | sed -n 1p)" || return 1
  [ -n "$t" ] && [ "$t" = "$(git -C "$r" rev-parse "$m^{tree}" 2>/dev/null)" ]
}

clean_backup_fits() {  # clean_backup_fits <worktree>: its ignored files fit into the backup (50 MB)
  declare -F disk_ignored_keep >/dev/null || return 0
  local ign kb
  ign="$(cd "$1" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard 2>/dev/null | disk_ignored_keep || true)"
  [ -n "$ign" ] || return 0
  kb="$(cd "$1" && printf '%s\n' "$ign" | disk_sum_kb)"
  disk_kb_fits "$kb" 51200
}

# Delete one folder only when it is what it says: absolute, inside the worktree, not a link, a known name.
clean_rm() {  # clean_rm <worktree> <relative dir>
  local wt="$1" rel="$2" t
  case "$wt" in /?*/?*) ;; *) return 1 ;; esac
  case " $CLEAN_DIRS " in *" $rel "*) ;; *) return 1 ;; esac
  t="$wt/$rel"
  [ -d "$t" ] && [ ! -L "$t" ] || return 1
  rm -rf -- "$t"
}

# With --confirmed, only an entry of that list ($only) counts; without it, every one.
clean_confirmed() { [ "$confirmed" = 0 ] || grep -qxF -- "$1"$'\t'"$2"$'\t'"$3" <<<"$only"; }

clean_main() {
  local roots=() days="" yes=0 wts=0 wtsonly=0 dock=0 minfree="" r confirmed=0 only=""
  # Looking must not count as use: git status would otherwise rewrite the index and make a worktree "recent".
  local GIT_OPTIONAL_LOCKS=0; export GIT_OPTIONAL_LOCKS
  [ "${1:-}" != schedule ] || { shift; clean_schedule "$@"; return; }
  # The daily LaunchAgent (it alone passes --auto-worktrees) has an upper time limit, as the perf agent's runs do.
  case " $* " in *" --auto-worktrees "*) if [ -z "${DEPLOYS_BG_LIMITED:-}" ] && [ -n "${SELF:-}" ]; then disk_run_limited --exec clean "$@"; fi ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --root) [ -n "${2:-}" ] || die_usage "--root needs a folder"; roots+=("$2"); shift 2 ;;
      --days) [[ "${2:-}" =~ ^[0-9]+$ ]] || die_usage "--days needs a number"; days="$2"; shift 2 ;;
      --min-free) [[ "${2:-}" =~ ^[0-9]+$ ]] || die_usage "--min-free needs a number of GB"; minfree="$2"; shift 2 ;;
      --worktrees) wts=1; shift ;;
      --auto-worktrees) [ "$(clean_cfg .worktrees)" != true ] || wts=1; shift ;;   # the daily run
      --only-worktrees) wts=1; wtsonly=1; shift ;;                               # the perf agent's run
      --docker) dock=1; shift ;;
      --yes) yes=1; shift ;;
      --confirmed) confirmed=1; only="$(cat)"; shift ;;
      --json) shift ;;
      *) die "Unknown option $1. Usage: deploys clean [--root <dir>]... [--days 2] [--worktrees] [--docker] [--min-free <GB>] [--yes] [--json] [--confirmed]" ;;
    esac
  done
  if [ ${#roots[@]} -eq 0 ]; then
    while IFS= read -r r; do [ -n "$r" ] && roots+=("${r/#\~/$HOME}"); done < <(clean_cfg '.roots[]?')
  fi
  [ ${#roots[@]} -gt 0 ] || die "No folder to clean. Name one: deploys clean --root ~/Code (or \"roots\" in $CONFIG_DIR/clean.json)"
  [ -n "$days" ] || days="$(clean_cfg .days)"; [ -n "$days" ] || days=2

  # Measured on the first root that is there ($HOME without one): a missing folder must not read as 0 GB free.
  local at="$HOME"
  for r in "${roots[@]}"; do [ ! -d "$r" ] || { at="$r"; break; }; done
  local free; free="$(clean_free_gb "$at")"
  if [ -n "$minfree" ] && [ "${free:-0}" -ge "$minfree" ]; then
    if [ "${json:-0}" = 1 ]; then printf '{"skipped":true,"freeGB":%s,"minFreeGB":%s,"items":[]}\n' "$free" "$minfree"
    else echo "${free} GB free (at least $minfree wanted): nothing to do."; fi
    return 0
  fi

  # One deleting run at a time: the daily one and the perf agent's may meet.
  local lock="$CONFIG_DIR/locks/clean.lock"
  if [ "$yes" = 1 ] && declare -F job_lock >/dev/null; then
    mkdir -p "$CONFIG_DIR/locks"
    job_lock "$lock" || { echo "A cleanup is running; try again in a few minutes." >&2; [ "${json:-0}" != 1 ] || echo '{"skipped":true,"busy":true,"items":[]}'; return 0; }
    trap_fn job_unlock "$lock"
  fi

  local items; items="$(mktemp)"
  # Folders that running processes work in (a dev server): their node_modules and build output stay.
  local cwds=""
  if declare -F disk_wt_cwds >/dev/null; then cwds="$(disk_wt_cwds)" || { rm -f "$items"; die "The running processes could not be listed (lsof); nothing was deleted."; }; fi
  # The folders of the Claude app sessions that are not archived: their worktrees stay, with no process in them too.
  local sessions=""
  if [ "$wts" = 1 ] && declare -F disk_wt_sessions >/dev/null; then
    sessions="$(disk_wt_sessions)" || wts=0
  fi
  local repo wt br lk head main kb d n_kept=0
  for r in "${roots[@]}"; do
    [ -d "$r" ] || { echo "Not a folder: $r" >&2; continue; }
    for repo in "$r"/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] || continue
      [ "$(git -C "$repo" worktree list 2>/dev/null | wc -l)" -gt 1 ] || continue
      main=""
      if [ "$wts" = 1 ]; then
        with_timeout "$(disk_secs "${DEPLOYS_GIT_FETCH_SECS:-}" 120)" git -C "$repo" fetch -q origin </dev/null 2>/dev/null || true
        main="$(git -C "$repo" rev-parse -q --verify origin/main 2>/dev/null || git -C "$repo" rev-parse -q --verify origin/master 2>/dev/null || true)"
      fi
      # The first entry is the main checkout: never touched.
      while IFS=$'\t' read -r wt br lk; do
        [ -d "$wt" ] || continue
        if clean_recent "$wt" "$days"; then n_kept=$((n_kept+1)); continue; fi
        if declare -F disk_wt_used >/dev/null && disk_wt_used "$cwds" "$wt"; then n_kept=$((n_kept+1)); continue; fi
        if [ "$wts" = 1 ] && clean_confirmed worktree "$wt" "$br" && [ -n "$main" ] && [ "$lk" != 1 ] && [ -z "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ] \
           && ! { declare -F git_hidden_changes >/dev/null && git_hidden_changes "$wt"; } \
           && ! { declare -F disk_wt_used >/dev/null && disk_wt_used "$sessions" "$wt"; }; then
          head="$(git -C "$wt" rev-parse HEAD 2>/dev/null)"
          # Ignored files that do not come back with a build (a test database, vendor/) over 50 MB: retiring would
          # refuse it (lib/diskworktrees.sh), so it is not offered; its build folders still go.
          # Detached: no branch keeps its commits, so "the same content as main" is not enough; they must be in main.
          if [ -n "$head" ] && clean_merged "$repo" "$main" "$head" && clean_backup_fits "$wt" \
             && { [ "$br" != "(detached)" ] || git -C "$repo" merge-base --is-ancestor "$head" "$main" 2>/dev/null; }; then
            printf 'worktree\t%s\t%s\t%s\t%s\n' "$(disk_kb "$wt")" "$repo" "$wt" "$br" >> "$items"; continue
          fi
        fi
        [ "$wtsonly" = 0 ] || continue
        for d in $CLEAN_DIRS; do
          [ -d "$wt/$d" ] && [ ! -L "$wt/$d" ] || continue
          clean_confirmed build "$wt" "$d" || continue
          git -C "$wt" check-ignore -q "$d" 2>/dev/null || continue
          [ -z "$(git -C "$wt" ls-files -- "$d" 2>/dev/null | head -n 1)" ] || continue
          kb="$(disk_kb "$wt/$d")"
          printf 'build\t%s\t%s\t%s\t%s\n' "$kb" "$repo" "$wt" "$d" >> "$items"
        done
      done < <(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
        /^worktree /{p=substr($0,10); b="(detached)"; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
        /^$/{ if (n++) print p "\t" b "\t" l; p="" } END{ if (p!="" && n++) print p "\t" b "\t" l }')
    done
  done

  local total_kb n_build n_wt done_kb=0 failed=0 kind kb2 rp p x
  total_kb="$(awk -F'\t' '{s+=$2} END{print s+0}' "$items")"
  n_build="$(awk -F'\t' '$1=="build"' "$items" | wc -l | tr -d ' ')"
  n_wt="$(awk -F'\t' '$1=="worktree"' "$items" | wc -l | tr -d ' ')"

  if [ "$yes" = 1 ]; then
    while IFS=$'\t' read -r kind kb2 rp p x; do
      if [ "$kind" = build ]; then
        clean_rm "$p" "$x" && done_kb=$((done_kb + ${kb2/\?/0})) || failed=$((failed+1))
      else
        # .env and other ignored files go to the backup folder first (git worktree remove deletes them); a worktree whose
        # backup fails stays.
        if declare -F disk_retire_worktree >/dev/null; then
          DISK_RETIRE_CLEAN=1 disk_retire_worktree "$p" "$rp" >/dev/null 2>&1 && done_kb=$((done_kb + ${kb2/\?/0})) || failed=$((failed+1))
        else
          git -C "$rp" worktree remove "$p" 2>/dev/null && done_kb=$((done_kb + ${kb2/\?/0})) || failed=$((failed+1))
        fi
      fi
    done < "$items"
    for r in "${roots[@]}"; do for repo in "$r"/*/; do [ -d "$repo/.git" ] && git -C "$repo" worktree prune 2>/dev/null; done; done
    [ "$dock" = 1 ] && [ "$(clean_cfg .docker)" != false ] && clean_docker
    journal_add cli clean live "Freed $((done_kb / 1048576)) GB: $n_build build folders, $n_wt worktrees, $failed failed" 2>/dev/null || true
  fi

  if [ "${json:-0}" = 1 ]; then
    jq -Rn --argjson yes "$yes" --argjson free "${free:-0}" --argjson freed "$done_kb" --argjson failed "$failed" --argjson kept "$n_kept" "$DISK_KB_JQ"'
      [inputs | split("\t") | {kind:.[0]} + (.[1] | kbof) + {repo:.[2], path:.[3], what:.[4]}] as $i |
      {deleted:($yes==1), freeGB:$free, totalKB:($i|map(.kb)|add // 0), freedKB:$freed, failed:$failed,
       keptRecent:$kept, items:$i}' < "$items"
    rm -f "$items"; [ "$failed" -eq 0 ]; return
  fi
  printf '%s GB free now. Worktrees left alone because they changed in the last %s days: %s\n' "${free:-?}" "$days" "$n_kept"
  awk -F'\t' '{s[$3]+=$2; n[$3]++} END{for (k in s) printf "  %7.1f GB  %3d  %s\n", s[k]/1048576, n[k], k}' "$items" | sort -rn | head -n 20
  printf 'Build folders: %s   Worktrees (merged, no changes): %s   Together: %.1f GB%s\n' "$n_build" "$n_wt" "$(awk -v k="$total_kb" 'BEGIN{print k/1048576}')" "$(disk_kb_note 2 < "$items")"
  if [ "$yes" = 1 ]; then
    printf 'Deleted: %.1f GB freed, %s could not be removed. %s GB free now.\n' "$(awk -v k="$done_kb" 'BEGIN{print k/1048576}')" "$failed" "$(clean_free_gb "$at")"
  else
    awk -F'\t' "$DISK_GB_AWK"' { printf "  would delete %s  %s%s\n", gb($2), $4, ($1 == "build" ? "/" $5 : "  (the whole worktree)") }' "$items"
    echo "Nothing was deleted. To delete: deploys clean --yes$([ "$wts" = 1 ] && echo " --worktrees")"
    [ "$wts" = 1 ] || echo "Whole worktrees that are merged and unchanged too: add --worktrees"
  fi
  rm -f "$items"
  [ "$failed" -eq 0 ]  # a folder that could not be removed makes the run fail (disk free counts it)
}

# Docker's build cache (older than 3 days) and dangling images: both come back on the next build. Never containers,
# volumes or tagged images, so a stopped database keeps its data. DEPLOYS_DOCKER_BIN lets tests use a fake.
clean_docker() {
  local d="${DEPLOYS_DOCKER_BIN:-docker}"
  command -v "$d" >/dev/null 2>&1 && disk_limit 15 "$d" info >/dev/null 2>&1 || { echo "Docker does not run: its cache was left alone."; return 0; }
  # A prune that fails (one already running, no permission) must not end the clean before its journal line and report.
  disk_docker_last "$d" builder prune -f --filter until=72h | sed 's/^/Docker build cache: /' || echo "Docker build cache: not pruned this time."
  disk_docker_last "$d" image prune -f | sed 's/^/Docker dangling images: /' || echo "Docker dangling images: not pruned this time."
}

CLEAN_LABEL="com.deploycenter.clean"
# clean.json "worktrees", keeping the rest of the file.
clean_set_worktrees() {  # clean_set_worktrees true|false
  local f="$CONFIG_DIR/clean.json" cur='{}'
  mkdir -p "$CONFIG_DIR"
  [ ! -f "$f" ] || cur="$(jq -c 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" || die "$f is not valid JSON."
  jq --argjson v "$1" '. + {worktrees: $v}' <<<"$cur" | atomic_write "$f"
}

clean_every_hours() { local h; h="$(clean_cfg .worktreesEveryHours)"; [[ "$h" =~ ^[1-9][0-9]*$ ]] || h=4; echo "$h"; }

# From perf tick: with "worktrees" on, merged worktrees go every few hours, detached so the tick does not wait.
clean_tick() {  # clean_tick <level green|yellow|red>
  [ "${1:-}" != red ] && [ "$(clean_cfg .worktrees)" = true ] && [ -n "$(clean_cfg '.roots[]?')" ] || return 0
  declare -F disk_detach >/dev/null || return 0
  local stamp="$CONFIG_DIR/clean-worktrees.stamp" now last
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge $(( $(clean_every_hours) * 3600 )) ] || return 0
  echo "$now" | atomic_write "$stamp"
  disk_detach "$CONFIG_DIR/clean.log" clean --yes --only-worktrees
}

clean_schedule() {
  local plist minfree log="$HOME/Library/Logs/DeployCenter-clean.log"
  plist="$(job_plist "$CLEAN_LABEL")"
  minfree="$(clean_cfg .minFreeGB)"; [ -n "$minfree" ] || minfree=60
  case "${1:-status}" in
    worktrees)
      case "${2:-}" in
        on) [ -n "$(clean_cfg '.roots[]?')" ] || die "Set the folders first: $CONFIG_DIR/clean.json {\"roots\":[\"~/Code\"]}"
            # A daily agent from before the switch does not look at it: install it again, with its own minimum.
            if [ -f "$plist" ] && ! grep -q -- '--auto-worktrees' "$plist"; then
              local oldmin; oldmin="$(sed -n 's#.*<string>--min-free</string><string>\([0-9]*\)</string>.*#\1#p' "$plist" | head -n 1)"
              clean_schedule on --min-free "${oldmin:-$minfree}" >/dev/null
            fi
            clean_set_worktrees true; echo "Merged worktrees are removed by the daily cleanup and every $(clean_every_hours) h by the perf agent."
            [ -f "$plist" ] || echo "The daily cleanup is off: deploys clean schedule on"
            [ -f "$HOME/Library/LaunchAgents/app.deploycenter.perf.plist" ] || echo "The perf agent is off: deploys perf install --yes" ;;
        off) clean_set_worktrees false; echo "Worktrees are not removed automatically." ;;
        *) die "Usage: deploys clean schedule worktrees on|off" ;;
      esac ;;
    on)
      shift; local wtflag=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --min-free) [[ "${2:-}" =~ ^[0-9]+$ ]] || die_usage "--min-free needs a number of GB"; minfree="$2"; shift 2 ;;
          --worktrees) wtflag=true; shift ;;
          --no-worktrees) wtflag=false; shift ;;
          *) die "Usage: deploys clean schedule on [--min-free 60] [--worktrees|--no-worktrees]" ;;
        esac
      done
      [ -n "$(clean_cfg '.roots[]?')" ] || die "Set the folders first: $CONFIG_DIR/clean.json {\"roots\":[\"~/Code\"]}"
      # job_on writes the PATH and DEPLOYS_* settings along: with launchd's bare PATH docker (and jq) are not found.
      job_on "$CLEAN_LABEL" @04:30 DeployCenter-clean clean --yes --docker --auto-worktrees --min-free "$minfree"
      # Without launchd job_on only printed a cron line: nothing runs yet.
      command -v launchctl >/dev/null 2>&1 || { [ -z "$wtflag" ] || clean_set_worktrees "$wtflag"; return 0; }
      [ -z "$wtflag" ] || clean_set_worktrees "$wtflag"
      echo "Daily at 04:30: build folders in old worktrees are deleted when less than $minfree GB are free. Log: $log"
      [ "$(clean_cfg .worktrees)" != true ] || echo "Merged worktrees go too, also every $(clean_every_hours) h by the perf agent." ;;
    off)
      job_off "$CLEAN_LABEL"; echo "The daily cleanup is off." ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        local gb=""; [ ! -f "$plist" ] || gb="$(sed -n 's#.*<string>--min-free</string><string>\([0-9]*\)</string>.*#\1#p' "$plist" | head -n 1)"
        jq -nc --argjson on "$([ -f "$plist" ] && echo true || echo false)" --arg gb "$gb" --argjson w "$([ "$(clean_cfg .worktrees)" = true ] && echo true || echo false)" \
          '{on:$on, minFreeGB:($gb | tonumber? // null), worktrees:$w}'; return
      fi
      if [ -f "$plist" ]; then echo "on: $(sed -n 's#.*<string>--min-free</string><string>\([0-9]*\)</string>.*#\1#p' "$plist" | head -n 1) GB minimum, log $log"; else echo "off"; fi
      if [ "$(clean_cfg .worktrees)" = true ]; then echo "merged worktrees: removed automatically (every $(clean_every_hours) h)"; fi ;;
    *) die "Usage: deploys clean schedule on|off|status|worktrees on|off [--min-free 60]" ;;
  esac
}
