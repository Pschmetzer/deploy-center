# shellcheck shell=bash
# lib/diskworktrees.sh — the worktree and git-history parts of `deploys disk` (lib/disk.sh): finished and unused
# Claude worktrees, retiring one with its backups, and repositories whose history was packed many times. Moved out of
# lib/disk.sh to keep it under its line ceiling (scripts/check-size.sh); sourced by deploys right after it.

# The folders running processes work in. Fails when lsof fails: without the list every worktree would look unused.
disk_wt_cwds() {
  local raw
  raw="$(disk_lsof -d cwd -Fn)" || { echo "lsof failed: worktrees left alone." >&2; return 1; }
  printf '%s\n' "$raw" | sed -n 's/^n//p' | sort -u
}

# The folders of the Claude app sessions that are not archived. Each file is read on its own: a broken one must
# not hide the others. Fails when the search ran out of time: without the whole list an open session's worktree would go.
disk_wt_sessions() {
  local sd="${DEPLOYS_CLAUDE_SESSIONS_DIR:-$HOME/Library/Application Support/Claude/claude-code-sessions}"
  [ -d "$sd" ] || return 0
  local l rc=0; l="$(disk_find "$sd" -name 'local_*.json')" || rc=$?
  [ "$rc" != 124 ] || { echo "The Claude app sessions could not be listed in time: worktrees left alone." >&2; return 1; }
  [ -n "$l" ] || return 0
  # Both as written and with symlinks resolved, as git names a worktree.
  while IFS= read -r l; do jq -r 'select(.isArchived != true) | .cwd // empty' "$l" 2>/dev/null || true; done <<<"$l" |
    while IFS= read -r l; do printf '%s\n' "$l"; (cd -P "$l" 2>/dev/null && pwd -P) || true; done | sort -u
}

# Whether <worktree>, or a folder in it, is on the list (one folder per line).
disk_wt_used() {  # disk_wt_used <list> <worktree>
  DISK_W="$2" awk 'BEGIN { w = ENVIRON["DISK_W"] } $0 == w || index($0, w "/") == 1 { f = 1 } END { exit !f }' <<<"$1"
}


