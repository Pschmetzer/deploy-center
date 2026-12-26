# shellcheck shell=bash
# lib/repos.sh — `deploys repos`: keep the local checkouts of your projects on top of origin.
#
#   deploys repos status [--no-fetch] [--json]   what each checkout is and what a sync would do (changes nothing)
#   deploys repos sync [--yes] [--json]          without --yes the same report; with --yes it does it
#   deploys repos unpushed [--json]              local branches, stashes, detached checkouts on no remote (changes nothing)
#   deploys repos last [--json]                  the result of the last run (repos-last.json), no git, no network
#   deploys repos schedule on|off|status         a LaunchAgent: `repos sync --yes` every 30 minutes and at login
#   deploys repos clean [--yes] [--json]         merged worktrees and branches (the daily cleanup, below); schedule on|off
#
# When sessions work in worktrees or in the cloud and merge through pull requests, the main checkout stays
# on an old branch and falls hundreds of commits behind. Per repo, after `git fetch origin` (stale refs are pruned once a sync has decided):
#   clean, on the default branch        -> fast-forward (git merge --ff-only), never a merge commit
#   clean, on a branch that is merged   -> switch to the default branch, fast-forward, delete the branch
#     (merged: its commits are in origin/<default>, or merging it there changes nothing (a squash merge),
#      or `gh` shows a merged pull request whose head is exactly this commit)
#   clean, branch gone on origin, every commit of it was pushed -> switch and fast-forward; the branch stays
#   clean, branch with commits of its own -> reported (ahead/behind), nothing changes
#   clean, a new branch without a commit yet -> the same: left as it is
#   changes, a conflict, a merge/rebase/cherry-pick running -> never touched, reported as "needs you"
# Never acted on: a repo whose fetch failed, a switch while the checkout was used in the last hour, git holds
# its index lock or a process or Claude session has its folder in it (worktrees under .claude/worktrees aside), a local default branch with commits of its own, and an update that would overwrite an
# ignored file (a local .env) that the new commit tracks.
# Linked worktrees: `git worktree prune`; a worktree with no changes, unused for a day, no process inside,
# not under .claude/worktrees (the Claude app manages those), whose branch is merged, is removed with `git worktree remove` (no --force) and its branch deleted.
# A deleted branch's commit is in the result and the journal: `git branch <name> <commit>` brings it back.
# Hooks are off for the switch and the merge (core.hooksPath): a background job must not run npm scripts.
#
# Which repos: repos.json in the config folder {"roots":["~/Code"],"repos":["~/x"],"skip":["name"]};
# without it the roots of clean.json; without that ~/Documents/Claude. A repo is a folder directly under a
# root with a .git folder (a linked worktree has a .git file and belongs to its main checkout); "depth": 2 looks
# one folder further down (~/Code/org/repo). "skip" takes names, paths and patterns ("archive-*").
# The last result goes to repos-last.json (the app and the MCP server read it).
# Sourced by deploys; uses die, journal_add, job_on, job_off, job_plist, lock_clear_stale and CONFIG_DIR.

REPOS_LABEL="com.deploycenter.repos"
REPOS_IDLE_MIN="${DEPLOYS_REPOS_IDLE_MIN:-1440}"   # a worktree used within this many minutes is left alone

repos_cfg() {  # repos_cfg <file> <jq path>
  [ -f "$CONFIG_DIR/$1" ] || return 0
  jq -r "$2 // empty" "$CONFIG_DIR/$1" 2>/dev/null || true
}

