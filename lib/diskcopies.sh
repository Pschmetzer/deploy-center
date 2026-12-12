# shellcheck shell=bash
# lib/diskcopies.sh — extra copies under the clean roots: second clones of a repository, and folders of old app copies.
#
#   deploys disk clear repo-copies [--yes] [--json]   a main checkout whose origin is that of another checkout under the
#                                                     roots; the newest-touched one is the main copy and always stays
#   deploys disk clear app-copies [--yes] [--json]    folders (depth 1 and 2) that hold only .app bundles; to the Trash
#
# repo-copies: a copy goes when nobody touched it for DEPLOYS_COPIES_DAYS (14) days, no process works in it, nothing is
# uncommitted or untracked, there is no stash (a stash blocks: a bundle would keep only its newest entry), no other
# worktree and no unfinished merge or rebase. Commits on no remote branch do not block: origin is fetched (--prune),
# then `git bundle create <config>/disk/backups/<name>-<date>.bundle <branches, tags, refs/deploy-center> --not
# --remotes` writes them, `git bundle verify` checks it, and the copy stays when either fails. Ignored files outside
# build output (.env) are copied to <config>/disk/backup/<name>/ as archive-projects does. archived.json gets the
# archive record plus "bundle" and "main"; `deploys disk restore <name>` clones origin and fetches the bundle back.
# app-copies: untouched for DEPLOYS_COPIES_DAYS days, no app of the folder runs (its path in `ps`), not /Applications or
# ~/Applications or inside them, no symlinked app. Moved to ~/.Trash (never rm); a folder on another volume stays.
# Both run by click or --yes, and in the daily automatic run when autoAll is on.
# Sourced by deploys; uses die, journal_add, clean_cfg, clean_recent, DISK_DIR, disk_now, disk_free_kb, disk_gb and
# disk_archive_keep, disk_archive_name, disk_archive_file, disk_archive_save (lib/diskarchive.sh).

disk_copies_ids() { echo "repo-copies app-copies"; }
disk_copies_days() { printf '%s' "${DEPLOYS_COPIES_DAYS:-14}"; }

disk_copies_what() {
  case "$1" in
    repo-copies) echo "extra clones of a repository under your project folders, untouched for $(disk_copies_days) days, without changes, stash or worktrees; the newest-touched copy stays. Commits on no remote branch go into a verified git bundle first, .env into the backup folder; deploys disk restore <name> brings one back" ;;
    app-copies) echo "folders under your project folders that hold only .app bundles (old app versions kept as a backup), untouched for $(disk_copies_days) days and not running; they go to the Trash" ;;
  esac
}

# A comparable form of a remote URL: git@host:a/b.git, ssh://git@host/a/b and https://host/a/b/ are the same.
disk_copies_norm() {
  printf '%s' "$1" | sed -E 's#^[a-z+]+://##; s#^[^@/]+@##; s#^([^/:]+):#\1/#; s#/+$##; s#\.git$##'
}

# When a checkout was last touched (epoch): HEAD, its reflog and the top-level entries but build output (not the
# index: any git status rewrites it).
disk_copies_touched() {  # disk_copies_touched <repo>
  perl -e 'my ($r) = @ARGV; my $m = 0; opendir(my $d, $r) or exit;
    my @e = map { "$r/$_" } grep { !/^(\.|\.\.|node_modules|\.next|\.git)$/ } readdir $d;
    for my $f ("$r/.git/HEAD", "$r/.git/logs/HEAD", @e) { my $t = (lstat $f)[9]; $m = $t if defined $t && $t > $m }
    print $m' "$1"
}

# The working directories of all processes, real paths, one per line.
disk_copies_cwds() { lsof -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | sort -u; }