# Finished Claude worktrees (<repo>/.claude/worktrees/*) under the clean roots: the PR of its branch is merged on
# GitHub with exactly this HEAD (or HEAD is in origin/main), no uncommitted or untracked change, not locked, no
# process works in it, no Claude app session that is not archived has it as its folder, and no Claude Code transcript of it was written for DEPLOYS_WT_IDLE_DAYS (2) days. Only the
# worktree folder goes (git worktree remove); the branch and its commits stay. When gh fails for a repo, all of its
# worktrees stay. Prints "<path>\t<repo>" per worktree.
disk_done_worktrees() {  # disk_done_worktrees [named]: named = merged worktrees outside .claude/worktrees (by click)
  local scope="${1:-claude}"
  declare -F clean_cfg >/dev/null || return 0
  command -v gh >/dev/null 2>&1 || return 0
  local idle="${DEPLOYS_WT_IDLE_DAYS:-2}" cwds active r repo merged main wt head br locked esc rr
  cwds="$(disk_wt_cwds)" || return 0
  active="$(disk_wt_sessions)" || return 0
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
        if ! grep -qxF "$br"$'\t'"$head" <<<"$merged"; then
          [ -n "$main" ] && git -C "$repo" merge-base --is-ancestor "$head" "$main" 2>/dev/null || continue
        fi
        [ -z "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ] || continue
        ! git_hidden_changes "$wt" || continue
        disk_wt_used "$cwds" "$wt" && continue
        disk_wt_used "$active" "$wt" && continue
        esc="$HOME/.claude/projects/$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
        [ -d "$esc" ] && disk_found "$esc" -maxdepth 1 -name '*.jsonl' -mtime "-$idle" && continue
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
      packs="$({ disk_find "$repo/.git/objects/pack" -maxdepth 1 -name '*.pack' || true; } | wc -l | tr -d ' ')"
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
# Ignored files that come back by themselves. The names on the first line always do; dist, build, target, coverage,
# out and .output only next to a file that builds them (else they may hold the only copy of someone's data).
DISK_REBUILD_RE='(^|/)(node_modules|\.next|\.turbo|\.build|\.vercel|__pycache__|\.venv|venv|\.cache|\.parcel-cache)(/|$)|(^|/)(\.nuxt|\.svelte-kit|\.angular)/'
disk_has_manifest() {  # disk_has_manifest <folder>
  local f
  for f in package.json Cargo.toml pom.xml build.gradle build.gradle.kts settings.gradle Package.swift pyproject.toml setup.py CMakeLists.txt Makefile go.mod composer.json pubspec.yaml build.sh; do
    [ ! -f "$1/$f" ] || return 0
  done
  return 1
}
# The ignored paths on stdin (relative to the current folder) that would not come back.
disk_ignored_keep() {
  local all d built=$'\n'
  all="$(grep -Ev "$DISK_REBUILD_RE" || true)"
  [ -n "$all" ] || return 0
  # The folders that hold a dist, build, target, coverage, out or .output and also a manifest.
  while IFS= read -r d; do
    [ -z "$d" ] || ! disk_has_manifest "$d" || built="$built$d"$'\n'
  done < <(printf '%s\n' "$all" | awk -F/ '{ p = "."; for (i = 1; i <= NF; i++) { if ($i ~ /^(dist|build|target|coverage|out)$/ || ($i == ".output" && i < NF)) print p; p = p "/" $i } }' | sort -u)
  printf '%s\n' "$all" | DISK_B="$built" awk -F/ 'BEGIN { b = ENVIRON["DISK_B"] } { p = "."; for (i = 1; i <= NF; i++) { if (($i ~ /^(dist|build|target|coverage|out)$/ || ($i == ".output" && i < NF)) && index(b, "\n" p "\n")) next; p = p "/" $i } print }'
}
disk_old_worktrees() {  # disk_old_worktrees [named]: named = worktrees next to the projects (by click only)
  local scope="${1:-claude}"
  declare -F clean_cfg >/dev/null || return 0
  local days cwds active r repo rr wt br locked gd esc untr ign
  days="$(disk_transcript_days)"
  cwds="$(disk_wt_cwds)" || return 0
  active="$(disk_wt_sessions)" || return 0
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
        if disk_wt_used "$cwds" "$wt"; then k in-use; continue; fi
        if disk_wt_used "$active" "$wt"; then k session; continue; fi
        esc="$HOME/.claude/projects/$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
        if [ -d "$esc" ] && disk_found "$esc" -maxdepth 1 -name '*.jsonl' -mtime "-$days"; then k recent; continue; fi
        gd="$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || { k broken; continue; }
        if clean_recent "$wt" "$days"; then k recent; continue; fi
        if [ -n "$(git -C "$wt" ls-files -u 2>/dev/null | head -n 1)" ]; then k unfinished-merge; continue; fi
        if git_hidden_changes "$wt"; then k hidden-changes; continue; fi
        if [ -z "$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)" ]; then
          ign="$(cd "$wt" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard --directory 2>/dev/null | sed 's#/$##' | disk_ignored_keep | head -n 1 || true)"
          [ -n "$ign" ] && { printf 'go-dirty\tignored-files\t%s\t%s\n' "$wt" "$repo"; continue; }
          printf 'go-clean\tclean\t%s\t%s\n' "$wt" "$repo"; continue
        fi
        untr="$(cd "$wt" && git ls-files --others --exclude-standard -z 2>/dev/null | disk_sum0_kb || true)"
        disk_kb_fits "$untr" 204800 || { k big-untracked; continue; }
        printf 'go-dirty\tchanges\t%s\t%s\n' "$wt" "$repo"
      done 3< <(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
        /^worktree /{p=substr($0,10); b=""; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
        /^$/{ if (p!="") print p "\t" b "\t" l; p="" } END{ if (p!="") print p "\t" b "\t" l }')
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Changes `git status` does not show: a file marked skip-worktree or assume-unchanged (often a local config with
# credentials) that is on disk and differs from the index; deleting its folder loses them. A marked file that is not
# there (sparse checkout) or unchanged does not count. An index that cannot be listed counts: the folder stays.
git_hidden_changes() {  # git_hidden_changes <work tree>
  local d="$1" e mode oid now f
  git -C "$d" ls-files -v -s >/dev/null 2>&1 || return 0
  while IFS= read -r -d '' e; do   # "<tag> <mode> <object> <stage><tab><path>"
    f="${e#*$'\t'}"
    read -r _ mode oid _ <<<"${e%%$'\t'*}"
    [ "$mode" != 160000 ] || continue
    if [ -L "$d/$f" ]; then now="$(printf '%s' "$(readlink "$d/$f")" | git -C "$d" hash-object --stdin)"
    elif [ -e "$d/$f" ]; then now="$(git -C "$d" hash-object -- "$f" 2>/dev/null)"
    else continue; fi
    [ "$now" = "$oid" ] || return 0
  done < <(git -C "$d" ls-files -v -s -z 2>/dev/null | perl -0 -ne 'print if /^[Sa-z] /')
  return 1
}

# Back up what only this worktree has, then remove it. Fails (and keeps the worktree as it was) when a backup or
# the removal fails: the ignored files are checked and copied first, the changes are stashed last and come back
# when git refuses to remove the folder.
disk_retire_worktree() {  # disk_retire_worktree <worktree> <repo>
  local wt="$1" repo="$2" name dest ign kb sha="" tag n branch=""
  ! git_hidden_changes "$wt" || return 1   # no backup would hold them, and git removes them without a word
  name="$(basename "$repo")-$(basename "$wt")"
  # It becomes part of a ref name: what git refuses there (a space in a folder name) turns into "_".
  name="$(printf '%s' "$name" | tr ' ~^:?*[\\\t\n' '_' | sed 's/\.\./_/g; s/@{/_/g; s/^\./_/; s/\.$/_/; s/\.lock$/_lock/')"
  # A worktree of the same name retired earlier keeps its backup: the ref and the folder get a number.
  # The folder is made here (mkdir without -p fails when it is there), so two retirements at once never share a name.
  local b="$name" i=1
  mkdir -p "$DISK_DIR/backup" && chmod 700 "$DISK_DIR/backup" || return 1
  while git -C "$repo" rev-parse -q --verify "refs/deploy-center/backup/$name" >/dev/null 2>&1 || ! mkdir "$DISK_DIR/backup/$name" 2>/dev/null; do
    i=$(( i + 1 )); name="$b-$i"
    [ "$i" -le 1000 ] || return 1
  done
  dest="$DISK_DIR/backup/$name"
  # Looked at before the copy: a file that appears during it is not stashed away, git keeps the worktree for it.
  local dirty; dirty="$(git -C "$wt" status --porcelain 2>/dev/null | head -n 1)"
  # `deploys clean` takes only unchanged worktrees: one that changed since the scan stays, nothing is stashed.
  if [ -n "$dirty" ] && [ "${DISK_RETIRE_CLEAN:-0}" = 1 ]; then rmdir "$dest" 2>/dev/null; return 1; fi
  branch="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  ign="$(cd "$wt" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard 2>/dev/null | disk_ignored_keep || true)"
  if [ -n "$ign" ]; then
    kb="$(cd "$wt" && printf '%s\n' "$ign" | disk_sum_kb)"
    disk_kb_fits "$kb" 51200 || { rmdir "$dest" 2>/dev/null; return 1; }
    (cd "$wt" && printf '%s\n' "$ign" | while IFS= read -r f; do mkdir -p "$dest/$(dirname "$f")" && cp -pP "$f" "$dest/$f" || exit 1; done) || { disk_retire_discard "$wt" "$dest"; return 1; }
  fi
  if [ -n "$dirty" ]; then
    # The stash list is shared with the main checkout and every worktree: find the own entry by its tag.
    tag="deploy-center backup of $(basename "$wt") [$name $$-$RANDOM]"
    git -C "$wt" stash push -u -q -m "$tag" || { disk_retire_discard "$wt" "$dest"; return 1; }
    sha="$(git -C "$repo" stash list --format='%H %gs' 2>/dev/null | DISK_T="$tag" awk 'index($0, ENVIRON["DISK_T"]) { print $1; exit }')"
    [ -n "$sha" ] || return 1
    git -C "$repo" update-ref "refs/deploy-center/backup/$name" "$sha" "" || { disk_stash_back "$wt" "$sha"; return 1; }   # "": only if it is new
    n="$(git -C "$repo" stash list --format='%H' 2>/dev/null | awk -v s="$sha" '$1 == s { print NR - 1; exit }')"
    # The list can grow between the look and the drop: another stash that went instead of this one is put back.
    [ -z "$n" ] || disk_stash_drop "$repo" "$n" "$sha"
  fi
  # A worktree without ignored files leaves no empty folder behind.
  rmdir "$dest" 2>/dev/null || true
  # Without --force: git looks once more, and keeps a worktree with anything changed or new since the backup.
  # A worktree that stays leaves no copy or ref behind (every run would add one), unless its changes did not come back.
  if ! git -C "$repo" worktree remove "$wt"; then
    [ -z "$sha" ] || { disk_stash_back "$wt" "$sha" && git -C "$repo" update-ref -d "refs/deploy-center/backup/$name" "$sha"; } || return 1
    disk_retire_discard "$wt" "$dest"; return 1
  fi
  disk_backup_note "$repo" "$name" "$branch" "$sha" "$dest"
  git -C "$repo" worktree prune 2>/dev/null || true
}

# One line per saved worktree in <config>/disk/backups.tsv: time, repo, name, ref (- without stashed changes), branch,
# folder (- without copied files). `deploys disk backups` reads it, so a ref is found without knowing its repo.
# Tabs and newlines in a value would break the line: they become spaces.
disk_backup_note() {  # disk_backup_note <repo> <name> <branch> <stash sha> <dest>
  local ref="-" dest="-"
  [ -z "$4" ] || ref="refs/deploy-center/backup/$2"
  [ ! -d "$5" ] || dest="$5"
  [ "$ref$dest" != "--" ] || return 0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$(printf '%s' "$1" | tr '\t\n' '  ')" "$2" "$ref" "$(printf '%s' "${3:--}" | tr '\t\n' '  ')" "$dest" >> "$DISK_DIR/backups.tsv" 2>/dev/null || true
}

# Takes the entry at <n> off the stash list; when it turns out to be another one than <commit>, that one goes back.
disk_stash_drop() {  # disk_stash_drop <repo> <n> <stash commit>
  local got; got="$(LC_ALL=C git -C "$1" stash drop "stash@{$2}" 2>/dev/null | sed -n 's/^Dropped .*(\([0-9a-f]\{7,\}\)).*/\1/p' | tail -n 1)"
  [ -n "$got" ] && [ "$got" != "$3" ] || return 0
  git -C "$1" stash store -q -m "$(git -C "$1" log -1 --format=%s "$got" 2>/dev/null)" "$got" 2>/dev/null ||
    echo "Another stash was dropped and could not be put back: git -C $(printf '%q' "$1") stash store $got" >&2
}

# Put the stashed changes of a worktree that stays back into it.
disk_stash_back() {  # disk_stash_back <worktree> <stash commit>
  git -C "$1" stash apply -q --index "$2" >/dev/null 2>&1 || git -C "$1" stash apply -q "$2" >/dev/null 2>&1 ||
    { echo "Could not put the changes back. They are safe: git -C $(printf '%q' "$1") stash apply $2" >&2; return 1; }
}

# The copies a retirement just made go again, only when the worktree still has every one of them, byte for byte.
disk_retire_discard() {  # disk_retire_discard <worktree> <backup folder>
  local f
  while IFS= read -r -d '' f; do
    [ "$f" != "?" ] || return 0   # not all of them were listed
    cmp -s "$f" "$1/${f#"$2"/}" || return 0
  done < <(disk_find "$2" ! -type d -print0 2>/dev/null || printf '?\0')
  rm -rf -- "$2"
}

# Your own scratch folders (disk.json "scratchDirs": ["~/.cache/myproj-*", ...]; nothing without it): matching folders
# under the home folder untouched for transcriptDays days and not in use. Kept, and only shown in the log: a link, a
# path outside the home folder or in ~/Library, a folder a running process names or has a file open in, a live
# Postgres (postmaster.pid), a git work tree anywhere
# in it with changes, a stash or unpushed commits, a .env file. Prints one path per line.
disk_scratch_hold() {  # disk_scratch_hold <folder>: why it must stay, or nothing
  local g r e found rc=0 t="${DEPLOYS_DISK_FIND_SECS:-20}"
  # Bounded: a database folder with a huge number of files held these searches for days. Not searched to the end: it stays.
  found="$(disk_find_limited "$t" "$1" -name node_modules -prune -o -name .git -print)" || rc=$?
  [ "$rc" != 124 ] || { echo "too large to check in $t s"; return; }
  while IFS= read -r g; do
    [ -n "$g" ] || continue
    r="${g%/.git}"
    e="$(git -C "$r" status --porcelain 2>/dev/null)" || { echo "a git folder that cannot be read"; return; }
    [ -z "$e" ] && ! git_hidden_changes "$r" || { echo "git changes not pushed"; return; }
    [ -z "$(git -C "$r" rev-list -n 1 --all --not --remotes 2>/dev/null)" ] || { echo "git changes not pushed"; return; }
  done <<<"$found"
  rc=0
  found="$(disk_find_limited "$t" "$1" -name node_modules -prune -o \( -name .env -o -name '.env.*' -o -name '*.env' \) ! -name '*.example' ! -name '*.sample' ! -name '*.template' -print -quit)" || rc=$?
  if [ -n "$found" ]; then echo "a .env file"; elif [ "$rc" = 124 ]; then echo "too large to check in $t s"; fi
}
disk_scratch_list() {
  local pats days hreal pat d real ps_out open_out pid
  pats="$(disk_cfg '.scratchDirs[]?')"; [ -n "$pats" ] || return 0
  days="$(disk_transcript_days)"; hreal="$(cd "$HOME" && pwd -P)"
  ps_out="${DEPLOYS_DISK_PS-$(ps -Ao command= 2>/dev/null)}"
  if [ -n "${DEPLOYS_DISK_LSOF+x}" ]; then open_out="$DEPLOYS_DISK_LSOF"
  else open_out="$(disk_lsof -Fn -u "$(id -u)")" || { echo "scratch: the open files could not be listed (lsof), all kept" >&2; return 0; }; fi
  while IFS= read -r pat; do
    [ -n "$pat" ] || continue
    # shellcheck disable=SC2088  # a literal ~/ in disk.json, expanded here
    case "$pat" in "~/"*) pat="$HOME/${pat#\~/}" ;; esac
    # Only globbing, no word splitting: a pattern with spaces names one folder, never its parts.
    local matches oifs="$IFS"; IFS=''
    # shellcheck disable=SC2206  # the pattern expands here on purpose
    matches=($pat); IFS="$oifs"
    for d in "${matches[@]}"; do
      [ -d "$d" ] && [ ! -L "$d" ] || continue
      real="$(cd "$d" 2>/dev/null && pwd -P)" || continue
      disk_one_line "$real" || continue
      case "$real" in "$hreal"/?*) ;; *) echo "scratch: outside the home folder, kept: $d" >&2; continue ;; esac
      case "$real" in "$hreal"/Library|"$hreal"/Library/*|"$hreal"/.cache|"$hreal"/.cache/huggingface*) continue ;; esac
      ! disk_recent "$days" "$real" || continue
      if grep -qF -e "$d" -e "$real" <<<"$ps_out"; then echo "scratch: in use, kept: $d" >&2; continue; fi
      if grep -qF -e "$real/" -e "$d/" <<<"$open_out"; then echo "scratch: open file, kept: $d" >&2; continue; fi
      local pf live=0
      for pf in "$real/postmaster.pid" "$real"/*/postmaster.pid; do
        [ -f "$pf" ] || continue; pid="$(head -1 "$pf" 2>/dev/null)"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then live=1; fi
      done
      if [ "$live" = 1 ]; then echo "scratch: Postgres runs, kept: $d" >&2; continue; fi
      local hold; hold="$(disk_scratch_hold "$real")"
      [ -z "$hold" ] || { echo "scratch: $hold, kept: $d" >&2; continue; }
      printf '%s\n' "$real"
    done
  done <<<"$pats"
  return 0
}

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
  [ -n "$(find "$1" -maxdepth 0 -user "$(id -u)" -print 2>/dev/null)" ] && ! disk_recent 3 "$1"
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
