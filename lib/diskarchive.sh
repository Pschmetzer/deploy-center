# shellcheck shell=bash
# lib/diskarchive.sh — idle projects that live on their remote anyway: archive them, and bring one back.
#
#   deploys disk clear archive-projects [--yes] [--json]   main checkouts under the clean roots untouched for
#                                                          DEPLOYS_ARCHIVE_DAYS (60) days whose every commit is pushed
#   deploys disk restore [<name>] [--json]                 clone one back, with its kept files (and the bundle of a
#                                                          repo copy, lib/diskcopies.sh); without a name the list
#
# A project goes only when nothing would be lost: it has a remote, every commit of every ref (branches, tags, stash,
# Deploy Center's backup refs) is on a remote-tracking branch of the remote that is recorded (origin, else the first),
# no submodules, no stash, no other worktree, nothing uncommitted or
# untracked, no process works in it. Before deletion the remote is fetched (--prune) and all of that checked again;
# a project whose fetch fails stays. Ignored files outside build output (.env, local databases; not node_modules,
# dist, .next …) are copied to <config>/disk/backup/<name>/ first (a project with more than 200 MB of them stays).
# <config>/disk/archived.json records name, path, remote, branch, commit and time. Never automatic: by click or --yes.
# Sourced by deploys; uses die, journal_add, clean_cfg, clean_recent, DISK_DIR, DISK_REBUILD_RE, disk_free_kb, disk_gb.

disk_archive_what() { echo "projects untouched for ${DEPLOYS_ARCHIVE_DAYS:-60} days whose every commit is on the remote, without stash, worktrees or changes; .env and other ignored files are kept in the backup folder first, the remote URL in archived.json. deploys disk restore <name> clones one back"; }
disk_archive_file() { printf '%s' "$DISK_DIR/archived.json"; }

# Why a checkout must stay, or nothing when it may go. Checks only what is here (no network).
disk_archive_block() {  # disk_archive_block <repo>
  local r="$1"
  local rem
  rem="$(git -C "$r" remote 2>/dev/null | head -n 1)"; git -C "$r" remote get-url origin >/dev/null 2>&1 && rem=origin
  [ -n "$rem" ] || { echo "no remote"; return; }
  # Submodules keep their own commits in .git/modules, which no check here looks at: such a project stays.
  [ ! -f "$r/.gitmodules" ] && [ ! -d "$r/.git/modules" ] || { echo "submodules"; return; }
  [ -z "$(git -C "$r" status --porcelain --untracked-files=all 2>/dev/null | head -n 1)" ] || { echo "uncommitted changes"; return; }
  ! git -C "$r" rev-parse -q --verify refs/stash >/dev/null 2>&1 || { echo "a stash"; return; }
  [ "$(git -C "$r" worktree list 2>/dev/null | wc -l | tr -d ' ')" = 1 ] || { echo "worktrees"; return; }
  # Pushed to the remote that is recorded and cloned back, not to some other one.
  [ -z "$(git -C "$r" rev-list --all --not --remotes="$rem" 2>/dev/null | head -n 1)" ] || { echo "commits not pushed to $rem"; return; }
  [ -z "$(git -C "$r" ls-files --others --ignored --exclude-standard --directory 2>/dev/null | head -n 1)" ] || disk_archive_keep "$r" >/dev/null || { echo "over 200 MB of ignored files to keep"; return; }
  return 0
}

# The ignored entries to keep (outside build output), one per line; fails when they are over the limit.
disk_archive_keep() {  # disk_archive_keep <repo>
  local r="$1" l kb
  l="$(cd "$r" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard --directory 2>/dev/null | sed 's#/$##' | grep -Ev "$DISK_REBUILD_RE" || true)"
  [ -n "$l" ] || return 0
  kb="$(cd "$r" && printf '%s\n' "$l" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}')"
  [ "${kb:-0}" -le $(( ${DEPLOYS_ARCHIVE_MAX_KEEP_MB:-200} * 1024 )) ] || return 1
  printf '%s\n' "$l"
}

