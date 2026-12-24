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
# Sourced by deploys; uses die, journal_add, clean_cfg, clean_recent, DISK_DIR, disk_ignored_keep, disk_wt_cwds, disk_wt_used,
# disk_free_kb, disk_gb.
# shellcheck source=lib/netbound.sh
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone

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
  ! git_hidden_changes "$r" || { echo "changes git status does not show (skip-worktree, assume-unchanged)"; return; }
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
  l="$(cd "$r" && git -c core.quotePath=false ls-files --others --ignored --exclude-standard --directory 2>/dev/null | sed 's#/$##' | disk_ignored_keep || true)"
  [ -n "$l" ] || return 0
  kb="$(cd "$r" && printf '%s\n' "$l" | disk_sum_kb)"
  disk_kb_fits "$kb" $(( ${DEPLOYS_ARCHIVE_MAX_KEEP_MB:-200} * 1024 )) || return 1   # also when it could not be measured
  printf '%s\n' "$l"
}

# Whether every tag is on the remote and names the same object there: a tag of the same name elsewhere would be lost.
disk_tags_on_remote() {  # disk_tags_on_remote <repo> <remote>
  local here there
  here="$(git -C "$1" for-each-ref --format='%(objectname) %(refname)' refs/tags)" || return 1
  [ -n "$here" ] || return 0
  there="$(perl -e 'alarm shift; exec @ARGV' 120 git -C "$1" ls-remote --tags "$2" </dev/null)" || return 1
  [ -z "$(comm -23 <(printf '%s\n' "$here" | sort) <(printf '%s\n' "$there" | grep -v '\^{}$' | tr '\t' ' ' | sort))" ]
}

# What only this repository has, into a verified bundle: the commits of every ref (notes and others too) and those
# only the reflog still knows, as far as no remote branch has them. No bundle when there is nothing of its own.
disk_bundle_own() {  # disk_bundle_own <repo> <bundle>; prints the bundle's path when one was written
  local r="$1" b="$2" refs f c tips rc=0
  tips="$(git -C "$r" rev-list --reflog --not --all --parents 2>/dev/null |
    awk '{ c[$1] = 1; for (i = 2; i <= NF; i++) p[$i] = 1 } END { for (x in c) if (!(x in p)) print x }')"
  for c in $tips; do git -C "$r" update-ref "refs/deploy-center/reflog/$c" "$c" || rc=1; done
  refs="$(git -C "$r" for-each-ref --format='%(refname)' | grep -v '^refs/remotes/' |
    while IFS= read -r f; do [ -z "$(git -C "$r" rev-list -n 1 "$f" --not --remotes 2>/dev/null)" ] || printf '%s\n' "$f"; done)"
  if [ "$rc" = 0 ] && [ -n "$refs" ]; then
    mkdir -p "${b%/*}" && chmod 700 "${b%/*}" || rc=1
    # shellcheck disable=SC2086  # ref names have no spaces
    [ "$rc" != 0 ] || { git -C "$r" bundle create -q "$b" $refs --not --remotes </dev/null 2>/dev/null && git -C "$r" bundle verify -q "$b" >/dev/null 2>&1; } || rc=1
    # Every ref with commits of its own must be in it.
    [ "$rc" != 0 ] || while IFS= read -r f; do git -C "$r" bundle list-heads "$b" "$f" 2>/dev/null | grep -q . || rc=1; done <<<"$refs"
    if [ "$rc" = 0 ]; then printf '%s' "$b"; else rm -f "$b"; fi
  fi
  for c in $tips; do git -C "$r" update-ref -d "refs/deploy-center/reflog/$c" 2>/dev/null || true; done
  return "$rc"
}

# Whether a process works in the folder, looked at right before it goes. Without the list it counts as in use.
disk_busy() {  # disk_busy <folder>
  local cwds p
  cwds="$(disk_wt_cwds)" || return 0
  p="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  disk_wt_used "$cwds" "$p"
}

# The candidates: "<kb>\t<path>\t<remote>" per checkout that may go.
disk_archive_list() {
  declare -F clean_cfg >/dev/null && declare -F clean_recent >/dev/null || return 0
  local days="${DEPLOYS_ARCHIVE_DAYS:-60}" r repo cwds url
  cwds="$(disk_wt_cwds)" || return 0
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
      printf '%s\t%s\t%s\n' "$(disk_kb "$repo")" "$repo" "$url"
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
  disk_tags_on_remote "$r" "$rem" || { echo "kept $r: tags not on $rem"; return 1; }
  keep="$(disk_archive_keep "$r")" || { echo "kept $r: over 200 MB of ignored files to keep"; return 1; }
  name="$(disk_archive_name "$r")"; dest="$DISK_DIR/backup/$name"
  if [ -n "$keep" ]; then disk_archive_save "$r" "$dest" "$keep" || { echo "kept $r: the backup failed"; return 1; }; fi
  disk_archive_gitlocal "$r" "$name" || { echo "kept $r: its git config and hooks could not be backed up"; return 1; }
  # Commits only the reflog still knows go into a bundle.
  local bundle
  bundle="$(disk_bundle_own "$r" "$DISK_DIR/backup/$name-$(date +%Y-%m-%d).bundle")" || { echo "kept $r: the bundle could not be written or verified"; return 1; }
  ! disk_busy "$r" || { echo "kept $r: a process works in it"; return 1; }
  br="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null || true)"; head="$(git -C "$r" rev-parse HEAD 2>/dev/null || true)"
  f="$(disk_archive_file)"; [ -f "$f" ] || echo '[]' > "$f"
  jq --arg n "$name" --arg p "$r" --arg u "$url" --arg b "$br" --arg h "$head" --argjson t "$(disk_now)" --arg k "$([ -n "$keep" ] && echo "$dest")" --arg bu "$bundle" \
    '. + [{name:$n, path:$p, remote:$u, branch:$b, commit:$h, time:$t, backup:(if $k == "" then null else $k end), bundle:(if $bu == "" then null else $bu end)}]' "$f" > "$f.$$" && mv -f "$f.$$" "$f" || return 1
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
        "$DISK_KB_JQ"'{deleted:false, id:"archive-projects", kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") | (.[0] | kbof) + {path:.[1], remote:.[2]}))}'
    else
      echo "Would archive $n projects, about $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 1): $(disk_archive_what). Nothing was deleted; add --yes."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s\n", gb($1), $2}'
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
  return "$rc"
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
  git_net clone -q "$u" "$p" </dev/null || die "Cloning $u failed; the record stays."
  # A repo copy's commits that were on no remote branch: from its bundle, over the cloned branches (the copy's state wins).
  if [ -n "$bu" ]; then
    [ -f "$bu" ] || die "Cloned to $p, but the bundle $bu with the local commits is missing; the record stays."
    git_net -C "$p" fetch -q --update-head-ok "$bu" '+refs/*:refs/*' </dev/null || die "Cloned to $p, but fetching $bu failed; the record stays."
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