repos_find() {  # repos_find <folder> <depth>: folders with a .git folder, not looked into further
  local d
  for d in "$1"/*/; do
    d="${d%/}"
    if [ -d "$d/.git" ]; then echo "$d"
    elif [ "$2" -gt 1 ] && [ ! -e "$d/.git" ] && [ "${d##*/}" != node_modules ]; then repos_find "$d" $(($2 - 1)); fi
  done
}
repos_skipped() {  # repos_skipped <repo path> <skip pattern>...: a name or path, or a pattern like archive-*
  local d="$1" p b; shift
  for p in "$@"; do
    p="${p/#\~/$HOME}"
    [ "${d##*/}" != "$p" ] && [ "$d" != "$p" ] || return 0
    # ${x##pattern} leaves nothing when the pattern matches all of x (unquoted on purpose: it is a pattern).
    b="${d##*/}"
    [ -n "${b##$p}" ] && [ -n "${d##$p}" ] || return 0
  done
  return 1
}
repos_list() {  # one absolute repo path per line
  local roots=() r d skip=() depth
  while IFS= read -r r; do [ -n "$r" ] && roots+=("${r/#\~/$HOME}"); done < <(repos_cfg repos.json '.roots[]?')
  if [ ${#roots[@]} -eq 0 ] && [ -z "$(repos_cfg repos.json '.repos[]?')" ]; then
    while IFS= read -r r; do [ -n "$r" ] && roots+=("${r/#\~/$HOME}"); done < <(repos_cfg clean.json '.roots[]?')
    [ ${#roots[@]} -gt 0 ] || roots=("$HOME/Documents/Claude")
  fi
  while IFS= read -r r; do [ -z "$r" ] || skip+=("$r"); done < <(repos_cfg repos.json '.skip[]?')
  depth="$(repos_cfg repos.json '.depth')"; case "$depth" in [1-4]) ;; *) depth=1 ;; esac
  {
    for r in ${roots[@]+"${roots[@]}"}; do repos_find "$r" "$depth"; done
    repos_cfg repos.json '.repos[]?' | while IFS= read -r d; do d="${d/#\~/$HOME}"; [ -d "$d/.git" ] && echo "${d%/}"; done
  } | awk '!seen[$0]++' | while IFS= read -r d; do
    repos_skipped "$d" ${skip[@]+"${skip[@]}"} || echo "$d"
  done
}

declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
REPOS_N_JQ='def n(one; many): "\(.) \(if . == 1 then one else many end)"; '

declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone
repos_git() { git_net -c core.hooksPath=/dev/null -c advice.detachedHead=false "$@"; }

# A merge, rebase, cherry-pick, revert or bisect is running in this checkout.
repos_busy() {  # repos_busy <work tree>
  local gd; gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  [ -e "$gd/MERGE_HEAD" ] || [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ] || [ -e "$gd/CHERRY_PICK_HEAD" ] \
    || [ -e "$gd/REVERT_HEAD" ] || [ -e "$gd/BISECT_LOG" ]
}
# Uncommitted changes or untracked files (ignored files do not count); a failing status counts as dirty.
repos_dirty() {  # repos_dirty <work tree>
  local s; s="$(git -C "$1" status --porcelain 2>/dev/null)" || return 0
  [ -n "$s" ] || { declare -F git_hidden_changes >/dev/null && git_hidden_changes "$1"; }   # lib/diskworktrees.sh
}

# Everything on <commit> is in <base>: an ancestor, or merging it changes nothing (a squash merge).
repos_in_base() {  # repos_in_base <repo> <base ref> <commit>
  local t b
  git -C "$1" merge-base --is-ancestor "$3" "$2" 2>/dev/null && return 0
  t="$(git -C "$1" merge-tree --write-tree "$2" "$3" 2>/dev/null)" || return 1
  t="$(printf '%s\n' "$t" | head -n 1)"; b="$(git -C "$1" rev-parse "$2^{tree}" 2>/dev/null)"
  [ -n "$t" ] && [ "$t" = "$b" ]
}
# A merged pull request on GitHub whose head is exactly <commit> (gh, when it is there and signed in). The last
# 200 merged pull requests of a repo are read once per run (REPOS_PR_CACHE), not once per branch.
repos_pr_merged() {  # repos_pr_merged <repo> <branch> <commit> <base ref>: merged into that base, not into a feature branch
  [ "${DEPLOYS_REPOS_NO_GH:-}" = 1 ] && return 1
  [ -n "$2" ] && command -v gh >/dev/null 2>&1 || return 1
  local base="${4:-}"; base="${base#refs/remotes/}"; base="${base#origin/}"
  local c="${REPOS_PR_CACHE:-}"
  [ -n "$c" ] && [ -d "$c" ] || return 1
  if [ ! -f "$c/list" ]; then
    (cd "$1" && GH_PROMPT_DISABLED=1 perl -e 'alarm 30; exec @ARGV' gh pr list --state merged ${base:+--base "$base"} --limit 200 \
      --json headRefName,headRefOid -q '.[] | "\(.headRefName)\t\(.headRefOid)"' > "$c/list" 2>/dev/null) || : > "$c/list"
  fi
  grep -qxF "$2"$'\t'"$3" "$c/list" && return 0
  # A full list means older merged pull requests are not in it: ask for this branch, 20 times per repo at most.
  [ "$(grep -c . "$c/list")" -ge 200 ] || return 1
  if [ -f "$c/asked" ] && [ "$(grep -c . "$c/asked")" -ge 20 ]; then return 1; fi
  echo "$2" >> "$c/asked"
  (cd "$1" && GH_PROMPT_DISABLED=1 perl -e 'alarm 30; exec @ARGV' gh pr list --state merged ${base:+--base "$base"} --head "$2" \
    --json headRefOid -q '.[].headRefOid' 2>/dev/null) | grep -qxF "$3"
}
repos_merged() {  # repos_merged <repo> <base ref> <branch> <commit>
  repos_in_base "$1" "$2" "$4" || repos_pr_merged "$1" "$3" "$4" "$2"
}

# One of the folders on stdin is <dir> or inside it, not counting what is under <skip>.
repos_under() {  # repos_under <dir> [<skip>]
  awk -v d="$1" -v s="${2:-}" '($0 == d || index($0, d "/") == 1) && (s == "" || index($0 "/", s "/") != 1) { f = 1 } END { exit !f }'
}
# A process (a shell, an editor, a session) has its working folder inside <dir>.
repos_in_use() {  # repos_in_use <dir> [<subfolder that does not count>]
  [ "${DEPLOYS_REPOS_NO_LSOF:-}" = 1 ] && return 1
  command -v lsof >/dev/null 2>&1 || return 1
  # The working folders of every process, read once per repo (REPOS_CWDS), not once per worktree.
  # A list that did not come in time counts as "in use": without it every worktree would look free.
  local rc=0; [ -n "${REPOS_CWDS:-}" ] || REPOS_CWDS="$(disk_lsof -a -d cwd -Fn)" || rc=$?
  [ "$rc" != 124 ] || REPOS_CWDS="timeout"; REPOS_CWDS="${REPOS_CWDS:-none}"
  [ "$REPOS_CWDS" != timeout ] || return 0
  sed -n 's/^n//p' <<< "$REPOS_CWDS" | repos_under "$1" "${2:-}"
}
# Somebody works in the main checkout: a process or a running Claude session has its folder there. One in a
# worktree under .claude/worktrees is not in the way of a switch. No answer about the sessions counts as "yes".
repos_occupied() {  # repos_occupied <repo>
  local d live; d="$(cd "$1" && pwd -P)" || return 0
  repos_in_use "$d" "$d/.claude/worktrees" && return 0
  declare -F stranded_live_cwds >/dev/null || return 1
  live="$(STRANDED_STRICT=1 stranded_live_cwds)" || return 0
  repos_under "$d" "$d/.claude/worktrees" <<< "$live"
}
# A branch nothing happened on yet (only made, moved or fast-forwarded): a session's new branch, not a finished
# one. A checkout of origin's branch of the same name is not new.
repos_fresh_branch() {  # repos_fresh_branch <repo> <branch>
  local log
  [ "$(git -C "$1" config "branch.$2.merge" 2>/dev/null)" != "refs/heads/$2" ] || return 1
  log="$(git -C "$1" reflog show --format=%gs "refs/heads/$2" 2>/dev/null)" && [ -n "$log" ] || return 1
  ! grep -qv -e '^branch: Created from' -e '^Branch: renamed ' -e ': Fast-forward$' -e '^reset: moving to' -e '^rebase (finish)' <<< "$log"
}
# Used within REPOS_IDLE_MIN minutes: its HEAD log or a top-level entry changed. Not the index: looking
# (git status, git diff) may rewrite it, so the check itself would count as use.
repos_recent() {  # repos_recent <work tree>
  local gd; gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  disk_found "$gd/logs/HEAD" "$gd/HEAD" -mmin "-$REPOS_IDLE_MIN" ||
    disk_found "$1" -mindepth 1 -maxdepth 1 -mmin "-$REPOS_IDLE_MIN" -not -name .git -not -name node_modules -not -name .next
}

# An ignored file in the work tree that <target> tracks: a checkout would overwrite it without a word.
repos_clobbers() {  # repos_clobbers <repo> <target ref>
  local ign; ign="$(git -C "$1" ls-files -o -i --exclude-standard --directory 2>/dev/null || true)"
  [ -n "$ign" ] || return 1
  # --directory names an ignored folder once ("node_modules/"): a tracked path inside it counts too.
  local ch; ch="$(git -C "$1" diff --name-only --diff-filter=AMRC HEAD "$2" 2>/dev/null || true)"
  # Through the environment: the awk of a Mac refuses a newline in `-v`, so two ignored files meant "nothing".
  REPOS_IGNORED="$ign" awk '
    BEGIN { n = split(ENVIRON["REPOS_IGNORED"], l, "\n") }
    { for (i = 1; i <= n; i++) if ($0 == l[i] || (substr(l[i], length(l[i])) == "/" && index($0, l[i]) == 1)) { f = 1; exit } }
    END { exit !f }' <<< "$ch"
}
# The main checkout is in use: git holds its index lock, or it changed within the last hour.
repos_active() {  # repos_active <repo>
  local gd; gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  [ -e "$gd/index.lock" ] && return 0
  REPOS_IDLE_MIN=60 repos_recent "$1"
}

# No --prune here: the remote-tracking ref of a branch deleted on origin is what shows that every commit of it
# was pushed. repos_one prunes after a sync has decided (and not while a switch is still waiting).
# A read from origin that never asks anybody for anything: no terminal prompt, no askpass window (also not one
# set in core.askPass or by a credential manager), ssh in batch mode. It ends after <seconds>.
repos_remote() {  # repos_remote <seconds> <repo> <git arguments>...
  local t="$1" repo="$2"; shift 2
  GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="" SSH_ASKPASS="" GCM_INTERACTIVE=never \
    GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" \
    perl -e 'alarm shift; exec @ARGV' "$t" git -c core.askPass= -C "$repo" "$@" </dev/null
}
repos_fetch() {  # repos_fetch <repo>: git's message on stdout when it fails
  { repos_remote 60 "$1" fetch -q origin >/dev/null; } 2>&1
}

repos_gone() {  # repos_gone <repo> <refs/heads/name>: origin answered and does not have it
  local ls; ls="$(repos_remote 30 "$1" ls-remote --heads origin "$2" 2>/dev/null)" || return 1
  [ -z "$ls" ]
}

repos_default() {  # repos_default <repo>: main, master or what origin/HEAD names
  local h; h="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
  if [ -n "$h" ] && git -C "$1" rev-parse -q --verify "$h" >/dev/null; then echo "${h#origin/}"; return; fi
  for h in main master; do git -C "$1" rev-parse -q --verify "origin/$h" >/dev/null && { echo "$h"; return; }; done
  return 0   # none: an empty answer, not a failure (callers fall back to main)
}

# Out: one row per repo, fields split by \037 (a tab or other odd character in a folder name stays in its field): name path branch default state action behind ahead note worktrees
#   state  current | updated | switched | behind | merged | unmerged | diverged | detached | needs-hand | error | no-remote
repos_one() {  # repos_one <repo> <apply 0|1> <fetch 0|1>
  local repo="$1" apply="$2" fetch="$3" name br def base up="" upgone=0 st="" act="" note="" behind=0 ahead=0 wtn=0 head lr lb
  name="$(basename "$repo")"; REPOS_PR_CACHE="$(mktemp -d)"
  out() { rm -rf "$REPOS_PR_CACHE"; printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "$name" "$repo" "${br:-}" "${def:-}" "$st" "$act" "$behind" "$ahead" "$(printf '%s' "$note" | tr '\037\n' '  ')" "$wtn"; }
  git -C "$repo" remote get-url origin >/dev/null 2>&1 || { st=no-remote; note="no remote origin"; out; return; }
  br="$(git -C "$repo" symbolic-ref -q --short HEAD 2>/dev/null || true)"
  local fetched=1 ferr=""
  if [ "$fetch" = 1 ] && ! ferr="$(repos_fetch "$repo")" && ! { sleep 3; ferr="$(repos_fetch "$repo")"; }; then
    note="git fetch failed: $(printf '%s' "$ferr" | grep -v '^\s*$' | tail -n 1 | cut -c1-160); nothing done"; fetched=0
  fi
  def="$(repos_default "$repo" || true)"
  [ -n "$def" ] || { st=error; note="${note:+$note; }no origin/main or origin/master"; out; return; }
  base="origin/$def"
  # Gone on origin: the branch has an upstream, origin no longer has it (ls-remote answered), and its last known
  # remote-tracking ref is still here (fetch does not prune) to show what was pushed.
  local mref; mref="$( [ -z "$br" ] || git -C "$repo" config "branch.$br.merge" 2>/dev/null || true)"
  if [ -n "$br" ] && [ "$br" != "$def" ] && [ "$fetched" = 1 ] && [ -n "$mref" ]; then
    up="$(git -C "$repo" rev-parse -q --verify "refs/remotes/origin/${mref#refs/heads/}" 2>/dev/null || true)"
  fi
  lr="$(git -C "$repo" rev-list --left-right --count "$base...HEAD" 2>/dev/null || echo "0 0")"
  behind="$(printf '%s' "$lr" | awk '{print $1+0}')"; ahead="$(printf '%s' "$lr" | awk '{print $2+0}')"

  local hands_off=0 pc="" clean=1
  if [ "$fetched" = 0 ]; then
    st=error; apply=0
  elif repos_busy "$repo"; then
    st=needs-hand; hands_off=1; note="${note:+$note; }a merge, rebase or cherry-pick is running"
  elif [ -n "$(git -C "$repo" diff --name-only --diff-filter=U 2>/dev/null | head -n 1)" ]; then
    st=needs-hand; hands_off=1; note="${note:+$note; }conflicts"
  elif { pc="$(git -C "$repo" status --porcelain 2>/dev/null)" || clean=0; [ "$clean" = 0 ] || [ -n "$pc" ]; }; then
    local nm nu
    nu="$(printf '%s\n' "$pc" | grep -c '^??' || true)"; nm="$(printf '%s\n' "$pc" | grep -v '^??' | grep -c . || true)"
    local ex; ex="$(printf '%s\n' "$pc" | awk 'sub(/^\?\? /, "") && n++ < 3' | tr '\n' ' ' | sed 's/ $//')"   # awk reads to the end: head would end the pipe early (141)
    st=needs-hand; note="${note:+$note; }uncommitted changes ($nm changed, $nu untracked$([ -z "$ex" ] || echo ": $ex"))"
  elif [ -z "$br" ]; then
    st=detached; note="${note:+$note; }detached HEAD"
  elif [ "$br" = "$def" ]; then
    if [ "$behind" = 0 ]; then st=current; [ "$ahead" = 0 ] || { st=diverged; note="${note:+$note; }$ahead commit$([ "$ahead" = 1 ] || echo s) not on origin"; }
    elif [ "$ahead" != 0 ]; then st=diverged; note="${note:+$note; }$ahead own commit$([ "$ahead" = 1 ] || echo s), $behind behind: merge or rebase by hand"
    elif repos_clobbers "$repo" "$base"; then st=needs-hand; note="${note:+$note; }an ignored local file would be overwritten by $base"
    elif [ "$apply" = 1 ]; then
      if repos_git -C "$repo" merge -q --ff-only "$base" >/dev/null 2>&1; then st=updated; act="fast-forward $behind"; behind=0
      else st=error; note="${note:+$note; }fast-forward failed"; fi
    else st=behind; act="fast-forward $behind"; fi
  else
    head="$(git -C "$repo" rev-parse HEAD 2>/dev/null || true)"
    local keep=0 why=""
    if repos_fresh_branch "$repo" "$br"; then :   # merged by its commits, but the work has not started
    elif repos_merged "$repo" "$base" "$br" "$head"; then why="merged"
    elif [ -n "$up" ] && repos_gone "$repo" "$mref"; then upgone=1; fi
    if [ -n "$why" ]; then :
    elif [ "$upgone" = 1 ] && git -C "$repo" merge-base --is-ancestor "$head" "$up" 2>/dev/null; then why="gone"; keep=1
    fi
    # A local default branch with commits of its own is not switched to: that needs a person.
    lb="$(git -C "$repo" rev-parse -q --verify "refs/heads/$def" 2>/dev/null || true)"
    if [ -n "$why" ] && [ -n "$lb" ] && ! git -C "$repo" merge-base --is-ancestor "$lb" "$base" 2>/dev/null; then
      st=needs-hand; note="${note:+$note; }$br is done, but local $def has commits that are not on origin"
    elif [ -n "$why" ] && repos_clobbers "$repo" "$base"; then
      st=needs-hand; note="${note:+$note; }$br is done, but switching would overwrite an ignored local file"
    elif [ -n "$why" ] && [ "$apply" = 1 ] && repos_active "$repo"; then
      st=merged; act="switch to $def (waiting: used within the last hour)"
    elif [ -n "$why" ] && [ "$apply" = 1 ] && repos_occupied "$repo"; then
      st=merged; act="switch to $def (waiting: a session or a process works in it)"
    elif [ -n "$why" ]; then
      if [ "$apply" = 1 ]; then
        if repos_git -C "$repo" switch -q "$def" >/dev/null 2>&1 && repos_git -C "$repo" merge -q --ff-only "$base" >/dev/null 2>&1; then
          st=switched; act="switch to $def"; behind=0; ahead=0
          if [ "$keep" = 0 ] && git -C "$repo" branch -D "$br" >/dev/null 2>&1; then
            act="$act, deleted $br"; note="${note:+$note; }$br was at ${head:0:12} (git branch $br $head brings it back)"
          else note="${note:+$note; }$br kept (gone on origin, every commit was pushed)"; fi
        else st=error; note="${note:+$note; }switching to $def failed (checked out in another worktree?)"; fi
      else
        st=merged
        if [ "$keep" = 0 ]; then act="switch to $def, delete $br"; note="${note:+$note; }$br is merged"
        else act="switch to $def"; note="${note:+$note; }$br is gone on origin, every commit was pushed (kept)"; fi
      fi
    else
      st=unmerged; note="${note:+$note; }$br: $ahead own commit$([ "$ahead" = 1 ] || echo s), $behind behind $base"
    fi
  fi
  # A checkout in the middle of a merge or with conflicts is left completely alone, its worktrees too.
  [ "$hands_off" = 1 ] || wtn="$(repos_worktrees "$repo" "$base" "$apply")"
  # Stale remote-tracking refs go once a sync has decided; not while a switch waits (they show what was pushed).
  if [ "$apply" = 1 ] && [ "$hands_off" = 0 ] && [ "$st" != merged ]; then git -C "$repo" remote prune origin >/dev/null 2>&1 || true; fi
  out
}

# Linked worktrees that are done: no changes, idle, no process inside, merged. Prints how many went (or would go).
repos_worktrees() {  # repos_worktrees <repo> <base ref> <apply>
  local repo="$1" base="$2" apply="$3" n=0 wt b lk h
  local REPOS_CWDS=""
  [ "$apply" = 1 ] && git -C "$repo" worktree prune 2>/dev/null
  while IFS=$'\037' read -r wt b lk; do
    [ -d "$wt" ] && [ "$lk" = 0 ] || continue
    case "$wt" in */.claude/worktrees/*) continue ;; esac
    # Cheap checks first: git status in a big worktree takes a second, gh a round trip.
    repos_busy "$wt" && continue
    repos_recent "$wt" && continue
    h="$(git -C "$wt" rev-parse HEAD 2>/dev/null)" || continue
    if repos_in_base "$repo" "$base" "$h"; then repos_dirty "$wt" && continue
    else repos_dirty "$wt" && continue; repos_pr_merged "$repo" "$b" "$h" "$base" || continue; fi
    repos_in_use "$wt" && continue
    if [ "$apply" = 1 ]; then
      disk_retire_worktree "$wt" "$repo" >/dev/null 2>&1 || continue   # ignored files (.env, a local db) are copied to the backup folder first
      if [ -n "$b" ] && git -C "$repo" branch -D "$b" >/dev/null 2>&1; then
        journal_add cli repos live "worktree $wt removed, branch $b was at $h" 2>/dev/null || true
      fi
    fi
    n=$((n+1))
  done < <(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
    /^worktree /{p=substr($0,10); b=""; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
    /^$/{ if (n++) print p "\037" b "\037" l; p="" } END{ if (p!="" && n++) print p "\037" b "\037" l }')
  echo "$n"
}

repos_main() {
  local cmd="${1:-status}" apply=0 fetch=1 yes=0 only="" want=""
  [ $# -eq 0 ] || shift
  case "$cmd" in
    schedule) repos_schedule "$@"; return ;;
    clean) repos_clean "$@"; return ;;
    stranded|rescue) declare -F stranded_main >/dev/null || die "deploys repos $cmd needs lib/stranded.sh"
      if [ "$cmd" = stranded ]; then stranded_main "$@"; return; fi
      case "${1:-} $* " in "schedule "*) shift; stranded_schedule "$@" ;; *" --auto "*) stranded_auto "$@" ;; *) stranded_rescue "$@" ;; esac; return ;;
    unpushed) repos_unpushed "$@"; return ;;
    status|sync) ;;
    last)
      [ -f "$CONFIG_DIR/repos-last.json" ] || { [ "${json:-0}" = 1 ] && echo '{"ranAt":null,"repos":[]}' || echo "No run yet: deploys repos status"; return 0; }
      cat "$CONFIG_DIR/repos-last.json"; return 0 ;;
    *) die "Usage: deploys repos status [--no-fetch] [--only <state>] [--name <repo>] [--json] | repos sync [--yes] [--json] | repos unpushed [--json] | repos last | repos schedule on|off|status | repos stranded [--json] | repos rescue <folder> [--yes] | repos rescue --auto [--yes] | repos rescue schedule on|off|status | repos clean [--yes] | repos clean schedule on|off|status" ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;; --no-fetch) fetch=0 ;; --json) json=1 ;;
      --only) only="${2:-}"; shift
        case "$only" in current|updated|switched|behind|merged|unmerged|diverged|detached|needs-hand|error|no-remote) ;;
          *) die_usage "--only takes a state: needs-hand, behind, merged, unmerged, current, updated, switched, diverged, detached, no-remote or error" ;; esac ;;
      --name) want="${2:-}"; shift; [ -n "$want" ] || die_usage "--name needs the folder name of a repo" ;;
      *) die "Unknown option $1 for deploys repos $cmd" ;;
    esac; shift
  done
  if [ -n "$want" ] && ! repos_list | awk -v n="$want" '{ b = $0; sub(/.*\//, "", b) } b == n { f = 1 } END { exit !f }'; then
    die "No repo named $want (deploys repos status lists them)"
  fi
  [ "$cmd" = sync ] && [ "$yes" = 1 ] && apply=1
  mkdir -p "$CONFIG_DIR/locks"
  local lock="$CONFIG_DIR/locks/repos.lock"
  if ! job_lock "$lock"; then
    echo "Another repos run is going on; try again in a minute." >&2
    # For the app and scripts: the last result, marked busy, rather than nothing on stdout.
    if [ "${json:-0}" = 1 ]; then
      if [ -f "$CONFIG_DIR/repos-last.json" ]; then jq -c '. + {busy:true}' "$CONFIG_DIR/repos-last.json"
      else echo '{"ranAt":null,"busy":true,"repos":[]}'; fi
    fi
    return 0
  fi
  trap_fn job_unlock "$lock"
  local GIT_OPTIONAL_LOCKS=0; export GIT_OPTIONAL_LOCKS
  # A few repos at a time (each its own row file, joined in order): fetches wait on the network, not the Mac.
  local rows r i=0 par="${DEPLOYS_REPOS_PARALLEL:-6}" parts; rows="$(mktemp)"; parts="$(mktemp -d)"
  while IFS= read -r r; do
    [ -z "$want" ] || [ "${r##*/}" = "$want" ] || continue
    i=$((i+1)); printf '%s' "$r" > "$parts/$(printf '%05d' "$i").path"
    ( repos_one "$r" "$apply" "$fetch" > "$parts/$(printf '%05d' "$i")" ) &
    while [ "$(jobs -r | wc -l)" -ge "$par" ]; do sleep 0.2; done   # the next starts as soon as one is done
  done < <(repos_list)
  wait
  local f p
  for f in "$parts"/*.path; do
    [ -e "$f" ] || continue; p="$(cat "$f")"
    # A repo whose look failed half-way still gets its row instead of quietly dropping out of the report.
    if [ -s "${f%.path}" ]; then cat "${f%.path}"
    else printf '%s\037%s\037\037\037error\037\0370\0370\037could not be read (git failed)\0370\n' "$(basename "$p")" "$p"; fi
  done > "$rows"
  rm -rf "$parts"
  local res
  res="$(jq -Rn --argjson applied "$apply" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    [inputs | split("\u001f") | {name:.[0], path:.[1], branch:.[2], default:.[3], state:.[4], action:.[5],
      behind:(.[6]|tonumber), ahead:(.[7]|tonumber), note:.[8], worktrees:(.[9]|tonumber),
      needsHand:(.[4] as $s | ["needs-hand","diverged","error"] | index($s) != null)}] as $r |
    {ranAt:$at, applied:($applied==1), repos:$r,
     summary:{repos:($r|length), updated:([$r[]|select(.state=="updated" or .state=="switched")]|length),
       needsHand:([$r[]|select(.needsHand)]|length), unmerged:([$r[]|select(.state=="unmerged")]|length),
       worktrees:([$r[].worktrees]|add // 0)}}' < "$rows")"
  rm -f "$rows"; job_unlock "$lock" 2>/dev/null || true; trap_pop
  # A run over one repo is not "the last result": the app and the MCP server read that file as all of them.
  [ -n "$want" ] || { printf '%s\n' "$res" > "$CONFIG_DIR/repos-last.json.tmp" && mv -f "$CONFIG_DIR/repos-last.json.tmp" "$CONFIG_DIR/repos-last.json"; }
  if [ "$apply" = 1 ]; then
    local s; s="$(printf '%s' "$res" | jq -r "$REPOS_N_JQ"'.summary | "\(.updated) updated, \(.worktrees | n("worktree"; "worktrees")) removed, \(.needsHand) need you"')"
    printf '%s' "$res" | jq -r '.repos[] | select(.state=="switched" or .state=="updated") | "\(.name): \(.action)"' | while IFS= read -r r; do
      journal_add cli repos live "$r" 2>/dev/null || true
    done
    journal_add cli repos live "Repo upkeep: $s" 2>/dev/null || true
  fi
  # --only narrows what is shown, after the whole run; "needs-hand" is everything counted as "need you".
  local shown="$res"
  [ -z "$only" ] || shown="$(printf '%s' "$res" | jq -c --arg s "$only" '.repos |= map(select(if $s == "needs-hand" then .needsHand else .state == $s end))')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$shown"; return 0; fi
  printf '%s' "$shown" | jq -r '
    def icon: {current:"ok ", updated:"up ", switched:"up ", behind:"-> ", merged:"-> ", unmerged:".. ",
      detached:".. ", "no-remote":".. ", diverged:"!! ", "needs-hand":"!! ", error:"!! "}[.] // "   ";
    .repos[] | "\(.state|icon) \(.name)  [\(.branch // "-")]  \(.state)\(if .action != "" then "  " + .action else "" end)\(if .worktrees > 0 then "  worktrees: \(.worktrees)" else "" end)\(if .note != "" then "  (" + .note + ")" else "" end)"'
  printf '%s' "$res" | jq -r "$REPOS_N_JQ"'if .applied then .summary | "\(.repos | n("repo"; "repos")): \(.updated) updated, \(.worktrees | n("worktree"; "worktrees")) removed, \(.needsHand) need you."
    else .summary | "\(.repos | n("repo"; "repos")), \(.needsHand) need you. Nothing was changed. To do it: deploys repos sync --yes" end'
}

# Local branches with commits that are on no remote and not in origin's default branch: what a lost disk or
# a careless `git branch -D` would take. Reads the checkouts only (no fetch), changes nothing.
repos_unpushed() {
  local a r def b h n res rows wt
  for a in "$@"; do case "$a" in --json) json=1 ;; *) die "Usage: deploys repos unpushed [--json]" ;; esac; done
  rows="$(mktemp)"
  while IFS= read -r r; do
    # Stashes and detached checkouts are on no branch: counted on their own (branch "(stash)" and "(detached)").
    n="$(git -C "$r" rev-list --walk-reflogs --count refs/stash 2>/dev/null || echo 0)"
    [ "$n" = 0 ] || jq -nc --arg name "${r##*/}" --arg path "$r" --arg commit "$(git -C "$r" rev-parse refs/stash)" --argjson n "$n" \
      '{name:$name, path:$path, branch:"(stash)", commits:$n, commit:$commit}' >> "$rows"
    while IFS=' ' read -r h wt; do
      n="$(git -C "$r" rev-list --count "$h" --not --branches --remotes 2>/dev/null || echo 0)"
      [ "$n" = 0 ] || jq -nc --arg name "${r##*/}" --arg path "$wt" --arg commit "$h" --argjson n "$n" \
        '{name:$name, path:$path, branch:"(detached)", commits:$n, commit:$commit}' >> "$rows"
    done < <(git -C "$r" worktree list --porcelain 2>/dev/null | awk '/^worktree /{w=substr($0,10)} /^HEAD /{h=$2} /^detached$/{print h " " w}')
    # Most repos have nothing: one look for the whole repo before one per branch.
    [ -n "$(git -C "$r" rev-list -n 1 --branches --not --remotes 2>/dev/null)" ] || continue
    def="$(repos_default "$r" || true)"
    while IFS=$'\t' read -r b h; do
      n="$(git -C "$r" rev-list --count "$h" --not --remotes 2>/dev/null || echo 0)"
      [ "$n" != 0 ] || continue
      [ -z "$def" ] || ! repos_in_base "$r" "origin/$def" "$h" || continue
      jq -nc --arg name "${r##*/}" --arg path "$r" --arg branch "$b" --arg commit "$h" --argjson n "$n" \
        '{name:$name, path:$path, branch:$branch, commits:$n, commit:$commit}' >> "$rows"
    done < <(git -C "$r" for-each-ref --format='%(refname:short)%09%(objectname)' refs/heads/ 2>/dev/null)
  done < <(repos_list)
  res="$(jq -sc '{branches: .}' < "$rows")"; rm -f "$rows"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$res"; return 0; fi
  printf '%s' "$res" | jq -r 'if (.branches | length) == 0 then "Every commit of a local branch, stash or detached checkout is on a remote."
    else (.branches[] | "  \(.name)  [\(.branch)]  \(.commits) \(if .branch == "(stash)" then "stash\(if .commits == 1 then "" else "es" end) only here" else "commit\(if .commits == 1 then "" else "s" end) on no remote" end)"),
      "\(.branches | length) place\(if (.branches | length) == 1 then " holds" else "s hold" end) work that is only on this computer." end'
}

repos_schedule() {
  case "${1:-status}" in
    on)
      JOB_RUN_AT_LOAD=1 job_on "$REPOS_LABEL" 1800 deploys-repos repos sync --yes
      echo "Repo upkeep runs every 30 minutes and at login, at low priority. Log: ~/Library/Logs/deploys-repos.log" ;;
    off) job_off "$REPOS_LABEL"; echo "Repo upkeep schedule is off." ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        on_json [ -f "$(job_plist "$REPOS_LABEL")" ] | jq -c --slurpfile l <(cat "$CONFIG_DIR/repos-last.json" 2>/dev/null || true) '. + {last:($l[0] | if . then {ranAt, summary} else null end)}'; return
      fi
      if [ -f "$(job_plist "$REPOS_LABEL")" ]; then echo "on (every 30 minutes and at login)"; else echo "off"; fi
      [ ! -f "$CONFIG_DIR/repos-last.json" ] || jq -r '"last run \(.ranAt): \(.summary.repos) repos, \(.summary.needsHand) need you",
        (.repos[] | select(.state == "error") | "  failed: \(.name): \(.note)")' "$CONFIG_DIR/repos-last.json" 2>/dev/null || true ;;
    *) die "Usage: deploys repos schedule on|off|status" ;;
  esac
}