# The candidates: "<kb>\t<path>\t<remote>" per checkout that may go.
disk_archive_list() {
  declare -F clean_cfg >/dev/null && declare -F clean_recent >/dev/null || return 0
  local days="${DEPLOYS_ARCHIVE_DAYS:-60}" r repo cwds url
  cwds="$(lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | sort -u)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] && [ ! -L "$repo" ] || continue
      case "$repo" in */.claude/worktrees/*) continue ;; esac
      clean_recent "$repo" "$days" && continue
      [ -z "$(disk_archive_block "$repo")" ] || continue
      printf '%s\n' "$cwds" | grep -qxF "$(cd "$repo" && pwd -P)" && continue
      printf '%s\n' "$cwds" | grep -qF "$(cd "$repo" && pwd -P)/" && continue
      url="$(git -C "$repo" remote get-url origin 2>/dev/null || git -C "$repo" remote get-url "$(git -C "$repo" remote | head -n 1)" 2>/dev/null)"
      printf '%s\t%s\t%s\n' "$(du -sk "$repo" 2>/dev/null | cut -f1)" "$repo" "$url"
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# A name for the backup folder and the record that no earlier archive has.
disk_archive_name() {  # disk_archive_name <repo>
  local b n i=1 f; b="$(basename "$1")"; n="$b"; f="$(disk_archive_file)"
  while [ -e "$DISK_DIR/backup/$n" ] || { [ -f "$f" ] && jq -e --arg n "$n" 'any(.[]; .name == $n)' "$f" >/dev/null 2>&1; }; do i=$(( i + 1 )); n="$b-$i"; done
  printf '%s' "$n"
}

# Copy the kept entries (disk_archive_keep) of a checkout to <dest>, a new folder for its owner only; on a failure
# nothing of it stays. A folder that is there already is another backup: it is never written into or removed.
disk_archive_save() {  # disk_archive_save <repo> <dest> <entries>
  local r="$1" dest="$2" keep="$3"
  mkdir -p "${dest%/*}" && chmod 700 "${dest%/*}" && mkdir "$dest" || return 1
  chmod 700 "$dest" || return 1
  (cd "$r" && printf '%s\n' "$keep" | while IFS= read -r f; do mkdir -p "$dest/$(dirname "$f")" && cp -pPR "$f" "$dest/$f" || exit 1; done) || { rm -rf "$dest"; return 1; }
}

# What a new clone does not bring back: the repository's config, info/ (exclude, sparse-checkout) and own hooks, into
# <config>/disk/git-local/<name>-<time>/. `disk restore` does not put them back (a hook would run by itself).
disk_archive_gitlocal() {  # disk_archive_gitlocal <repo> <name>
  local g="$1/.git" d h
  d="$DISK_DIR/git-local/$2-$(disk_now)"
  mkdir -p "$DISK_DIR/git-local" && chmod 700 "$DISK_DIR/git-local" && mkdir "$d" && chmod 700 "$d" || return 1
  cp -p "$g/config" "$d/" || return 1
  [ ! -d "$g/info" ] || cp -pR "$g/info" "$d/" || return 1
  for h in "$g/hooks"/*; do
    case "$h" in *.sample) continue ;; esac
    [ -e "$h" ] || continue
    mkdir -p "$d/hooks" && cp -pPR "$h" "$d/hooks/" || return 1
  done
  echo "git config, info and hooks of $1 are in $d"
}

# One project: fetch, check again, keep the ignored files, record it, delete the folder.
disk_archive_one() {  # disk_archive_one <repo> <remote url>
  local r="$1" url="$2" name dest keep rem br head f why
  case "$r" in /?*/?*) ;; *) return 1 ;; esac
  [ -d "$r/.git" ] && [ ! -L "$r" ] || return 1
  rem="$(git -C "$r" remote | head -n 1)"; git -C "$r" remote get-url origin >/dev/null 2>&1 && rem=origin
  perl -e 'alarm shift; exec @ARGV' 300 git -C "$r" fetch -q --prune "$rem" </dev/null || { echo "kept $r: fetching $rem failed"; return 1; }
  why="$(disk_archive_block "$r")"; [ -z "$why" ] || { echo "kept $r: $why"; return 1; }
  # Tags that the remote does not have would be lost with the folder.
  if [ -n "$(git -C "$r" tag -l | head -n 1)" ]; then
    [ -z "$(comm -23 <(git -C "$r" tag -l | sort) <(perl -e 'alarm shift; exec @ARGV' 120 git -C "$r" ls-remote --tags "$rem" </dev/null | sed -n 's#.*refs/tags/##p' | sed 's/\^{}$//' | sort -u))" ] || { echo "kept $r: tags not on $rem"; return 1; }
  fi
  keep="$(disk_archive_keep "$r")" || { echo "kept $r: over 200 MB of ignored files to keep"; return 1; }
  name="$(disk_archive_name "$r")"; dest="$DISK_DIR/backup/$name"
  if [ -n "$keep" ]; then disk_archive_save "$r" "$dest" "$keep" || { echo "kept $r: the backup failed"; return 1; }; fi
  disk_archive_gitlocal "$r" "$name" || { echo "kept $r: its git config and hooks could not be backed up"; return 1; }
  br="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null || true)"; head="$(git -C "$r" rev-parse HEAD 2>/dev/null || true)"
  f="$(disk_archive_file)"; [ -f "$f" ] || echo '[]' > "$f"
  jq --arg n "$name" --arg p "$r" --arg u "$url" --arg b "$br" --arg h "$head" --argjson t "$(disk_now)" --arg k "$([ -n "$keep" ] && echo "$dest")" \
    '. + [{name:$n, path:$p, remote:$u, branch:$b, commit:$h, time:$t, backup:(if $k == "" then null else $k end)}]' "$f" > "$f.$$" && mv -f "$f.$$" "$f" || return 1
  rm -rf -- "$r" || { echo "could not delete all of $r"; return 1; }
  echo "archived $r as $name ($url)"
}

