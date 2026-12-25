# shellcheck shell=bash
# lib/diskgitshare.sh — `deploys disk clear git-share [--yes] [--json]`: the local check's kept clones
# (<config>/prscheck/<repo>) borrow the git objects of the scan's full clone of the same repo (<config>/scan/repos)
# through git alternates, so the shared history is stored once. New clones borrow by themselves (prscheck_clone);
# this moves the ones made before.
#
# Per clone: skipped while a check runs (<repo>.lock) or the scan clone is partial or shallow. `git fsck
# --connectivity-only` must pass first; then the alternates file, `git repack -a -d -l` (the borrowed objects leave
# the local packs) and fsck again. When that fails: `git repack -a -d` without -l brings every object back into the
# clone, then the alternates file goes; when even that fails the clone is deleted (prscheck_clone clones it again).
# The scan clone a check clone borrows from is never removed by `disk free` (scan-mirrors). Borrowed are only objects
# the scan clone has; a branch the check fetches stays in the check clone.
# Sourced by deploys; uses die, journal_add, DISK_DIR, disk_free_kb, disk_gb, job_lock, prscheck_share_src, prscheck_alt_ok.

disk_gitshare_what() { echo "the local check's clones borrow the git history of the scan's clone of the same repo (git alternates), so it is stored once; nothing is lost, a failed check brings the objects back"; }

# "<check clone>\t<scan clone>" for every clone that does not borrow yet and could.
disk_gitshare_list() {
  local pd="${PRSCHECK_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/prscheck}" d src slug
  for d in "$pd"/*/; do
    d="${d%/}"; [ -d "$d/.git/objects" ] || continue
    [ ! -s "$d/.git/objects/info/alternates" ] || continue
    slug="${d##*/}"
    src="${SCAN_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/scan}/repos/$slug"
    [ -d "$src/.git/objects" ] && [ ! -f "$src/.git/shallow" ] || continue
    [ -z "$(git -C "$src" config --get remote.origin.promisor 2>/dev/null)" ] || continue
    printf '%s\t%s\n' "$d" "$src"
  done
  return 0
}

# Whether a pass of `deploys prs` works in the check clones: the pass itself (locks/prs) or a worker of speed mode
# (locks/prs.<owner>__<name>). <clone>.lock is no lock: it holds the hash of the lockfile that was installed.
disk_prs_busy() {  # disk_prs_busy [workers]
  local l; [ "${1:-}" = workers ] || ! job_locked "$CONFIG_DIR/locks/prs" || return 0
  for l in "$CONFIG_DIR"/locks/prs.*; do case "$l" in *.stale.*) ;; *) ! job_locked "$l" || return 0 ;; esac; done
  return 1
}
# One clone with the lock of the pass held, so none starts in it meanwhile; a pass that runs goes first.
disk_gitshare_locked() {  # <check clone> <scan clone>
  local rc=0 l="$CONFIG_DIR/locks/prs"; mkdir -p "$CONFIG_DIR/locks"
  job_lock "$l" || { echo "git-share: a check of the pull requests is running; $1 left alone"; return 1; }
  if disk_prs_busy workers; then echo "git-share: a check of the pull requests is running; $1 left alone"; rc=1; else disk_gitshare_one "$1" "$2" || rc=$?; fi
  job_unlock "$l"; return "$rc"
}

disk_gitshare_one() {  # <check clone> <scan clone>: 0 shared, 1 left as it was (or cloned again later)
  local d="$1" src="$2" alt="$1/.git/objects/info/alternates"
  git -C "$d" fsck --connectivity-only >/dev/null 2>&1 || { echo "git-share: $d fails fsck already; left alone"; return 1; }
  git -C "$src" fsck --connectivity-only >/dev/null 2>&1 || { echo "git-share: $src fails fsck; left alone"; return 1; }
  # The scan clone's gc must not drop an object the check clone borrows.
  git -C "$src" config gc.pruneExpire never || { echo "git-share: $src could not be told to keep its objects; left alone"; return 1; }
  mkdir -p "$d/.git/objects/info"
  printf '%s\n' "$(cd "$src/.git/objects" && pwd -P)" > "$alt"
  if git -C "$d" repack -a -d -l -q >/dev/null 2>&1 && git -C "$d" fsck --connectivity-only >/dev/null 2>&1; then return 0; fi
  echo "git-share: $d failed the check after sharing; taking its objects back"
  if git -C "$d" repack -a -d -q >/dev/null 2>&1 && rm -f "$alt" && git -C "$d" fsck --connectivity-only >/dev/null 2>&1; then return 1; fi
  echo "git-share: $d could not be repaired; deleted (the next check clones it again)"
  rm -rf "$d"; return 1
}

disk_gitshare_main() {
  local yes=0 a l d src before after n=0 ok=0 kb=0
  for a in "$@"; do case "$a" in git-share|--json) ;; --yes) yes=1 ;; *) die "Usage: deploys disk clear git-share [--yes] [--json]" ;; esac; done
  l="$(disk_gitshare_list)"
  if [ -n "$l" ]; then
    n="$(printf '%s\n' "$l" | wc -l | tr -d ' ')"
    kb="$(printf '%s\n' "$l" | while IFS=$'\t' read -r d _; do printf '%s\n' "$d/.git/objects"; done | disk_sum_kb)"
  fi
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --argjson n "$n" --arg kb "$kb" --arg w "$(disk_gitshare_what)" "$DISK_KB_JQ"'{deleted:false, id:"git-share", count:$n} + ($kb | kbof) + {what:$w}'
    else echo "Would share the git history of $n clones of the local check (their objects now: $(disk_gb "$kb") GB, most of it goes): $(disk_gitshare_what). Nothing was changed; add --yes."; fi
    return 0
  fi
  before="$(disk_free_kb)"
  if [ -n "$l" ]; then
    while IFS=$'\t' read -r d src <&3; do
      [ -n "$d" ] || continue
      disk_gitshare_locked "$d" "$src" && ok=$((ok+1))
    done 3<<<"$l"
  fi
  after="$(disk_free_kb)"
  local freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  ! declare -F journal_add >/dev/null || journal_add "disk" "git-share" "ok" "$ok of $n clones share" >/dev/null 2>&1 || true
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson n "$n" --argjson ok "$ok" --argjson fd "$freed" '{deleted:true, id:"git-share", count:$n, shared:$ok, freedKB:$fd}'
  else echo "git-share: $ok of $n clones now share their history, $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now."; fi
}

# Whether a scan clone lends its objects to a check clone (then it must stay).
disk_gitshare_lent() {  # <scan clone>
  local pd="${PRSCHECK_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/prscheck}" o f
  o="$(cd "$1/.git/objects" 2>/dev/null && pwd -P)" || return 1
  for f in "$pd"/*/.git/objects/info/alternates; do
    [ -f "$f" ] || continue
    grep -qxF -e "$o" -e "$1/.git/objects" "$f" && return 0
  done
  return 1
}