# ---- The daily cleanup: deploys repos clean [--yes] [--json] | repos clean schedule on|off|status ------------------
# What `repos sync` leaves: worktrees under .claude/worktrees (sync never touches them), merged local branches nobody
# has checked out. Per repo, after a fetch (no prune: a stale remote-tracking ref is what shows a gone branch was pushed):
#   a linked worktree goes (git worktree remove, no --force) when its branch is merged into origin/<default> or gone on
#   origin, and it has no uncommitted change, no commit on no remote, no merge or rebase running, no lock, no process
#   inside, no running Claude session (session files, `claude agents --json`) and no open (not archived) desktop
#   session, and was not touched for a day (an archived session's folder need not wait);
#   a local branch merged into origin/<default> that no worktree has checked out is deleted (its name and commit go to
#   repos-clean-branches.log, one journal line per repo);
#   then `git worktree prune`. With --yes the automatic rescue (`repos rescue --auto --yes`, when it is on) runs first,
#   so left-behind work is in a draft pull request before anything is looked at; a folder with changes is never removed.
# Without --yes nothing changes. The result goes to repos-clean-last.json. --scheduled (the LaunchAgent, daily at 04:00)
# runs only on Sundays, or when the last cleanup is a week old (a Mac that was off on Sunday catches up).
REPOS_CLEAN_LABEL="com.deploycenter.repos-clean"