disk_archive_main() {
  local yes=0 a l n kb before after freed rc=0 nd=0 kbi r url
  for a in "$@"; do case "$a" in archive-projects|--json) ;; --yes) yes=1 ;; *) die "Usage: deploys disk clear archive-projects [--yes] [--json]" ;; esac; done
  l="$(disk_archive_list)"
  n="$(printf '%s' "$l" | grep -c . || true)"
  kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$1} END{print s+0}')"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg w "$(disk_archive_what)" --arg l "$l" \
        '{deleted:false, id:"archive-projects", kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber? // 0), path:.[1], remote:.[2]}))}'
    else
      echo "Would archive $n projects, about $(disk_gb "$kb") GB: $(disk_archive_what). Nothing was deleted; add --yes."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' '{printf "  %7.1f GB  %s\n", $1/1048576, $2}'
    fi
    return 0
  fi
  mkdir -p "$DISK_DIR/backup"
  before="$(disk_free_kb)"
  if [ -n "$l" ]; then
    while IFS=$'\t' read -r kbi r url; do
      : "$kbi"
      if disk_archive_one "$r" "$url" >> "$DISK_DIR/free.log" 2>&1; then nd=$(( nd + 1 )); else rc=1; fi
    done <<<"$l"
  fi
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared archive-projects: $nd projects, $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" --argjson f "$freed" --argjson a "${after:-0}" --argjson c "$nd" --argjson n "${n:-0}" \
      '{deleted:true, id:"archive-projects", ok:$ok, freedKB:$f, freeKB:$a, count:$c, failed:($n - $c), steps:[]}'
  else echo "archive-projects: $nd of $n projects archived, $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now.$([ "$rc" = 0 ] || echo " Some stayed (log: $DISK_DIR/free.log).")"; fi
  return 0
}

