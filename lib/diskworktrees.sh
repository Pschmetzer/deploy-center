# shellcheck shell=bash
# lib/diskworktrees.sh — the worktree and git-history parts of `deploys disk` (lib/disk.sh): finished and unused
# Claude worktrees, retiring one with its backups, and repositories whose history was packed many times. Moved out of
# lib/disk.sh to keep it under its line ceiling (scripts/check-size.sh); sourced by deploys right after it.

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
  # A worktree of the same name retired earlier keeps its backup: the ref and the folder get a number.
  # The folder is made here (mkdir without -p fails when it is there), so two retirements at once never share a name.
  local b="$name" i=1
  mkdir -p "$DISK_DIR/backup" && chmod 700 "$DISK_DIR/backup" || return 1
  while git -C "$repo" rev-parse -q --verify "refs/deploy-center/backup/$name" >/dev/null 2>&1 || ! mkdir "$DISK_DIR/backup/$name" 2>/dev/null; do
    i=$(( i + 1 )); name="$b-$i"
    [ "$i" -le 1000 ] || return 1
  done
  if [ -n "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ]; then
    before="$(git -C "$repo" rev-parse -q --verify refs/stash 2>/dev/null || true)"
    git -C "$wt" stash push -u -q -m "deploy-center backup of $(basename "$wt")" || return 1
    local now; now="$(git -C "$repo" rev-parse -q --verify refs/stash 2>/dev/null || true)"
    [ -n "$now" ] && [ "$now" != "$before" ] || return 1
    git -C "$repo" update-ref "refs/deploy-center/backup/$name" "$now" "" || return 1   # "": only if it is new
    git -C "$repo" stash drop -q "stash@{0}" >/dev/null 2>&1 || true
  fi
  ign="$(cd "$wt" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard 2>/dev/null | grep -Ev "$DISK_REBUILD_RE" || true)"
  if [ -n "$ign" ]; then
    kb="$(cd "$wt" && printf '%s\n' "$ign" | tr '\n' '\0' | xargs -0 du -ck 2>/dev/null | tail -n 1 | cut -f1)"
    [ "${kb:-0}" -le 51200 ] || return 1
    dest="$DISK_DIR/backup/$name"; mkdir -p "$dest" || return 1
    (cd "$wt" && printf '%s\n' "$ign" | while IFS= read -r f; do mkdir -p "$dest/$(dirname "$f")" && cp -pP "$f" "$dest/$f" || exit 1; done) || return 1
  fi
  # A worktree without ignored files leaves no empty folder behind.
  rmdir "$DISK_DIR/backup/$name" 2>/dev/null || true
  # Without --force: git looks once more, and keeps a worktree with anything changed or new since the backup.
  git -C "$repo" worktree remove "$wt" || return 1
  git -C "$repo" worktree prune 2>/dev/null || true
}

# Sum of du -sk over the paths on stdin, in KB (used by lib/disk.sh).
disk_sum_kb() { tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}'; }

# --- the one way the list steps of `disk free` and `disk clear caches` delete (lib/disk.sh) ----------------------------

# Whether <path> may be deleted: absolute, not a link, not the home folder, and its folder, with links and .. resolved,
# is <root> or inside it.
disk_rm_guard() {  # disk_rm_guard <path> <root>
  local p="$1" root dir home
  case "$p" in /?*/?*) ;; *) return 1 ;; esac
  case "$p/" in */../*|*/./*) return 1 ;; esac
  [ ! -L "$p" ] || return 1
  root="$(cd "$2" 2>/dev/null && pwd -P)" || return 1
  dir="$(cd "${p%/*}" 2>/dev/null && pwd -P)" || return 1
  case "$dir/" in "${root%/}"/*) ;; *) return 1 ;; esac
  home="$(cd "$HOME" && pwd -P)"
  [ "$dir/${p##*/}" != "$home" ]
}

# rm -rf for every path on stdin that passes disk_rm_guard and, when given, <check> <path>. Fails when one stayed
# although it should have gone.
disk_rm_list() {  # disk_rm_list <root> [<check>]
  local e rc=0
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    [ -e "$e" ] || [ -L "$e" ] || continue
    if ! disk_rm_guard "$e" "$1"; then echo "kept, not safe to delete: $e"; rc=1; continue; fi
    if [ -n "${2:-}" ] && ! "$2" "$e"; then echo "kept, changed since the list was made: $e"; continue; fi
    rm -rf -- "$e" || { echo "could not delete all of $e"; rc=1; }
  done
  return "$rc"
}

# A temp entry right before it goes: still this user's and still nothing in it changed for 3 days.
disk_tmp_still() {
  [ -n "$(find "$1" -maxdepth 0 -user "$(id -u)" -print 2>/dev/null)" ] && [ -z "$(find "$1" -mtime -3 -print -quit 2>/dev/null)" ]
}

# Deploy Center's own temp folders, with the git worktree record of a stopped run pruned.
disk_own_temp_rm() {
  local e gd rc=0
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    gd=""; [ ! -f "$e/wt/.git" ] || gd="$(sed -n 's/^gitdir: //p' "$e/wt/.git" 2>/dev/null)"
    printf '%s\n' "$e" | disk_rm_list "${TMPDIR:-/tmp}" || rc=1
    [ -z "$gd" ] || git -C "${gd%/worktrees/*}" worktree prune 2>/dev/null || true
  done < <(disk_own_list own-temp)
  return "$rc"
}

# Old Claude Code transcripts (disk_transcripts_old): packed into <config>/disk/backup/transcripts first, so a session
# can be brought back for 7 days; archives older than that go with the next run. No archive, no deletion.
disk_transcripts_retire() {
  local root="$HOME/.claude/projects" dir="$DISK_DIR/backup/transcripts" l f e
  [ ! -d "$dir" ] || find "$dir" -maxdepth 1 -type f -name 'transcripts-*.tar.gz' -mtime +6 -exec rm -f -- {} + 2>/dev/null
  l="$(disk_transcripts_old)"; [ -n "$l" ] || return 0
  mkdir -p "$dir" && chmod 700 "$dir" || { echo "transcripts kept: no backup folder"; return 1; }
  f="$dir/transcripts-$(date +%Y%m%d-%H%M%S)-$$"; e=1
  while [ -e "$f-$e.tar.gz" ]; do e=$((e + 1)); done   # never over an earlier archive
  f="$f-$e.tar.gz"
  # "./": project folders start with "-", which tar would read from the list as an option.
  (umask 077; while IFS= read -r e; do printf './%s\n' "${e#"$root"/}"; done <<<"$l" | tar -czf "$f" -C "$root" -T -) ||
    { rm -f -- "$f"; echo "transcripts kept: the backup failed"; return 1; }
  echo "transcripts packed into $f (bring back: tar -xzf <that file> -C ~/.claude/projects)"
  printf '%s\n' "$l" | disk_rm_list "$root"
}