repos_clean_one() {  # repos_clean_one <repo> <apply> <live cwds> <sessions JSON>: JSON rows (worktree, branch, kept)
  local repo="$1" apply="$2" live="$3" sess="$4" def base wt b lk h why up kb s
  local REPOS_CWDS="" REPOS_PR_CACHE; REPOS_PR_CACHE="$(mktemp -d)"
  row() { jq -nc --arg kind "$1" --arg repo "$repo" --arg path "$2" --arg branch "$3" --arg why "$4" --arg kb "${5:-0}" --arg commit "${6:-}" \
    "$DISK_KB_JQ"'{kind: $kind, repo: $repo, path: $path, branch: $branch, reason: $why} + ($kb | kbof) + {commit: $commit}'; }
  if ! repos_fetch "$repo" >/dev/null; then row kept "$repo" "" "git fetch failed: repo skipped"; rm -rf "$REPOS_PR_CACHE"; return 0; fi
  def="$(repos_default "$repo" || true)"
  [ -n "$def" ] || { row kept "$repo" "" "no origin/main or origin/master"; rm -rf "$REPOS_PR_CACHE"; return 0; }
  base="origin/$def"
  local gone_list="" keep_br=" $def " over_br=" "
  # Fields split on \037, not a tab: a tab is whitespace to read, so an empty branch (detached) would shift the rest.
  while IFS=$'\037' read -r wt b lk; do
    [ -d "$wt" ] || continue
    h="$(git -C "$wt" rev-parse -q --verify HEAD 2>/dev/null || true)"
    why=""
    if [ "$lk" = 1 ]; then why="locked"
    elif printf '%s\n' "$live" | awk -v t="$wt" 'NF && ($0 == t || index($0, t "/") == 1) { f = 1 } END { exit !f }'; then why="a running session works in it"
    else
      s="$(jq -r --arg p "$wt" 'if has($p) then (if .[$p].archived then "archived" else "open" end) else "none" end' <<<"$sess" 2>/dev/null || echo none)"
      if [ "$s" = open ]; then why="its desktop session is open (not archived)"
      elif repos_busy "$wt"; then why="a merge, rebase or cherry-pick is running"
      elif [ -z "$h" ]; then why="no commit"
      elif repos_dirty "$wt"; then why="uncommitted changes"
      elif up="$(git -C "$wt" rev-list --count HEAD --not --remotes 2>/dev/null || echo 1)" && [ "$up" != 0 ]; then why="$up commit$([ "$up" = 1 ] || echo s) on no remote"
      elif [ "$s" != archived ] && REPOS_IDLE_MIN=1440 repos_recent "$wt"; then why="used within the last day"
      elif [ "$s" != archived ] && [ -n "$b" ] && repos_fresh_branch "$repo" "$b"; then why="new branch, no commit yet: $b"
      elif [ -n "$b" ] && repos_merged "$repo" "$base" "$b" "$h"; then :
      elif [ -z "$b" ] && repos_in_base "$repo" "$base" "$h"; then :
      elif [ -n "$b" ] && [ -n "$(git -C "$repo" config "branch.$b.merge" 2>/dev/null)" ] && repos_gone "$repo" "$(git -C "$repo" config "branch.$b.merge")"; then gone_list="$gone_list $b "
      else why="branch not merged$([ -z "$b" ] || echo ": $b")"; fi
      [ -n "$why" ] || ! repos_in_use "$wt" || why="a process has its folder inside"
    fi
    if [ -n "$why" ]; then row kept "$wt" "$b" "$why"; [ -z "$b" ] || keep_br="$keep_br$b "; continue; fi
    kb="$(disk_kb "$wt")"
    local how="merged"; case "$gone_list" in *" $b "*) how="gone on origin, every commit pushed" ;; esac
    if [ "$apply" = 1 ]; then
      if ! disk_retire_worktree "$wt" "$repo" >/dev/null 2>&1; then row kept "$wt" "$b" "not removed (git refused, or its ignored files could not be backed up)"; [ -z "$b" ] || keep_br="$keep_br$b "; continue; fi
      journal_add cli repos live "worktree $wt removed ($how), was at $h" 2>/dev/null || true
    fi
    row worktree "$wt" "$b" "$how" "$kb" "$h"
    [ "$s" != archived ] || [ -z "$b" ] || over_br="$over_br$b "
    # A gone (unmerged) branch stays: its commits are on origin only as a stale ref.
    case "$gone_list" in *" $b "*) [ -z "$b" ] || keep_br="$keep_br$b " ;; esac
  done < <(git -C "$repo" worktree list --porcelain 2>/dev/null | awk '
    /^worktree /{p=substr($0,10); b=""; l=0} /^branch /{b=substr($0,19)} /^locked/{l=1}
    /^$/{ if (n++) print p "\037" b "\037" l; p="" } END{ if (p!="" && n++) print p "\037" b "\037" l }')
  # The main checkout's branch is never deleted.
  b="$(git -C "$repo" symbolic-ref -q --short HEAD 2>/dev/null || true)"; [ -z "$b" ] || keep_br="$keep_br$b "
  [ "$apply" != 1 ] || git -C "$repo" worktree prune 2>/dev/null || true
  # Deleted branches: one journal line per repo (a repo may have thousands); each name and commit goes to
  # repos-clean-branches.log, so `git branch <name> <commit>` brings any of them back.
  local nb=0 blog="$CONFIG_DIR/repos-clean-branches.log"
  while IFS=$'\t' read -r b h; do
    case "$keep_br" in *" $b "*) continue ;; esac
    # Nothing committed on it yet: in the base by its commit, but new, not finished. An archived session's is over.
    case "$over_br" in *" $b "*) ;; *) ! repos_fresh_branch "$repo" "$b" || continue ;; esac
    repos_merged "$repo" "$base" "$b" "$h" || continue
    if [ "$apply" = 1 ]; then
      # The restore line first: a branch deleted with no line left could not be brought back.
      printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$repo" "$b" "$h" >> "$blog" 2>/dev/null || { echo "Cannot write $blog; no branch is deleted." >&2; return 1; }
      git -C "$repo" branch -D "$b" >/dev/null 2>&1 || continue
      nb=$((nb+1))
    fi
    row branch "" "$b" merged 0 "$h"
  done < <(git -C "$repo" for-each-ref --format='%(refname:short)%09%(objectname)' refs/heads/ 2>/dev/null)
  [ "$nb" = 0 ] || journal_add cli repos live "$nb merged $([ "$nb" = 1 ] && echo branch || echo branches) of $(basename "$repo") deleted; names and commits in repos-clean-branches.log (git branch <name> <commit> brings one back)" 2>/dev/null || true
  rm -rf "$REPOS_PR_CACHE"
}