# `deploys disk restore [<name>]`: without a name the archived projects; with one, clone it back to its folder, check
# out its branch and put the kept files back. The record goes once that worked; the backup folder stays.
disk_restore_main() {
  local name="" a f e p u b h k bu
  for a in "$@"; do case "$a" in --json) ;; -*) die "Usage: deploys disk restore [<name>] [--json]" ;; *) name="$a" ;; esac; done
  f="$(disk_archive_file)"
  if [ -z "$name" ]; then
    if [ "${json:-0}" = 1 ]; then if [ -f "$f" ]; then jq -c . "$f"; else echo '[]'; fi; return 0; fi
    [ -f "$f" ] && [ "$(jq 'length' "$f")" -gt 0 ] || { echo "No archived projects."; return 0; }
    jq -r '.[] | "\(.name)\t\(.path)\t\(.remote)"' "$f" | sed "s#\t$HOME#\t~#" | awk -F'\t' '{printf "%-24s %s  (%s)\n", $1, $2, $3}'
    echo "Bring one back: deploys disk restore <name>"; return 0
  fi
  e="$( [ -f "$f" ] && jq -c --arg n "$name" '[.[] | select(.name == $n)][0] // empty' "$f")"
  [ -n "$e" ] || die "No archived project named $name. deploys disk restore lists them."
  p="$(jq -r .path <<<"$e")"; u="$(jq -r .remote <<<"$e")"; b="$(jq -r '.branch // ""' <<<"$e")"; h="$(jq -r '.commit // ""' <<<"$e")"; k="$(jq -r '.backup // ""' <<<"$e")"; bu="$(jq -r '.bundle // ""' <<<"$e")"
  [ ! -e "$p" ] || die "$p is there already: move it away first."
  mkdir -p "$(dirname "$p")" || die "Could not create $(dirname "$p")."
  git clone -q "$u" "$p" </dev/null || die "Cloning $u failed; the record stays."
  # A repo copy's commits that were on no remote branch: from its bundle, over the cloned branches (the copy's state wins).
  if [ -n "$bu" ]; then
    [ -f "$bu" ] || die "Cloned to $p, but the bundle $bu with the local commits is missing; the record stays."
    git -C "$p" fetch -q --update-head-ok "$bu" '+refs/heads/*:refs/heads/*' '+refs/deploy-center/*:refs/deploy-center/*' </dev/null || die "Cloned to $p, but fetching $bu failed; the record stays."
    git -C "$p" reset -q --hard </dev/null || true
  fi
  if [ -n "$b" ] && [ "$(git -C "$p" symbolic-ref -q --short HEAD 2>/dev/null)" != "$b" ]; then
    git -C "$p" checkout -q "$b" 2>/dev/null || echo "Branch $b is not on the remote any more: $(git -C "$p" symbolic-ref -q --short HEAD 2>/dev/null || echo HEAD) is checked out."
  fi
  [ -z "$h" ] || git -C "$p" cat-file -e "$h^{commit}" 2>/dev/null || echo "Commit ${h:0:12} is not on the remote any more."
  if [ -n "$k" ] && [ -d "$k" ]; then cp -pPR "$k/." "$p/" || die "Cloned to $p, but putting the kept files back from $k failed."; fi
  jq --arg n "$name" 'map(select(.name != $n))' "$f" > "$f.$$" && mv -f "$f.$$" "$f"
  journal_add cli disk live "Restored $name" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc --arg n "$name" --arg p "$p" '{restored:true, name:$n, path:$p}'
  else echo "Restored $name to $p$([ -n "$k" ] && [ -d "$k" ] && echo ", with the kept files from $k")$([ -n "$bu" ] && echo ", and the local commits from $bu")."; fi
}