# Every main checkout under the roots once (by real path): "<touched>\t<real path>\t<normalized origin>".
disk_copies_checkouts() {
  declare -F clean_cfg >/dev/null || return 0
  local r repo rp url
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] && [ ! -L "$repo" ] || continue
      case "$repo" in */.claude/worktrees/*) continue ;; esac
      rp="$(cd "$repo" 2>/dev/null && pwd -P)" || continue
      url="$(git -C "$rp" remote get-url origin 2>/dev/null)" || continue
      [ -n "$url" ] || continue
      printf '%s\t%s\t%s\n' "$(disk_copies_touched "$rp")" "$rp" "$(disk_copies_norm "$url")"
    done
  done < <(clean_cfg '.roots[]?')
}

# Why a copy must stay, or nothing. No network.
disk_copies_block() {  # disk_copies_block <repo>
  local r="$1" gd
  gd="$(git -C "$r" rev-parse --absolute-git-dir 2>/dev/null)" || { echo "not a git checkout"; return; }
  [ -z "$(git -C "$r" status --porcelain --untracked-files=all 2>/dev/null | head -n 1)" ] || { echo "uncommitted changes"; return; }
  ! git -C "$r" rev-parse -q --verify refs/stash >/dev/null 2>&1 || { echo "a stash"; return; }
  [ "$(git -C "$r" worktree list 2>/dev/null | wc -l | tr -d ' ')" = 1 ] || { echo "worktrees"; return; }
  git -C "$r" symbolic-ref -q HEAD >/dev/null || [ -z "$(git -C "$r" rev-list -n 1 HEAD --not --remotes 2>/dev/null)" ] || { echo "a detached HEAD with commits of its own"; return; }
  [ ! -e "$gd/MERGE_HEAD" ] && [ ! -d "$gd/rebase-merge" ] && [ ! -d "$gd/rebase-apply" ] || { echo "an unfinished merge or rebase"; return; }
  disk_archive_keep "$r" >/dev/null || { echo "over 200 MB of ignored files to keep"; return; }
  return 0
}

# The copies that may go: "<kb>\t<path>\t<main copy>".
disk_copies_repo_list() {
  local all days cwds t p u mp other
  days="$(disk_copies_days)"
  all="$(disk_copies_checkouts | sort -u -t$'\t' -k2,2)"
  [ -n "$all" ] || return 0
  cwds="$(disk_copies_cwds)"
  # Newest first within each origin: the first of a group is the main copy.
  all="$(printf '%s\n' "$all" | sort -t$'\t' -k3,3 -k1,1nr -k2,2)"
  while IFS=$'\t' read -r t p u; do
    [ -n "$p" ] || continue
    mp="$(printf '%s\n' "$all" | awk -F'\t' -v u="$u" '$3 == u { print $2; exit }')"
    [ -n "$mp" ] && [ "$mp" != "$p" ] || continue
    # Never a folder that holds another checkout (the main copy could be inside it).
    other="$(printf '%s\n' "$all" | awk -F'\t' -v p="$p/" 'index($2, p) == 1 { print; exit }')"
    [ -z "$other" ] || continue
    case "$mp/" in "$p"/*) continue ;; esac
    clean_recent "$p" "$days" && continue
    [ -z "$(disk_copies_block "$p")" ] || continue
    printf '%s\n' "$cwds" | grep -qxF "$p" && continue
    printf '%s\n' "$cwds" | grep -qF "$p/" && continue
    printf '%s\t%s\t%s\n' "$(du -sk "$p" 2>/dev/null | cut -f1)" "$p" "$mp"
  done <<<"$all"
  return 0
}

# One copy: fetch, check again, bundle what only it has, keep the ignored files, record it, delete the folder.
disk_copies_repo_one() {  # disk_copies_repo_one <repo> <main copy>
  local r="$1" mp="$2" why url name keep dest bundle="" br head f refs tl
  case "$r" in /?*/?*) ;; *) return 1 ;; esac
  [ -d "$r/.git" ] && [ ! -L "$r" ] && [ -d "$mp/.git" ] || { echo "kept $r: it or its main copy $mp is not there"; return 1; }
  url="$(git -C "$r" remote get-url origin 2>/dev/null)" || { echo "kept $r: no origin"; return 1; }
  perl -e 'alarm shift; exec @ARGV' 300 git -C "$r" fetch -q --prune origin </dev/null || { echo "kept $r: fetching origin failed"; return 1; }
  why="$(disk_copies_block "$r")"; [ -z "$why" ] || { echo "kept $r: $why"; return 1; }
  # Tags that point at pushed commits but are not on origin would be lost by name: they stay with the folder.
  tl="$(git -C "$r" for-each-ref --format='%(refname:strip=2)' refs/tags)"
  if [ -n "$tl" ]; then
    [ -z "$(comm -23 <(printf '%s\n' "$tl" | sort) <(perl -e 'alarm shift; exec @ARGV' 120 git -C "$r" ls-remote --tags origin </dev/null | sed -n 's#.*refs/tags/##p' | sed 's/\^{}$//' | sort -u))" ] || { echo "kept $r: tags not on origin"; return 1; }
  fi
  name="$(disk_archive_name "$r")"
  refs="$(git -C "$r" for-each-ref --format='%(refname)' refs/heads refs/deploy-center)"
  if [ -n "$refs" ] && [ -n "$(git -C "$r" rev-list $refs --not --remotes 2>/dev/null | head -n 1)" ]; then
    mkdir -p "$DISK_DIR/backups" && chmod 700 "$DISK_DIR/backups" || return 1
    bundle="$DISK_DIR/backups/$name-$(date +%Y-%m-%d).bundle"
    # Only refs with commits of their own: git refuses a bundle ref whose commit the remotes exclude.
    refs="$(printf '%s\n' "$refs" | while IFS= read -r f; do [ -z "$(git -C "$r" rev-list -n 1 "$f" --not --remotes 2>/dev/null)" ] || printf '%s\n' "$f"; done)"
    # shellcheck disable=SC2086  # ref names have no spaces
    git -C "$r" bundle create -q "$bundle" $refs --not --remotes </dev/null 2>/dev/null &&
      git -C "$r" bundle verify -q "$bundle" >/dev/null 2>&1 || { rm -f "$bundle"; echo "kept $r: the bundle could not be written or verified"; return 1; }
    # Every ref with commits of its own must be in it.
    while IFS= read -r f; do
      git -C "$r" bundle list-heads "$bundle" "$f" 2>/dev/null | grep -q . || { rm -f "$bundle"; echo "kept $r: $f is not in the bundle"; return 1; }
    done <<<"$refs"
  fi
  keep="$(disk_archive_keep "$r")" || { rm -f "$bundle"; echo "kept $r: over 200 MB of ignored files to keep"; return 1; }
  dest="$DISK_DIR/backup/$name"
  if [ -n "$keep" ]; then disk_archive_save "$r" "$dest" "$keep" || { rm -f "$bundle"; echo "kept $r: the backup failed"; return 1; }; fi
  disk_archive_gitlocal "$r" "$name" || { rm -f "$bundle"; echo "kept $r: its git config and hooks could not be backed up"; return 1; }
  br="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null || true)"; head="$(git -C "$r" rev-parse HEAD 2>/dev/null || true)"
  f="$(disk_archive_file)"; [ -f "$f" ] || echo '[]' > "$f"
  jq --arg n "$name" --arg p "$r" --arg u "$url" --arg b "$br" --arg h "$head" --argjson t "$(disk_now)" --arg k "$([ -n "$keep" ] && echo "$dest")" \
    --arg bu "$bundle" --arg m "$mp" \
    '. + [{name:$n, path:$p, remote:$u, branch:$b, commit:$h, time:$t, backup:(if $k == "" then null else $k end),
           bundle:(if $bu == "" then null else $bu end), kind:"repo-copy", main:$m}]' "$f" > "$f.$$" && mv -f "$f.$$" "$f" || return 1
  rm -rf -- "$r" || { echo "could not delete all of $r"; return 1; }
  echo "deleted the copy $r as $name (main copy: $mp$([ -n "$bundle" ] && echo "; local commits in $bundle"))"
}