repos_clean() {
  local yes=0 sched=0 a
  case "${1:-}" in schedule) shift; repos_clean_schedule "$@"; return ;; esac
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) json=1 ;; --scheduled) sched=1 ;; *) die "Usage: deploys repos clean [--yes] [--json] | repos clean schedule on|off|status" ;; esac; done
  local stamp="$CONFIG_DIR/repos-clean.stamp" now; now="$(date +%s)"
  # Once a day: a second start of the job within 20 hours does nothing.
  if [ "$sched" = 1 ] && [ -f "$stamp" ] && [ $(( now - $(cat "$stamp" 2>/dev/null || echo 0) )) -lt 72000 ]; then
    echo "Not now: the daily cleanup ran within the last 20 hours."; return 0
  fi
  local rescued=0 rj
  if [ "$yes" = 1 ] && declare -F stranded_auto >/dev/null && [ "$(stranded_cfg .auto 2>/dev/null)" = true ]; then
    local rerr; rerr="$(mktemp)"
    rj="$( ([ -z "$(readonly_from 2>/dev/null)" ] || { echo '{}'; exit 0; }; json=1 stranded_auto --yes) 2>"$rerr" | tail -n 1)"
    if ! rescued="$(jq -er '.summary.rescued // 0' <<<"$rj" 2>/dev/null)"; then
      rescued=0; echo "The automatic rescue before the cleanup failed: $(tail -n 1 "$rerr")" >&2
    fi
    rm -f "$rerr"
  fi
  mkdir -p "$CONFIG_DIR/locks"
  local lock="$CONFIG_DIR/locks/repos.lock"
  job_lock "$lock" || { echo "A repos run is going on; try again in a minute." >&2; [ "${json:-0}" != 1 ] || echo '{"ranAt":null,"busy":true}'; return 0; }
  trap_fn job_unlock "$lock"
  local GIT_OPTIONAL_LOCKS=0; export GIT_OPTIONAL_LOCKS
  local live sess rows r i=0 par="${DEPLOYS_REPOS_PARALLEL:-6}" parts f; live="$(STRANDED_STRICT=1 stranded_live_cwds 2>/dev/null)" || {
    job_unlock "$lock"; trap_pop
    echo "Not now: claude agents --json gave no answer, so it is unclear which worktrees are in use." >&2
    [ "${json:-0}" != 1 ] || echo '{"ranAt":null,"skipped":"claude agents --json gave no answer"}'; return 0; }
  sess="$(stranded_sessions 2>/dev/null || echo '{}')"; [ -n "$sess" ] || sess='{}'
  rows="$(mktemp)"; parts="$(mktemp -d)"
  # A few repos at a time, as in sync: each its own file, joined in the list's order.
  while IFS= read -r r; do
    i=$((i+1))
    ( repos_clean_one "$r" "$yes" "$live" "$sess" > "$parts/$(printf '%05d' "$i")" ) &
    while [ "$(jobs -r | wc -l)" -ge "$par" ]; do sleep 0.2; done   # the next starts as soon as one is done
  done < <(repos_list)
  wait
  for f in "$parts"/*; do [ ! -e "$f" ] || cat "$f"; done > "$rows"
  rm -rf "$parts"
  local res
  res="$(jq -sc --argjson applied "$yes" --argjson rescued "${rescued:-0}" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    {ranAt: $at, applied: ($applied == 1), rescued: $rescued,
     worktrees: [.[] | select(.kind == "worktree")], branches: [.[] | select(.kind == "branch")], kept: [.[] | select(.kind == "kept")]}
    | . + {summary: {worktrees: (.worktrees | length), branches: (.branches | length), kept: (.kept | length),
                     kb: ([.worktrees[].kb] | add // 0), rescued: $rescued}}' < "$rows")"
  rm -f "$rows"; job_unlock "$lock" 2>/dev/null || true; trap_pop
  printf '%s\n' "$res" > "$CONFIG_DIR/repos-clean-last.json.tmp" && mv -f "$CONFIG_DIR/repos-clean-last.json.tmp" "$CONFIG_DIR/repos-clean-last.json"
  local sum; sum="$(jq -r "$REPOS_N_JQ"'.summary | "\(.worktrees | n("worktree"; "worktrees")) and \(.branches | n("merged branch"; "merged branches")), \(.kb / 1048576 * 10 | round / 10) GB; \(.kept | n("worktree"; "worktrees")) kept"' <<<"$res")"
  if [ "$yes" = 1 ]; then
    echo "$now" > "$stamp"
    journal_add cli repos live "Daily cleanup: removed $sum$([ "${rescued:-0}" = 0 ] || echo "; $rescued rescued first")" 2>/dev/null || true
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$res"; return 0; fi
  jq -r '
    (.worktrees[] | "  worktree  \(.path)  [\(.branch // "-")]  \(.reason), \(if .sizeUnknown then "size unknown" else "\(.kb / 1024 | floor) MB" end)"),
    (.branches[] | "  branch    \(.repo | split("/") | last): \(.branch)  merged"),
    (if (.kept | length) > 0 then "Kept:", (.kept | group_by(.reason) | .[] | "  \(length)x \(.[0].reason)") else empty end)' <<<"$res"
  if [ "$yes" = 1 ]; then echo "Removed: $sum."; else echo "Would remove: $sum. Nothing was changed. To do it: deploys repos clean --yes"; fi
}

repos_clean_schedule() {
  case "${1:-status}" in
    on) job_on "$REPOS_CLEAN_LABEL" @04:00 deploys-repos-clean repos clean --yes --scheduled
        echo "The daily cleanup runs at 04:00. Log: ~/Library/Logs/deploys-repos-clean.log" ;;
    off) job_off "$REPOS_CLEAN_LABEL"; echo "The daily cleanup is off." ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        on_json [ -f "$(job_plist "$REPOS_CLEAN_LABEL")" ] | jq -c --slurpfile l <(cat "$CONFIG_DIR/repos-clean-last.json" 2>/dev/null || true) '. + {last:($l[0] | if . then {ranAt, summary} else null end)}'; return
      fi
      if [ -f "$(job_plist "$REPOS_CLEAN_LABEL")" ]; then echo "on (daily at 04:00)"; else echo "off"; fi
      [ ! -f "$CONFIG_DIR/repos-clean-last.json" ] || jq -r "$REPOS_N_JQ"'"last run \(.ranAt)\(if .applied then "" else " (dry run)" end): \(.summary.worktrees | n("worktree"; "worktrees")), \(.summary.branches | n("branch"; "branches"))"'"$CONFIG_DIR/repos-clean-last.json" 2>/dev/null || true ;;
    *) die "Usage: deploys repos clean schedule on|off|status" ;;
  esac
}