# The folders of app copies that may go: "<kb>\t<path>\t<apps, comma-separated>".
disk_copies_app_list() {
  declare -F clean_cfg >/dev/null || return 0
  local days r d rd e n apps ok procs a ar ap seen=""
  days="$(disk_copies_days)"
  procs="$(ps -axo args= 2>/dev/null)"
  ap="$(for a in "${DEPLOYS_DISK_APPS:-/Applications}" "$HOME/Applications"; do (cd "$a" 2>/dev/null && pwd -P) || printf '%s\n' "$a"; done)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for d in "$r"/*/ "$r"/*/*/; do
      d="${d%/}"
      [ -d "$d" ] && [ ! -L "$d" ] || continue
      case "$d" in *.app|*.app/*) continue ;; esac
      rd="$(cd "$d" 2>/dev/null && pwd -P)" || continue
      case "$seen" in *$'\n'"$rd"$'\n'*) continue ;; esac; seen="$seen"$'\n'"$rd"$'\n'
      ok=1
      while IFS= read -r a; do [ -n "$a" ] || continue; case "$rd/" in "$a"/*) ok=0 ;; esac; done <<<"$ap"
      [ "$ok" = 1 ] || continue
      apps=""
      for e in "$d"/* "$d"/.[!.]*; do
        [ -e "$e" ] || [ -L "$e" ] || continue
        n="${e##*/}"
        case "$n" in .DS_Store|.localized|Icon$'\r') continue ;; esac
        case "$n" in *.app) [ -d "$e" ] && [ ! -L "$e" ] || { ok=0; break; } ;; *) ok=0; break ;; esac
        ar="$(cd "$e" && pwd -P)"
        if printf '%s\n' "$procs" | grep -qF "$ar/Contents/" || printf '%s\n' "$procs" | grep -qF "$e/Contents/"; then ok=0; break; fi
        apps="$apps${apps:+,}$n"
      done
      [ "$ok" = 1 ] && [ -n "$apps" ] || continue
      [ -z "$(find "$d" -mtime "-$days" -print -quit 2>/dev/null)" ] || continue
      printf '%s\t%s\t%s\n' "$(du -sk "$d" 2>/dev/null | cut -f1)" "$d" "$apps"
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# Move one folder to the Trash under a name that is free there. Never across volumes (that would copy).
disk_copies_trash() {  # disk_copies_trash <folder>
  local d="$1" t="${DEPLOYS_TRASH_DIR:-$HOME/.Trash}" n i=1 b
  mkdir -p "$t" || return 1
  [ "$(df -P "$d" 2>/dev/null | awk 'NR == 2 {print $6}')" = "$(df -P "$t" 2>/dev/null | awk 'NR == 2 {print $6}')" ] || { echo "kept $d: not on the volume of the Trash"; return 1; }
  b="${d##*/}"; n="$b"
  while [ -e "$t/$n" ] || [ -L "$t/$n" ]; do i=$(( i + 1 )); n="$b $i"; done
  mv -- "$d" "$t/$n" || return 1
  echo "moved $d to the Trash as $n"
}

disk_copies_list() {
  case "$1" in repo-copies) disk_copies_repo_list ;; app-copies) disk_copies_app_list ;; esac
}

# The run for one id; also the step of the daily automatic run. Prints what happened; fails when something stayed.
disk_copies_run() {  # disk_copies_run <id>
  local l kb p x rc=0 days procs
  l="$(disk_copies_list "$1")"; [ -n "$l" ] || return 0
  days="$(disk_copies_days)"
  while IFS=$'\t' read -r kb p x; do
    : "$kb"; [ -n "$p" ] || continue
    case "$1" in
      repo-copies) disk_copies_repo_one "$p" "$x" || rc=1 ;;
      app-copies)  # checked again: nothing may have started or changed since the list
        procs="$(ps -axo args= 2>/dev/null)"   # in a variable: grep's own command line names the folder too
        if printf '%s\n' "$procs" | grep -qF "$p/" || printf '%s\n' "$procs" | grep -qF "$(cd "$p" && pwd -P)/"; then echo "kept $p: an app in it runs"; rc=1
        elif [ -n "$(find "$p" -mtime "-$days" -print -quit 2>/dev/null)" ]; then echo "kept $p: changed recently"; rc=1
        else disk_copies_trash "$p" || rc=1; fi ;;
    esac
  done <<<"$l"
  return "$rc"
}

disk_copies_main() {
  local id="" yes=0 a l n kb before after freed rc=0 nd lines
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) ;; repo-copies|app-copies) id="$a" ;; *) die "Usage: deploys disk clear repo-copies|app-copies [--yes] [--json]" ;; esac; done
  [ -n "$id" ] || die "Usage: deploys disk clear repo-copies|app-copies [--yes] [--json]"
  l="$(disk_copies_list "$id")"
  n="$(printf '%s' "$l" | grep -c . || true)"
  kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$1} END{print s+0}')"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --arg i "$id" --argjson k "$kb" --argjson n "${n:-0}" --arg w "$(disk_copies_what "$id")" --arg l "$l" \
        '{deleted:false, id:$i, kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") |
          {kb:(.[0] | tonumber? // 0), path:.[1]} + (if $i == "repo-copies" then {main:.[2]} else {apps:(.[2] | split(","))} end)))}'
    else
      echo "Would $([ "$id" = app-copies ] && echo "move to the Trash" || echo delete) $n folders, about $(disk_gb "$kb") GB: $(disk_copies_what "$id"). Nothing was deleted; add --yes."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' -v i="$id" '{printf "  %7.1f GB  %s  (%s%s)\n", $1/1048576, $2, (i == "repo-copies" ? "main copy: " : ""), $3}'
    fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  before="$(disk_free_kb)"
  lines="$(disk_copies_run "$id" </dev/null 2>&1)" || rc=1
  [ -z "$lines" ] || printf '%s\n' "$lines" >> "$DISK_DIR/free.log"
  nd="$(printf '%s' "$lines" | grep -cE '^(deleted the copy|moved) ' || true)"
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared $id: $nd folders, $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg i "$id" --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" --argjson f "$freed" --argjson a "${after:-0}" --argjson c "${nd:-0}" --argjson n "${n:-0}" --argjson t "$([ "$id" = app-copies ] && echo "$kb" || echo 0)" \
      '{deleted:true, id:$i, ok:$ok, freedKB:$f, freeKB:$a, count:$c, failed:($n - $c), trashedKB:$t, steps:[]}'
  else
    echo "$id: $nd of $n folders $([ "$id" = app-copies ] && echo "moved to the Trash (empty it to free the space)" || echo deleted), $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now.$([ "$rc" = 0 ] || echo " Some stayed (log: $DISK_DIR/free.log).")"
  fi
  return 0
}
